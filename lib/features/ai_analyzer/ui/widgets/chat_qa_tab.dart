import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_motion.dart';
import '../../../../core/utils/currency_formatter.dart';
import '../../../../core/widgets/entrance.dart';
import '../../../../data/models/account_model.dart';
import '../../../../data/models/ai_correction_intent.dart';
import '../../../../data/models/chat_message.dart';
import '../../../../data/models/transaction_model.dart';
import '../../../accounts/providers/balance_provider.dart';
import '../../../accounts/ui/widgets/account_picker_sheet.dart';
import '../../../accounts/ui/widgets/reconcile_sheet.dart';
import '../../../categories/providers/category_provider.dart';
import '../../../transactions/providers/transaction_provider.dart';
import '../../providers/chat_qa_provider.dart';
import 'chat_message_bubble.dart';
import 'correction_candidate_picker_sheet.dart';
import 'correction_confirm_sheet.dart';
import 'passive_insight_card.dart';
import 'thinking_dots.dart';

const _exampleQuestions = [
  'How much did I spend on food last week?',
  'How does this month compare to last month?',
  'Can I afford a Rp 2.500.000 phone this month?',
  'How much can I spend this week?',
  'Am I saving enough for my goals?',
];

class ChatQaTab extends ConsumerStatefulWidget {
  const ChatQaTab({super.key});

  @override
  ConsumerState<ChatQaTab> createState() => _ChatQaTabState();
}

class _ChatQaTabState extends ConsumerState<ChatQaTab> {
  final _textController = TextEditingController();
  final _scrollController = ScrollController();

  @override
  void dispose() {
    _textController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;
      _scrollController.animateTo(
        _scrollController.position.maxScrollExtent,
        duration: AppMotion.scaled(context, AppMotion.base),
        curve: AppMotion.curveOut,
      );
    });
  }

  Future<void> _send([String? text]) async {
    final value = (text ?? _textController.text).trim();
    if (value.isEmpty) return;
    FocusScope.of(context).unfocus();
    _textController.clear();

    final notifier = ref.read(chatQaProvider.notifier);
    notifier.appendUserMessage(value);

    final outcome = await notifier.classifyAndMatch(value);
    if (!mounted) return;

    switch (outcome) {
      case CorrectionNotCorrection(:final kind):
        await notifier.answerQuestion(kind: kind);
      case CorrectionNoMatch():
        notifier.appendAssistantMessage(
          "I couldn't find a matching transaction for that — try editing it manually.",
        );
      case CorrectionSingle(:final transaction, :final intent):
        await _handleMatch(transaction, intent);
      case BalanceFixRequest():
        await _handleBalanceFix(outcome);
      case CorrectionMultiple(:final candidates, :final intent):
        final categories = ref.read(categoryListProvider).value ?? const [];
        final chosen = await showCorrectionCandidatePickerSheet(context, candidates, categories);
        if (chosen != null && mounted) await _handleMatch(chosen, intent);
    }
  }

  /// "My BCA actually has 1.2jt": find the account (asking when it is not
  /// clear), then open Check balance with the amount filled in. Nothing changes
  /// until the user confirms there.
  Future<void> _handleBalanceFix(BalanceFixRequest request) async {
    final notifier = ref.read(chatQaProvider.notifier);
    if (request.candidates.isEmpty) {
      notifier.appendAssistantMessage(
        "You don't have an account to check yet. Add one in Accounts first.",
      );
      return;
    }

    final balances = ref.read(accountBalanceMapProvider);
    var account = request.candidates.length == 1 ? request.candidates.single : null;
    if (account == null) {
      account = await showAccountPickerSheet(
        context,
        accounts: request.candidates,
        balances: balances,
      );
      if (!mounted) return;
      if (account == null) {
        notifier.appendAssistantMessage('Okay, I left your balances as they are.');
        return;
      }
    }

    final result = await showReconcileSheet(
      context,
      account: account,
      shownBalance: balances[account.id] ?? account.initialBalance,
      initialRealBalance: request.realBalance,
    );
    if (!mounted) return;
    notifier.appendAssistantMessage(balanceFixReply(account, result));
  }

  Future<void> _handleMatch(TransactionModel transaction, AiCorrectionIntent intent) async {
    if (!mounted) return;
    final result = await showCorrectionConfirmSheet(context, matched: transaction, intent: intent);
    if (result == null || !mounted) return;

    final notifier = ref.read(chatQaProvider.notifier);
    final categories = ref.read(categoryListProvider).value ?? const [];
    final categoryName =
        categories.where((c) => c.id == result.categoryId).map((c) => c.name).firstOrNull ??
            'Uncategorized';

    await ref.read(transactionListProvider.notifier).updateTransaction(
          transaction.copyWith(
            amount: result.amount,
            type: result.type,
            categoryId: result.categoryId,
            date: result.date,
            note: result.note,
          ),
        );

    notifier.appendAssistantMessage(
      'Updated: $categoryName — ${CurrencyFormatter.format(transaction.amount)} → ${CurrencyFormatter.format(result.amount)}',
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(chatQaProvider, (previous, next) {
      if (next.messages.length != previous?.messages.length || next.isLoading) {
        _scrollToBottom();
      }
    });

    // Keep what the chat reads loaded while this tab is open: on the Ask tab
    // nothing else may be holding accounts, budgets or goals.
    ref.listen(chatDataLoadedProvider, (_, _) {});
    ref.listen(chatContextProvider, (_, _) {});

    final state = ref.watch(chatQaProvider);
    final hasMessages = state.messages.isNotEmpty;

    return Column(
      children: [
        Expanded(
          child: ListView(
            controller: _scrollController,
            padding: const EdgeInsets.fromLTRB(22, 4, 22, 12),
            children: [
              const PassiveInsightCard(),
              if (!hasMessages)
                _EmptyState(onExampleTap: _send)
              else ...[
                const SizedBox(height: 14),
                for (final (index, message) in state.messages.indexed)
                  KeyedSubtree(
                    key: ValueKey(message.id),
                    child: ChatMessageBubble(
                      message: message,
                      onRetry: message.isError ? () => _retry(state, index) : null,
                    ).entrance(context),
                  ),
                if (state.isLoading) ...[
                  const ThinkingDots(),
                  if (state.status != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        state.status!,
                        textAlign: TextAlign.center,
                        style: Theme.of(context)
                            .textTheme
                            .bodySmall
                            ?.copyWith(color: AppColors.textMuted),
                      ),
                    ),
                ],
              ],
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(22, 4, 22, 8),
          child: _InputBar(
            controller: _textController,
            enabled: !state.isLoading,
            onSend: _send,
          ),
        ),
      ],
    );
  }

  void _retry(ChatQaState state, int errorIndex) {
    // Find the user message immediately preceding this error bubble and resend it.
    for (var i = errorIndex - 1; i >= 0; i--) {
      if (state.messages[i].role == ChatRole.user) {
        _send(state.messages[i].content);
        return;
      }
    }
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.onExampleTap});

  final ValueChanged<String> onExampleTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Ask about your income, spending or goals, or what to do with your money.',
            textAlign: TextAlign.center,
            style: Theme.of(context)
                .textTheme
                .bodyMedium
                ?.copyWith(color: AppColors.textMuted, height: 1.45),
          ),
          const SizedBox(height: 16),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final question in _exampleQuestions)
                ActionChip(
                  label: Text(question),
                  onPressed: () => onExampleTap(question),
                ),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            'Guidance comes from your own records. It is not financial advice.',
            textAlign: TextAlign.center,
            style: Theme.of(context)
                .textTheme
                .bodySmall
                ?.copyWith(color: AppColors.textFaint, height: 1.45),
          ),
        ],
      ),
    );
  }
}

