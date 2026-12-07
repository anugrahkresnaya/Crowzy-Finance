import 'dart:convert';

import 'package:crowzy_finance/data/models/account_model.dart';
import 'package:crowzy_finance/data/models/account_type.dart';
import 'package:crowzy_finance/data/models/ai_correction_intent.dart';
import 'package:crowzy_finance/data/models/ai_transaction_suggestion.dart';
import 'package:crowzy_finance/data/models/category_model.dart';
import 'package:crowzy_finance/data/models/chat_message.dart';
import 'package:crowzy_finance/data/models/chat_reply.dart';
import 'package:crowzy_finance/data/models/transaction_model.dart';
import 'package:crowzy_finance/data/models/budget_model.dart';
import 'package:crowzy_finance/data/models/transaction_type.dart';
import 'package:crowzy_finance/data/models/wishlist_model.dart';
import 'package:crowzy_finance/features/budgets/providers/budget_provider.dart';
import 'package:crowzy_finance/features/wishlist/providers/wishlist_provider.dart';
import 'package:crowzy_finance/features/accounts/providers/account_provider.dart';
import 'package:crowzy_finance/features/ai_analyzer/providers/ai_analyzer_provider.dart';
import 'package:crowzy_finance/features/ai_analyzer/providers/chat_qa_provider.dart';
import 'package:crowzy_finance/features/ai_analyzer/repository/ai_analyzer_repository.dart';
import 'package:crowzy_finance/features/categories/providers/category_provider.dart';
import 'package:crowzy_finance/features/transactions/providers/transaction_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _Call {
  _Call(this.kind, this.toolTurns, this.finalRound, this.history, this.context);

  final Map<String, dynamic> context;
  final AiQuestionKind kind;
  final List<Map<String, dynamic>> toolTurns;
  final bool finalRound;
  final List<ChatMessage> history;
}

/// Answers each question from a script, and notes what it was asked.
class _ScriptedRepository implements AiAnalyzerRepository {
  _ScriptedRepository(this.replies, {this.intent});

  final List<ChatReply> replies;
  final AiCorrectionIntent? intent;
  final calls = <_Call>[];

  @override
  Future<ChatReply> askQuestion({
    required List<ChatMessage> history,
    required Map<String, dynamic> context,
    AiQuestionKind kind = AiQuestionKind.facts,
    List<Map<String, dynamic>> toolTurns = const [],
    bool finalRound = false,
  }) async {
    calls.add(_Call(kind, [...toolTurns], finalRound, [...history], context));
    final reply = replies[calls.length - 1 < replies.length ? calls.length - 1 : replies.length - 1];
    if (reply is ChatAnswer && reply.text == 'throw') throw const AiParseException('Service is down');
    return reply;
  }

