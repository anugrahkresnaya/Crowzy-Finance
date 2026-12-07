import 'package:crowzy_finance/data/models/category_model.dart';
import 'package:crowzy_finance/data/models/transaction_model.dart';
import 'package:crowzy_finance/data/models/transaction_type.dart';
import 'package:crowzy_finance/features/ai_analyzer/utils/advisor_tools.dart';
import 'package:flutter_test/flutter_test.dart';

CategoryModel _category(String id, String name, {bool income = false}) => CategoryModel(
  id: id,
  name: name,
  icon: 'category',
  type: income ? TransactionType.income : TransactionType.expense,
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
);

TransactionModel _tx(
  DateTime date,
  double amount, {
  String category = 'food',
  bool income = false,
}) => TransactionModel(
  id: '${date.toIso8601String()}-$amount-$category',
  userId: 'u1',
  amount: amount,
  type: income ? TransactionType.income : TransactionType.expense,
  categoryId: category,
  date: date,
  createdAt: date,
  updatedAt: date,
);

void main() {
  final now = DateTime(2026, 12, 15, 10);

  final spending = [
    _tx(DateTime(2026, 12, 1), 5000000, category: 'salary', income: true),
    _tx(DateTime(2026, 12, 3), 100000),
    _tx(DateTime(2026, 12, 3, 20), 50000),
    _tx(DateTime(2026, 12, 8), 300000, category: 'fun'),
    _tx(DateTime(2026, 11, 20), 200000),
    _tx(DateTime(2026, 10, 5), 400000),
    _tx(DateTime(2026, 10, 6), 70000, category: 'gone'),
  ];

  final tools = AdvisorTools(
    spending: spending,
    categories: [
      _category('food', 'Food'),
      _category('fun', 'Fun'),
      _category('salary', 'Salary', income: true),
    ],
    now: now,
  );

  test('the names match what the edge function declares', () {
    expect(AdvisorTools.names, ['totals_for_range', 'spending_by_category', 'category_by_month']);
  });

  group('totals_for_range', () {
    test('adds up income and expense in the range, ends included', () {
      final result = tools.run('totals_for_range', {'from': '2026-12-01', 'to': '2026-12-08'});

      expect(result['income'], 5000000.0);
      expect(result['expense'], 450000.0);
      expect(result['net'], 4550000.0);
      expect(result['days'], 8);
      expect(result['avg_daily_expense'], 56250.0);
      expect(result['transactions'], 4);
    });

    test('the last day counts to the end of the day', () {
      final result = tools.run('totals_for_range', {'from': '2026-12-03', 'to': '2026-12-03'});

      expect(result['expense'], 150000.0);
    });

    test('a range into the future is averaged over the days so far', () {
      final result = tools.run('totals_for_range', {'from': '2026-12-01', 'to': '2026-12-31'});

      expect(result['days'], 15);
      expect(result['avg_daily_expense'], 30000.0);
    });

    test('a range wholly in the future has no average', () {
      final result = tools.run('totals_for_range', {'from': '2027-01-01', 'to': '2027-01-31'});

      expect(result['days'], 0);
      expect(result['avg_daily_expense'], isNull);
      expect(result['expense'], 0.0);
    });
  });

  group('spending_by_category', () {
    test('ranks categories by what was spent, with count and share', () {
      final result = tools.run('spending_by_category', {'from': '2026-12-01', 'to': '2026-12-31'});

      expect(result['total'], 450000.0);
      expect(result['categories'], [
        {'category': 'Fun', 'total': 300000.0, 'count': 1, 'share_percent': 66.7},
        {'category': 'Food', 'total': 150000.0, 'count': 2, 'share_percent': 33.3},
      ]);
    });

    test('can list income instead', () {
      final result = tools.run('spending_by_category', {
        'from': '2026-12-01',
        'to': '2026-12-31',
        'type': 'income',
      });

      expect(result['categories'], [
        {'category': 'Salary', 'total': 5000000.0, 'count': 1, 'share_percent': 100.0},
      ]);
    });

    test('a category that no longer exists is called Uncategorized', () {
      final result = tools.run('spending_by_category', {'from': '2026-10-01', 'to': '2026-10-31'});

      expect((result['categories'] as List).map((c) => (c as Map)['category']), [
        'Food',
        'Uncategorized',
      ]);
    });

    test('lists at most 15 categories and totals the rest apart', () {
      final many = AdvisorTools(
        spending: [
          for (var i = 1; i <= 18; i++) _tx(DateTime(2026, 12, 2), i * 1000.0, category: 'c$i'),
        ],
        categories: [for (var i = 1; i <= 18; i++) _category('c$i', 'Category $i')],
        now: now,
      );

      final result = many.run('spending_by_category', {'from': '2026-12-01', 'to': '2026-12-31'});

      expect(result['categories'], hasLength(15));
      // The three smallest: 1.000 + 2.000 + 3.000.
      expect(result['other_categories_total'], 6000.0);
      expect(result['total'], 171000.0);
    });

    test('refuses a type it does not know', () {
      final result = tools.run('spending_by_category', {
        'from': '2026-12-01',
        'to': '2026-12-31',
        'type': 'transfer',
      });

      expect(result.containsKey('error'), isTrue);
    });
  });

  group('category_by_month', () {
    test('gives each month ending with this one, zero-filled, found by name in any case', () {
      final result = tools.run('category_by_month', {'category': 'food', 'months': 3});

      expect(result['months'], [
        {'month': '2026-10', 'total': 400000.0, 'count': 1},
        {'month': '2026-11', 'total': 200000.0, 'count': 1},
        {'month': '2026-12', 'total': 150000.0, 'count': 2},
      ]);
      expect(result['average_per_month'], 250000.0);
    });

    test('a partial name finds the category, and says which one it counted', () {
      final indonesian = AdvisorTools(
        spending: [_tx(DateTime(2026, 12, 2), 25000, category: 'trans')],
        categories: [_category('trans', 'Transportasi'), _category('food', 'Food')],
        now: now,
      );

      final result = indonesian.run('category_by_month', {'category': 'transport', 'months': 1});

      expect(result['matched_categories'], ['Transportasi']);
      expect(result['months'], [
        {'month': '2026-12', 'total': 25000.0, 'count': 1},
      ]);
    });

    test('a longer phrase that contains the name also finds it', () {
      final result = tools.run('category_by_month', {'category': 'food and drinks', 'months': 1});

      expect(result['matched_categories'], ['Food']);
    });

    test('an exact name wins over partial ones', () {
      final both = AdvisorTools(
        spending: [
          _tx(DateTime(2026, 12, 2), 1000, category: 'a'),
          _tx(DateTime(2026, 12, 2), 9000, category: 'b'),
        ],
        categories: [_category('a', 'Fun'), _category('b', 'Fun money')],
        now: now,
      );

      final result = both.run('category_by_month', {'category': 'fun', 'months': 1});

      expect(result['matched_categories'], ['Fun']);
      expect((result['months'] as List).single, {'month': '2026-12', 'total': 1000.0, 'count': 1});
    });

    test('defaults to six months', () {
      final result = tools.run('category_by_month', {'category': 'Food'});

      expect(result['months'], hasLength(6));
    });

    test('an unknown category lists the ones there are', () {
      final result = tools.run('category_by_month', {'category': 'Pets'});

      expect(result['error'], contains('Pets'));
      expect(result['categories'], ['Food', 'Fun', 'Salary']);
    });

    test('refuses a missing category and too many months', () {
      expect(tools.run('category_by_month', {}).containsKey('error'), isTrue);
      expect(
        tools.run('category_by_month', {'category': 'Food', 'months': 24}).containsKey('error'),
        isTrue,
      );
      expect(
        tools.run('category_by_month', {'category': 'Food', 'months': 'many'}).containsKey('error'),
        isTrue,
      );
    });
  });

  group('bad input never throws', () {
    test('an unknown tool', () {
      expect(tools.run('delete_everything', {})['error'], contains('delete_everything'));
    });

    test('missing, malformed or impossible dates', () {
      for (final input in <Map<String, dynamic>>[
        {},
        {'from': '2026-12-01'},
        {'from': 'yesterday', 'to': 'today'},
        {'from': '2026-02-31', 'to': '2026-03-05'},
        {'from': 20261201, 'to': 20261231},
        {'from': '2026-12-10', 'to': '2026-12-01'},
      ]) {
        expect(
          tools.run('totals_for_range', input).containsKey('error'),
          isTrue,
          reason: '$input',
        );
      }
    });

    test('a range longer than two years', () {
      final result = tools.run('totals_for_range', {'from': '2024-01-01', 'to': '2026-12-31'});

      expect(result['error'], contains('two years'));
    });

    test('two years is the most allowed', () {
      final result = tools.run('totals_for_range', {'from': '2025-01-01', 'to': '2026-12-31'});

      expect(result.containsKey('error'), isFalse);
    });
  });
}
