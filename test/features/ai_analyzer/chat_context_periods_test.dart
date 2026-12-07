import 'package:crowzy_finance/core/constants/default_categories.dart';
import 'package:crowzy_finance/data/models/category_model.dart';
import 'package:crowzy_finance/data/models/transaction_model.dart';
import 'package:crowzy_finance/data/models/transaction_type.dart';
import 'package:crowzy_finance/features/ai_analyzer/utils/chat_context_builder.dart';
import 'package:flutter_test/flutter_test.dart';

CategoryModel _category(String id, String name, {bool income = false, bool deleted = false}) =>
    CategoryModel(
      id: id,
      name: name,
      icon: 'category',
      type: income ? TransactionType.income : TransactionType.expense,
      isDeleted: deleted,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );

TransactionModel _tx(DateTime date, double amount, String category, {bool income = false}) =>
    TransactionModel(
      id: '$date-$amount-$category',
      userId: 'u1',
      amount: amount,
      type: income ? TransactionType.income : TransactionType.expense,
      categoryId: category,
      date: date,
      createdAt: date,
      updatedAt: date,
    );

void main() {
  // Monday 7 December 2026: last week is 30 Nov - 6 Dec.
  final now = DateTime(2026, 12, 7, 9);

  final categories = [
    _category('food', 'Food'),
    _category('trans', 'Transportasi'),
    _category('salary', 'Salary', income: true),
    _category('old', 'Old stuff', deleted: true),
    CategoryModel(
      id: DefaultCategories.transferOutId,
      name: 'Transfer Out',
      icon: 'swap_horiz',
      type: TransactionType.expense,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    ),
  ];

  Map<String, dynamic> build(List<TransactionModel> transactions) => buildChatContext(
    transactions: transactions,
    categories: categories,
    wishlists: const [],
    allTimeBalance: 0,
    now: now,
  );

  test('last week is the Monday-to-Sunday week before this one, with its categories', () {
    final context = build([
      _tx(DateTime(2026, 11, 30), 50000, 'food'),
      _tx(DateTime(2026, 12, 6, 20), 30500, 'food'),
      _tx(DateTime(2026, 12, 3), 12000, 'trans'),
      _tx(DateTime(2026, 11, 29), 999, 'food'),
      _tx(DateTime(2026, 12, 7), 7000, 'food'),
    ]);

    final lastWeek = (context['periods'] as Map)['last_week'] as Map;
    expect(lastWeek['from'], '2026-11-30');
    expect(lastWeek['to'], '2026-12-06');
    expect(lastWeek['expense'], 92500.0);
    expect(lastWeek['expense_by_category'], {'Food': 80500.0, 'Transportasi': 12000.0});

    final thisWeek = (context['periods'] as Map)['this_week'] as Map;
    expect(thisWeek['from'], '2026-12-07');
    expect(thisWeek['to'], '2026-12-13');
    expect(thisWeek['expense'], 7000.0);
  });

  test('this month and last month run from the first to the last day', () {
    final context = build([
      _tx(DateTime(2026, 12, 1), 5000000, 'salary', income: true),
      _tx(DateTime(2026, 11, 15), 200000, 'food'),
    ]);

    final periods = context['periods'] as Map;
    expect(periods['this_month'], {
      'from': '2026-12-01',
      'to': '2026-12-31',
      'income': 5000000.0,
      'expense': 0.0,
      'expense_by_category': <String, double>{},
    });
    expect((periods['last_month'] as Map)['from'], '2026-11-01');
    expect((periods['last_month'] as Map)['to'], '2026-11-30');
    expect((periods['last_month'] as Map)['expense'], 200000.0);
  });

  test("lists the user's own category names, without deleted or system ones", () {
    final context = build(const []);

    expect(context['categories'], {
      'expense': ['Food', 'Transportasi'],
      'income': ['Salary'],
    });
  });
}
