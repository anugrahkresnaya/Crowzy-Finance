import 'dart:convert';

import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:uuid/uuid.dart';

import '../../../data/models/account_model.dart';
import '../../../data/models/ai_correction_intent.dart';
import '../../../data/models/chat_message.dart';
import '../../../data/models/chat_reply.dart';
import '../../../data/models/transaction_model.dart';
import '../../accounts/providers/account_provider.dart';
import '../../accounts/providers/balance_provider.dart';
import '../../accounts/utils/account_matcher.dart';
import '../../accounts/utils/corrections.dart';
import '../../budgets/providers/budget_provider.dart';
import '../../categories/providers/category_provider.dart';
import '../../transactions/providers/transaction_provider.dart';
import '../../wishlist/providers/wishlist_provider.dart';
import '../repository/ai_analyzer_repository.dart';
import '../utils/advisor_snapshot_builder.dart';
import '../utils/advisor_tools.dart';
import '../utils/chat_context_builder.dart';
import '../utils/transaction_matcher.dart';
import 'ai_analyzer_provider.dart';

part 'chat_qa_provider.freezed.dart';
part 'chat_qa_provider.g.dart';

@freezed
abstract class ChatQaState with _$ChatQaState {
  const factory ChatQaState({
    @Default([]) List<ChatMessage> messages,
    @Default(false) bool isLoading,

    /// What the assistant is doing while it works, when it is more than thinking
    /// (for example looking something up in the user's records).
    String? status,
  }) = _ChatQaState;
}

/// Everything the chat reads, loaded. The app shows one tab at a time, so on
/// the Ask tab nothing else may be keeping accounts, budgets or goals loaded;
/// reading them then would find nothing. The chat waits for this before it
/// classifies or answers, and the Ask tab listens to it to keep it all warm.
@riverpod
Future<void> chatDataLoaded(Ref ref) async {
  await Future.wait([
    ref.watch(transactionListProvider.future),
    ref.watch(categoryListProvider.future),
    ref.watch(wishlistListProvider.future),
    ref.watch(accountListProvider.future),
    ref.watch(budgetListProvider.future),
  ]);
}

@riverpod
Map<String, dynamic> chatContext(Ref ref) {
  final transactions = ref.watch(spendingTransactionsProvider);
  final categories = ref.watch(categoryListProvider).value ?? const [];
  final wishlists = ref.watch(wishlistListProvider).value ?? const [];
  final balance = ref.watch(allTimeBalanceProvider);
  final everything = ref.watch(transactionListProvider).value ?? const [];
  final corrections = everything.where(isCorrection).toList();
  return {
    ...buildChatContext(
      transactions: transactions,
      categories: categories,
      wishlists: wishlists,
      allTimeBalance: balance,
      corrections: corrections,
    ),
    'advisor': buildAdvisorSnapshot(
      accounts: ref.watch(accountListProvider).value ?? const [],
      balances: ref.watch(accountBalanceMapProvider),
      totalBalance: balance,
      spending: transactions,
      corrections: corrections,
      categories: categories,
      categoryLimits: ref.watch(categoryLimitsProvider),
      wishlists: wishlists,
    ),
  };
}

sealed class CorrectionOutcome {
  const CorrectionOutcome();

  const factory CorrectionOutcome.notCorrection({AiQuestionKind kind}) = CorrectionNotCorrection;
  const factory CorrectionOutcome.noMatch() = CorrectionNoMatch;
  const factory CorrectionOutcome.single(TransactionModel transaction, AiCorrectionIntent intent) =
      CorrectionSingle;
  const factory CorrectionOutcome.multiple(List<TransactionModel> candidates, AiCorrectionIntent intent) =
      CorrectionMultiple;
  const factory CorrectionOutcome.balanceFix({
    required List<AccountModel> candidates,
    required double? realBalance,
    String? accountHint,
  }) = BalanceFixRequest;
}

class CorrectionNotCorrection extends CorrectionOutcome {
  const CorrectionNotCorrection({this.kind = AiQuestionKind.facts});

  /// What the question asks for, which decides how it is answered.
  final AiQuestionKind kind;
}

class CorrectionNoMatch extends CorrectionOutcome {
  const CorrectionNoMatch();
}

class CorrectionSingle extends CorrectionOutcome {
  const CorrectionSingle(this.transaction, this.intent);
  final TransactionModel transaction;
  final AiCorrectionIntent intent;
}

/// The user said what an account really holds. [candidates] are the accounts
/// they may mean (one when it is clear, every active one when it is not, none
/// when they have no accounts); [realBalance] is null when they gave no amount.
/// Nothing is changed until they confirm in the Check balance sheet.
class BalanceFixRequest extends CorrectionOutcome {
  const BalanceFixRequest({required this.candidates, required this.realBalance, this.accountHint});
  final List<AccountModel> candidates;
  final double? realBalance;
  final String? accountHint;
}

class CorrectionMultiple extends CorrectionOutcome {
  const CorrectionMultiple(this.candidates, this.intent);
  final List<TransactionModel> candidates;
  final AiCorrectionIntent intent;
}