/// A rounded message field with a brass send button.
class _InputBar extends StatelessWidget {
  const _InputBar({required this.controller, required this.enabled, required this.onSend});

  final TextEditingController controller;
  final bool enabled;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: TextField(
            controller: controller,
            enabled: enabled,
            minLines: 1,
            maxLines: 3,
            textInputAction: TextInputAction.send,
            onSubmitted: (_) => onSend(),
            decoration: const InputDecoration(
              hintText: 'Ask about your spending',
              contentPadding: EdgeInsets.symmetric(horizontal: 20, vertical: 14),
            ),
          ),
        ),
        const SizedBox(width: 8),
        IconButton.filled(
          tooltip: 'Send',
          onPressed: enabled ? onSend : null,
          style: IconButton.styleFrom(
            fixedSize: const Size(52, 52),
            backgroundColor: AppColors.brass,
            foregroundColor: AppColors.background,
            disabledBackgroundColor: AppColors.brassDim,
          ),
          icon: const Icon(Icons.arrow_upward_rounded),
        ),
      ],
    );
  }
}

/// What the chat says after a balance fix from the chat.
String balanceFixReply(AccountModel account, ReconcileResult? result) {
  final name = account.name;
  if (result == null) return 'Okay, I left $name as it is.';
  final real = result.realBalance;
  final shows = real == null ? '' : ' ${CurrencyFormatter.format(real)}';
  switch (result.action) {
    case ReconcileAction.corrected:
      final moved = CurrencyFormatter.signed(result.gap.abs(), income: result.gap > 0);
      return 'Done: $name now shows$shows. I added a balance correction of $moved, '
          'which is not counted as spending or income.';
    case ReconcileAction.matched:
      return '$name already shows$shows, so there was nothing to correct.';
    case ReconcileAction.addMissing:
      return "Add the transaction you missed. If $name still doesn't match after that, "
          'tell me its real balance again.';
  }
}
