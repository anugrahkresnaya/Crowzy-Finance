import 'package:crowzy_finance/data/models/category_model.dart';
import 'package:crowzy_finance/data/models/transaction_model.dart';
import 'package:crowzy_finance/data/models/transaction_type.dart';
import 'package:crowzy_finance/data/models/wishlist_model.dart';
import 'package:crowzy_finance/features/accounts/utils/corrections.dart';
import 'package:crowzy_finance/features/ai_analyzer/providers/chat_qa_provider.dart';
import 'package:crowzy_finance/features/budgets/providers/budget_provider.dart';
import 'package:crowzy_finance/features/categories/providers/category_provider.dart';
import 'package:crowzy_finance/features/reports/providers/report_provider.dart';
import 'package:crowzy_finance/features/transactions/providers/transaction_provider.dart';
import 'package:crowzy_finance/features/transactions/utils/activity_feed.dart';
import 'package:crowzy_finance/features/wishlist/providers/wishlist_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// A balance correction moves a balance but is neither spending nor earning, so
/// nothing that measures spending may count it, while the balance and the
/// report's "Unexplained" line do.
late List<TransactionModel> _transactions;

class _Transactions extends TransactionList {
  @override
  Future<List<TransactionModel>> build() async => _transactions;
}

class _Wishlist extends WishlistList {
  @override
  Future<List<WishlistModel>> build() async => const [];
}

class _Categories extends CategoryList {
  @override
  Future<List<CategoryModel>> build() async => const [];
}

void main() {
  final now = DateTime.now();

  TransactionModel tx(
    String id,
    double amount,
    TransactionType type, {
    String category = 'food',
  }) => TransactionModel(
    id: id,
    userId: 'u1',
    amount: amount,
    type: type,
    categoryId: category,
    accountId: 'bca',
    date: now,
    createdAt: now,
    updatedAt: now,
  );

  setUp(() {
    // 1.000 earned, 100 spent, and the real balance turned out 250 lower.
    _transactions = [
      tx('salary', 1000, TransactionType.income, category: 'salary'),
      tx('lunch', 100, TransactionType.expense),
      tx('fix', 250, TransactionType.expense, category: correctionCategoryFor(TransactionType.expense)),
      tx('fix2', 40, TransactionType.income, category: correctionCategoryFor(TransactionType.income)),
    ];
  });

  Future<ProviderContainer> container() async {
    final c = ProviderContainer(overrides: [
      transactionListProvider.overrideWith(_Transactions.new),
      categoryListProvider.overrideWith(_Categories.new),
      wishlistListProvider.overrideWith(_Wishlist.new),
    ]);
    addTearDown(c.dispose);
    c.listen(transactionListProvider, (_, _) {});
    await c.read(transactionListProvider.future);
    return c;
  }

  test('the spending list has no correction', () async {
    final c = await container();

    expect(c.read(spendingTransactionsProvider).map((t) => t.id), ['salary', 'lunch']);
  });

  test('the month summary and the report count only the salary and the lunch', () async {
    final c = await container();

    expect(c.read(thisMonthSummaryProvider).income, 1000);
    expect(c.read(thisMonthSummaryProvider).expense, 100);
    expect(c.read(monthSummaryProvider).totalIncome, 1000);
    expect(c.read(monthSummaryProvider).totalExpense, 100);
  });

  test('budgets do not see corrections', () async {
    final c = await container();

    expect(c.read(categorySpendThisMonthProvider), {'food': 100});
    expect(c.read(categoryEarnedThisMonthProvider), {'salary': 1000});
  });

  test('the AI sees the spending without corrections, but the true balance', () async {
    final c = await container();

    final context = c.read(chatContextProvider);
    final weekly = context['weekly'] as List;
    final expense = weekly.fold<double>(0, (sum, w) => sum + (w['expense'] as double));

    expect(expense, 100);
    // 1000 - 100 - 250 + 40: the corrections are in the balance.
    expect(context['current_balance'], 690);

    // And it is told about them apart from spending: -250 + 40 this month.
    final month = '${now.year}-${now.month.toString().padLeft(2, '0')}';
    expect(context['balance_corrections'], [
      {'month': month, 'net': -210.0, 'count': 2},
    ]);
  });

  test('the home balance counts the corrections', () async {
    final c = await container();

    expect(c.read(allTimeBalanceProvider), 690);
  });

  test('the report shows the corrections apart, as unexplained', () async {
    final c = await container();

    expect(c.read(unexplainedForMonthProvider), -210);
  });

  test('a day total leaves corrections out, and a day of only corrections has none', () {
    final entries = [
      TransactionEntry(tx('lunch', 100, TransactionType.expense)),
      TransactionEntry(
        tx('fix', 250, TransactionType.expense, category: correctionCategoryFor(TransactionType.expense)),
      ),
    ];

    final day = groupActivityByDay(entries).single;
    expect(day.net, -100);
    expect(day.hasTotal, isTrue);

    final onlyCorrection = groupActivityByDay([entries.last]).single;
    expect(onlyCorrection.net, 0);
    expect(onlyCorrection.hasTotal, isFalse);
  });
}