@riverpod
class ChatQa extends _$ChatQa {
  @override
  ChatQaState build() => const ChatQaState();

  void appendUserMessage(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    final message = ChatMessage(id: const Uuid().v4(), role: ChatRole.user, content: trimmed);
    state = state.copyWith(messages: [...state.messages, message]);
  }

  void appendAssistantMessage(String text, {bool isError = false}) {
    final message =
        ChatMessage(id: const Uuid().v4(), role: ChatRole.assistant, content: text, isError: isError);
    state = state.copyWith(messages: [...state.messages, message]);
  }

  /// Runs [work] once the chat's data is loaded (or has failed to), holding it
  /// loaded until [work] is done.
  Future<T> _withData<T>(Future<T> Function() work) async {
    final subscription = ref.listen(chatDataLoadedProvider, (_, _) {});
    try {
      try {
        await ref.read(chatDataLoadedProvider.future);
      } catch (_) {
        // A list that failed to load should not stop the chat: carry on with
        // whatever did load.
      }
      return await work();
    } finally {
      subscription.close();
    }
  }

  /// How many times the model may ask for lookups before it has to answer.
  static const maxToolRounds = 3;

  /// Answers the last question. The model may first ask for lookups it needs
  /// (totals for a range, one category over time); they are answered here, on
  /// the device, from aggregates only, and the exchange stays out of the chat.
  Future<void> answerQuestion({AiQuestionKind kind = AiQuestionKind.facts}) async {
    if (state.isLoading) return;
    state = state.copyWith(isLoading: true, status: null);
    try {
      await _withData(() => _answer(kind));
    } catch (e) {
      appendAssistantMessage('$e', isError: true);
    } finally {
      state = state.copyWith(isLoading: false, status: null);
    }
  }

  Future<void> _answer(AiQuestionKind kind) async {
    {
      final repository = ref.read(aiAnalyzerRepositoryProvider);
      final context = ref.read(chatContextProvider);
      final tools = AdvisorTools(
        spending: ref.read(spendingTransactionsProvider),
        categories: ref.read(categoryListProvider).value ?? const [],
      );

      final toolTurns = <Map<String, dynamic>>[];
      for (var round = 0; round <= maxToolRounds; round++) {
        final reply = await repository.askQuestion(
          history: state.messages,
          context: context,
          kind: kind,
          toolTurns: toolTurns,
          finalRound: round == maxToolRounds,
        );

        switch (reply) {
          case ChatAnswer(:final text):
            appendAssistantMessage(text);
            return;
          case ChatToolRequest(:final calls, :final assistantContent):
            // After the last round the model has to answer in words.
            if (round == maxToolRounds) throw const AiParseException('Could not answer that.');
            state = state.copyWith(status: 'Checking your records…');
            toolTurns
              ..add({'role': 'assistant', 'content': assistantContent})
              ..add({
                'role': 'user',
                'content': [
                  for (final call in calls)
                    {
                      'type': 'tool_result',
                      'tool_use_id': call.id,
                      'content': _toolResult(tools, call),
                    },
                ],
              });
        }
      }
    }
  }

  /// The answer to one lookup, as the text the model reads. Capped, so a
  /// lookup can never send back more than the function accepts.
  static String _toolResult(AdvisorTools tools, AiToolCall call) {
    final text = jsonEncode(tools.run(call.name, call.input));
    return text.length <= 8000 ? text : jsonEncode({'error': 'That result is too large; ask for a shorter range.'});
  }

  Future<CorrectionOutcome> classifyAndMatch(String text) async {
    if (state.isLoading) return const CorrectionOutcome.notCorrection();
    state = state.copyWith(isLoading: true);
    try {
      return await _withData(() => _classify(text));
    } finally {
      state = state.copyWith(isLoading: false);
    }
  }

  Future<CorrectionOutcome> _classify(String text) async {
    final AiCorrectionIntent intent;
    try {
      intent = await ref.read(aiAnalyzerRepositoryProvider).parseCorrectionIntent(text);
    } catch (_) {
      // Fall back to the plain-question path if intent classification fails.
      return const CorrectionOutcome.notCorrection();
    }

    if (intent.isBalanceFix) {
      return CorrectionOutcome.balanceFix(
        candidates: matchAccounts(intent.accountHint, ref.read(accountListProvider).value ?? const []),
        realBalance: intent.realBalance,
        accountHint: intent.accountHint,
      );
    }
    if (!intent.isCorrection) return CorrectionOutcome.notCorrection(kind: intent.questionKind);

    // The legs of a transfer are not something a correction can mean.
    final transactions = ref.read(spendingTransactionsProvider);
    final categories = ref.read(categoryListProvider).value ?? const [];
    final candidates = matchCorrectionCandidates(
      intent: intent,
      transactions: transactions,
      categories: categories,
    );

    if (candidates.isEmpty) return const CorrectionOutcome.noMatch();
    if (candidates.length == 1) return CorrectionOutcome.single(candidates.first, intent);
    return CorrectionOutcome.multiple(candidates, intent);
  }

  void reset() => state = const ChatQaState();
}