  @override
  Future<AiCorrectionIntent> parseCorrectionIntent(String text) async =>
      intent ??
      const AiCorrectionIntent(isCorrection: false, confidence: AiConfidence.high);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Transactions extends TransactionList {
  @override
  Future<List<TransactionModel>> build() async => [
    for (final (day, amount) in [(3, 100000.0), (4, 50000.0)])
      TransactionModel(
        id: 'tx$day',
        userId: 'u1',
        amount: amount,
        type: TransactionType.expense,
        categoryId: 'food',
        date: DateTime(2026, 12, day),
        createdAt: DateTime(2026, 12, day),
        updatedAt: DateTime(2026, 12, day),
      ),
  ];
}

class _Accounts extends AccountList {
  @override
  Future<List<AccountModel>> build() async => [
    for (final (id, name, type) in [
      ('bca', 'BCA', AccountType.bank),
      ('dana', 'DANA', AccountType.ewallet),
    ])
      AccountModel(
        id: id,
        userId: 'u1',
        name: name,
        type: type,
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
      ),
  ];
}

class _Wishlist extends WishlistList {
  @override
  Future<List<WishlistModel>> build() async => const [];
}

class _Budgets extends BudgetList {
  @override
  Future<List<BudgetModel>> build() async => const [];
}

class _Categories extends CategoryList {
  @override
  Future<List<CategoryModel>> build() async => [
    CategoryModel(
      id: 'food',
      name: 'Food',
      icon: 'restaurant',
      type: TransactionType.expense,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    ),
  ];
}

ChatToolRequest _request(String id, String name, Map<String, dynamic> input) => ChatToolRequest(
  calls: [AiToolCall(id: id, name: name, input: input)],
  assistantContent: [
    {'type': 'thinking', 'thinking': '', 'signature': 'sig-$id'},
    {'type': 'tool_use', 'id': id, 'name': name, 'input': input},
  ],
);

void main() {
  Future<(ProviderContainer, _ScriptedRepository)> setUpContainer(
    List<ChatReply> replies, {
    AiCorrectionIntent? intent,
    bool realContext = false,
    bool warm = true,
  }) async {
    final repository = _ScriptedRepository(replies, intent: intent);
    final container = ProviderContainer(overrides: [
      aiAnalyzerRepositoryProvider.overrideWithValue(repository),
      if (!realContext) chatContextProvider.overrideWithValue(const {'current_balance': 1}),
      transactionListProvider.overrideWith(_Transactions.new),
      categoryListProvider.overrideWith(_Categories.new),
      accountListProvider.overrideWith(_Accounts.new),
      wishlistListProvider.overrideWith(_Wishlist.new),
      budgetListProvider.overrideWith(_Budgets.new),
    ]);
    addTearDown(container.dispose);
    container.listen(chatQaProvider, (_, _) {});
    // Cold: nothing has loaded the data, as on the Ask tab with Home unmounted.
    if (!warm) return (container, repository);
    container.listen(transactionListProvider, (_, _) {});
    container.listen(categoryListProvider, (_, _) {});
    await container.read(transactionListProvider.future);
    await container.read(categoryListProvider.future);
    container.listen(accountListProvider, (_, _) {});
    await container.read(accountListProvider.future);
    return (container, repository);
  }

  ChatQa notifier(ProviderContainer c) => c.read(chatQaProvider.notifier);

  group('answering', () {
    test('a plain answer is added to the chat, as the kind it was asked as', () async {
      final (c, repo) = await setUpContainer([const ChatAnswer('You spent 150.000.')]);
      notifier(c).appendUserMessage('How much on food?');

      await notifier(c).answerQuestion(kind: AiQuestionKind.advice);

      expect(repo.calls.single.kind, AiQuestionKind.advice);
      expect(repo.calls.single.finalRound, isFalse);
      expect(repo.calls.single.toolTurns, isEmpty);
      final state = c.read(chatQaProvider);
      expect(state.messages.map((m) => m.content), ['How much on food?', 'You spent 150.000.']);
      expect(state.isLoading, isFalse);
      expect(state.status, isNull);
    });

    test('the kind defaults to facts', () async {
      final (c, repo) = await setUpContainer([const ChatAnswer('ok')]);
      notifier(c).appendUserMessage('Hi');

      await notifier(c).answerQuestion();

      expect(repo.calls.single.kind, AiQuestionKind.facts);
    });

    test('a failure becomes an error message and leaves nothing loading', () async {
      final (c, _) = await setUpContainer([const ChatAnswer('throw')]);
      notifier(c).appendUserMessage('Hi');

      await notifier(c).answerQuestion();

      final state = c.read(chatQaProvider);
      expect(state.messages.last.isError, isTrue);
      expect(state.messages.last.content, 'Service is down');
      expect(state.isLoading, isFalse);
    });
  });

  group('lookups', () {
    test('a requested lookup is run on the phone and its result sent back, out of the chat', () async {
      final (c, repo) = await setUpContainer([
        _request('toolu_1', 'totals_for_range', {'from': '2026-12-01', 'to': '2026-12-31'}),
        const ChatAnswer('You spent 150.000 in December.'),
      ]);
      notifier(c).appendUserMessage('How much in December?');

      await notifier(c).answerQuestion();

      expect(repo.calls, hasLength(2));
      expect(repo.calls[0].toolTurns, isEmpty);

      // The second request carries the model's turn back unchanged, thinking
      // block included, and the answer to its lookup.
      final turns = repo.calls[1].toolTurns;
      expect(turns, hasLength(2));
      expect(turns[0]['role'], 'assistant');
      expect((turns[0]['content'] as List).first, {
        'type': 'thinking',
        'thinking': '',
        'signature': 'sig-toolu_1',
      });
      expect(turns[1]['role'], 'user');
      final result = (turns[1]['content'] as List).single as Map;
      expect(result['type'], 'tool_result');
      expect(result['tool_use_id'], 'toolu_1');
      final decoded = jsonDecode(result['content'] as String) as Map;
      expect(decoded['expense'], 150000.0);
      expect(decoded['transactions'], 2);

      // Only the question and the answer are in the chat.
      expect(c.read(chatQaProvider).messages.map((m) => m.content), [
        'How much in December?',
        'You spent 150.000 in December.',
      ]);
    });

    test('an unknown tool is answered with an error the model can read, not a crash', () async {
      final (c, repo) = await setUpContainer([
        _request('toolu_1', 'drop_tables', {}),
        const ChatAnswer('Sorry.'),
      ]);
      notifier(c).appendUserMessage('Hi');

      await notifier(c).answerQuestion();

      final result = (repo.calls[1].toolTurns[1]['content'] as List).single as Map;
      expect(jsonDecode(result['content'] as String), {'error': 'Unknown tool "drop_tables".'});
      expect(c.read(chatQaProvider).messages.last.content, 'Sorry.');
    });

    test('after three rounds the model is told to answer', () async {
      final (c, repo) = await setUpContainer([
        _request('a', 'totals_for_range', {'from': '2026-12-01', 'to': '2026-12-02'}),
        _request('b', 'totals_for_range', {'from': '2026-12-01', 'to': '2026-12-02'}),
        _request('c', 'totals_for_range', {'from': '2026-12-01', 'to': '2026-12-02'}),
        const ChatAnswer('Here you go.'),
      ]);
      notifier(c).appendUserMessage('Hi');

      await notifier(c).answerQuestion();

      expect(repo.calls.map((call) => call.finalRound), [false, false, false, true]);
      expect(repo.calls.map((call) => call.toolTurns.length), [0, 2, 4, 6]);
      expect(c.read(chatQaProvider).messages.last.content, 'Here you go.');
    });

    test('a model that keeps asking after the last round ends in an error, not a loop', () async {
      final (c, repo) = await setUpContainer([
        _request('x', 'totals_for_range', {'from': '2026-12-01', 'to': '2026-12-02'}),
      ]);
      notifier(c).appendUserMessage('Hi');

      await notifier(c).answerQuestion();

      expect(repo.calls, hasLength(4));
      final state = c.read(chatQaProvider);
      expect(state.messages.last.isError, isTrue);
      expect(state.isLoading, isFalse);
    });
  });

  group('on a cold start, with nothing else holding the data', () {
    test('a balance fix still finds the account', () async {
      final (c, _) = await setUpContainer(
        const [],
        warm: false,
        intent: const AiCorrectionIntent(
          isCorrection: false,
          confidence: AiConfidence.high,
          isBalanceFix: true,
          accountHint: 'cash',
          realBalance: 50000,
        ),
      );

      final outcome = await notifier(c).classifyAndMatch('my cash is 50rb now');

      // No account is called cash here, so every account is offered, never none.
      expect((outcome as BalanceFixRequest).candidates.map((a) => a.name), ['BCA', 'DANA']);
    });

    test('the AI is sent the accounts, not an empty list', () async {
      final (c, repo) = await setUpContainer(
        [const ChatAnswer('ok')],
        warm: false,
        realContext: true,
      );
      notifier(c).appendUserMessage('Can I afford it?');

      await notifier(c).answerQuestion(kind: AiQuestionKind.advice);

      final advisor = repo.calls.single.context['advisor'] as Map;
      expect((advisor['accounts'] as List).map((a) => (a as Map)['name']), ['BCA', 'DANA']);
      expect((advisor['month_to_date'] as Map)['expense'], greaterThanOrEqualTo(0));
    });
  });

  group('classifying', () {
    test('an advice question is answered as advice', () async {
      final (c, _) = await setUpContainer(
        const [],
        intent: const AiCorrectionIntent(
          isCorrection: false,
          confidence: AiConfidence.high,
          questionKind: AiQuestionKind.advice,
        ),
      );

      final outcome = await notifier(c).classifyAndMatch('Can I afford a phone?');

      expect(outcome, isA<CorrectionNotCorrection>());
      expect((outcome as CorrectionNotCorrection).kind, AiQuestionKind.advice);
    });

    test('a balance fix finds the account it names, with the amount', () async {
      final (c, repo) = await setUpContainer(
        const [],
        intent: const AiCorrectionIntent(
          isCorrection: false,
          confidence: AiConfidence.high,
          isBalanceFix: true,
          accountHint: 'bca',
          realBalance: 1200000,
        ),
      );

      final outcome = await notifier(c).classifyAndMatch('my BCA actually has 1.2jt');

      final request = outcome as BalanceFixRequest;
      expect(request.candidates.map((a) => a.name), ['BCA']);
      expect(request.realBalance, 1200000);
      expect(repo.calls, isEmpty, reason: 'nothing is asked of the AI');
      expect(c.read(chatQaProvider).isLoading, isFalse);
    });

    test('a balance fix with no account named offers every account', () async {
      final (c, _) = await setUpContainer(
        const [],
        intent: const AiCorrectionIntent(
          isCorrection: false,
          confidence: AiConfidence.medium,
          isBalanceFix: true,
          realBalance: 50000,
        ),
      );

      final outcome = await notifier(c).classifyAndMatch('it is 50rb now');

      expect((outcome as BalanceFixRequest).candidates.map((a) => a.name), ['BCA', 'DANA']);
    });

    test('a question with no kind is a facts question', () async {
      final (c, _) = await setUpContainer(const []);

      final outcome = await notifier(c).classifyAndMatch('How much on food?');

      expect((outcome as CorrectionNotCorrection).kind, AiQuestionKind.facts);
    });
  });

  group('the request body', () {
    final history = [
      const ChatMessage(id: '1', role: ChatRole.user, content: 'Hello'),
      const ChatMessage(id: '2', role: ChatRole.assistant, content: 'Boom', isError: true),
      const ChatMessage(id: '3', role: ChatRole.user, content: 'Hello again'),
    ];

    test('leaves out error messages, which the assistant never said', () {
      final body = AiAnalyzerRepository.chatRequestBody(
        history: history,
        context: const {},
        kind: AiQuestionKind.facts,
      );

      expect(body['messages'], [
        {'role': 'user', 'content': 'Hello'},
        {'role': 'user', 'content': 'Hello again'},
      ]);
    });

    test('names the mode, and sends tool turns and final only when there are any', () {
      final plain = AiAnalyzerRepository.chatRequestBody(
        history: history,
        context: const {'a': 1},
        kind: AiQuestionKind.advice,
        now: DateTime(2026, 12, 1),
      );
      expect(plain['mode'], 'advice');
      expect(plain['context'], {'a': 1});
      expect(plain['clientNow'], '2026-12-01T00:00:00.000');
      expect(plain.containsKey('tool_turns'), isFalse);
      expect(plain.containsKey('final'), isFalse);

      final later = AiAnalyzerRepository.chatRequestBody(
        history: history,
        context: const {},
        kind: AiQuestionKind.facts,
        toolTurns: [
          {'role': 'assistant', 'content': <Object>[]},
        ],
        finalRound: true,
      );
      expect(later['mode'], 'facts');
      expect(later['tool_turns'], hasLength(1));
      expect(later['final'], isTrue);
    });
  });

  group('ChatReply.tryParse', () {
    test('reads an answer', () {
      final reply = ChatReply.tryParse({'ok': true, 'answer': 'Hi'});

      expect((reply as ChatAnswer).text, 'Hi');
    });

    test('reads a request for lookups, keeping the model turn as it came', () {
      final reply = ChatReply.tryParse({
        'ok': true,
        'tool_calls': [
          {'id': 't1', 'name': 'category_by_month', 'input': {'category': 'Food'}},
        ],
        'assistant_content': [
          {'type': 'thinking', 'thinking': '', 'signature': 's'},
          {'type': 'tool_use', 'id': 't1', 'name': 'category_by_month', 'input': {'category': 'Food'}},
        ],
      });

      final request = reply as ChatToolRequest;
      expect(request.calls.single.name, 'category_by_month');
      expect(request.calls.single.input, {'category': 'Food'});
      expect(request.assistantContent, hasLength(2));
      expect(request.assistantContent.first['signature'], 's');
    });

    test('is null for a failure or for anything it does not understand', () {
      expect(ChatReply.tryParse({'ok': false, 'error': 'x'}), isNull);
      expect(ChatReply.tryParse('nope'), isNull);
      expect(ChatReply.tryParse(null), isNull);
      expect(ChatReply.tryParse({'ok': true}), isNull);
      expect(ChatReply.tryParse({'ok': true, 'tool_calls': [], 'assistant_content': []}), isNull);
      expect(
        ChatReply.tryParse({
          'ok': true,
          'tool_calls': [
            {'name': 'x'},
          ],
          'assistant_content': [<String, dynamic>{}],
        }),
        isNull,
      );
    });
  });

  group('AiCorrectionIntent.questionKind', () {
    Map<String, dynamic> json([Object? kind = _absent]) => {
      'is_correction': false,
      'confidence': 'high',
      if (!identical(kind, _absent)) 'question_kind': kind,
    };

    test('is facts when the function does not say', () {
      expect(AiCorrectionIntent.fromJson(json()).questionKind, AiQuestionKind.facts);
    });

    test('reads a balance fix, and is not one by default', () {
      final fix = AiCorrectionIntent.fromJson({
        ...json(),
        'is_balance_fix': true,
        'account_hint': 'BCA',
        'real_balance': 1200000,
      });
      expect(fix.isBalanceFix, isTrue);
      expect(fix.accountHint, 'BCA');
      expect(fix.realBalance, 1200000);

      final plain = AiCorrectionIntent.fromJson(json());
      expect(plain.isBalanceFix, isFalse);
      expect(plain.accountHint, isNull);
      expect(plain.realBalance, isNull);
    });

    test('reads advice, and treats anything unknown as facts', () {
      expect(AiCorrectionIntent.fromJson(json('advice')).questionKind, AiQuestionKind.advice);
      expect(AiCorrectionIntent.fromJson(json('facts')).questionKind, AiQuestionKind.facts);
      expect(AiCorrectionIntent.fromJson(json('banter')).questionKind, AiQuestionKind.facts);
    });
  });
}

const _absent = Object();
