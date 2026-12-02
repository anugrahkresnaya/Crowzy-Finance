import 'package:crowzy_finance/data/models/account_model.dart';
import 'package:crowzy_finance/data/models/account_type.dart';
import 'package:crowzy_finance/data/models/category_model.dart';
import 'package:crowzy_finance/data/models/transaction_model.dart';
import 'package:crowzy_finance/data/models/transaction_type.dart';
import 'package:crowzy_finance/data/models/wishlist_model.dart';
import 'package:crowzy_finance/features/accounts/utils/account_balance.dart';
import 'package:crowzy_finance/features/accounts/utils/corrections.dart';
import 'package:crowzy_finance/features/ai_analyzer/utils/advisor_snapshot_builder.dart';
import 'package:flutter_test/flutter_test.dart';

final _created = DateTime(2026, 1, 1);

AccountModel _account(
  String id,
  String name,
  AccountType type, {
  bool main = false,
  bool archived = false,
}) => AccountModel(
  id: id,
  userId: 'u1',
  name: name,
  type: type,
  isMain: main,
  isArchived: archived,
  createdAt: _created,
  updatedAt: _created,
);

CategoryModel _category(String id, String name) => CategoryModel(
  id: id,
  name: name,
  icon: 'category',
  type: TransactionType.expense,
  createdAt: _created,
  updatedAt: _created,
);

TransactionModel _tx(
  DateTime date,
  double amount,
  TransactionType type, {
  String category = 'food',
}) => TransactionModel(
  id: '${date.toIso8601String()}-$amount-${type.name}-$category',
  userId: 'u1',
  amount: amount,
  type: type,
  categoryId: category,
  date: date,
  createdAt: date,
  updatedAt: date,
);

TransactionModel _correction(DateTime date, double amount, TransactionType type) =>
    _tx(date, amount, type, category: correctionCategoryFor(type));

WishlistModel _goal(
  String name, {
  double target = 12000000,
  double current = 3000000,
  DateTime? deadline,
  DateTime? createdAt,
  bool deleted = false,
}) => WishlistModel(
  id: name,
  userId: 'u1',
  name: name,
  targetAmount: target,
  currentAmount: current,
  deadline: deadline,
  isDeleted: deleted,
  createdAt: createdAt ?? _created,
  updatedAt: _created,
);

void main() {
  // The 15th: a week of the month has passed, so its own pace is used.
  final now = DateTime(2026, 12, 15, 10);

  // Sep, Oct and Nov each earned 10.000.000 and spent 6.000.000; December so far
  // earned 2.000.000 and spent 1.500.000.
  final history = [
    for (final m in [9, 10, 11]) ...[
      _tx(DateTime(2026, m, 1), 10000000, TransactionType.income, category: 'salary'),
      _tx(DateTime(2026, m, 5), 6000000, TransactionType.expense),
    ],
    _tx(DateTime(2026, 12, 1), 2000000, TransactionType.income, category: 'salary'),
    _tx(DateTime(2026, 12, 3), 1500000, TransactionType.expense),
  ];

  Map<String, dynamic> build({
    List<TransactionModel>? spending,
    List<TransactionModel> corrections = const [],
    List<AccountModel>? accounts,
    Map<String, double>? balances,
    double totalBalance = 5000000,
    Map<String, double> limits = const {},
    List<WishlistModel> goals = const [],
    DateTime? at,
  }) => buildAdvisorSnapshot(
    accounts:
        accounts ??
        [
          _account('bca', 'BCA', AccountType.bank, main: true),
          _account('dana', 'DANA', AccountType.ewallet),
        ],
    balances: balances ?? {'bca': 4000000, 'dana': 1000000},
    totalBalance: totalBalance,
    spending: spending ?? history,
    corrections: corrections,
    categories: [_category('food', 'Food'), _category('fun', 'Fun')],
    categoryLimits: limits,
    wishlists: goals,
    now: at ?? now,
  );

  group('this month and a typical one', () {
    test('adds up the month so far and the days left', () {
      final snapshot = build();

      expect(snapshot['today'], '2026-12-15');
      expect(snapshot['days_left_in_month'], 16);
      expect(snapshot['month_to_date'], {
        'income': 2000000.0,
        'expense': 1500000.0,
        'avg_daily_expense': 100000.0,
      });
    });

    test('a typical month is the mean of the last three completed ones', () {
      expect(build()['typical_month'], {
        'income': 10000000.0,
        'expense': 6000000.0,
        'based_on_months': 3,
      });
    });

    test('months with nothing in them are not counted', () {
      final onlyOctober = [
        _tx(DateTime(2026, 10, 5), 4000000, TransactionType.expense),
        _tx(DateTime(2026, 12, 2), 100000, TransactionType.expense),
      ];

      expect(build(spending: onlyOctober)['typical_month'], {
        'income': 0.0,
        'expense': 4000000.0,
        'based_on_months': 1,
      });
    });

    test('without any history there is no typical month, runway or usual income', () {
      final snapshot = build(spending: const []);

      expect(snapshot['typical_month'], isNull);
      expect(snapshot['runway_months'], isNull);
      expect((snapshot['projection'] as Map)['balance_end_of_month_if_usual_income'], isNull);
    });
  });

  group('projection', () {
    test("keeps spending at this month's pace and says what happens with and without income", () {
      final projection = build()['projection'] as Map;

      // 100.000 a day for 16 more days, off a balance of 5.000.000.
      expect(projection['expected_expense_rest_of_month'], 1600000.0);
      expect(projection['balance_end_of_month_if_no_more_income'], 3400000.0);
      // The usual 10.000.000 minus the 2.000.000 already in is still to come.
      expect(projection['balance_end_of_month_if_usual_income'], 11400000.0);
    });

    test("early in the month it uses a typical month's pace instead", () {
      // The 3rd: 1.500.000 spent on day 3 would read as 500.000 a day.
      final projection = build(at: DateTime(2026, 12, 3))['projection'] as Map;

      // 6.000.000 / 31 days, over the 28 days left.
      expect(projection['expected_expense_rest_of_month'], closeTo(5419355, 1));
    });

    test('income already received beyond the usual one leaves nothing more to come', () {
      final spending = [
        ...history,
        _tx(DateTime(2026, 12, 10), 20000000, TransactionType.income, category: 'salary'),
      ];

      final projection = build(spending: spending)['projection'] as Map;

      expect(
        projection['balance_end_of_month_if_usual_income'],
        projection['balance_end_of_month_if_no_more_income'],
      );
    });

    test("runway is the balance over a typical month's spending", () {
      expect(build()['runway_months'], 0.8);
      expect(build(totalBalance: 18000000)['runway_months'], 3.0);
    });
  });

  group('accounts', () {
    test('lists active accounts with their balances, leaving archived ones out', () {
      final snapshot = build(
        accounts: [
          _account('bca', 'BCA', AccountType.bank, main: true),
          _account('old', 'Old wallet', AccountType.ewallet, archived: true),
        ],
        balances: {'bca': 4000000, 'old': 250000},
      );

      expect(snapshot['accounts'], [
        {'name': 'BCA', 'type': 'Bank', 'balance': 4000000.0, 'is_main': true},
      ]);
      expect(snapshot['archived_accounts_balance'], 250000.0);
    });

    test('says so when money sits on no account', () {
      final snapshot = build(balances: {'bca': 4000000, 'dana': 1000000, unassignedAccountId: 75000});

      expect(snapshot['unassigned_balance'], 75000.0);
    });

    test('leaves out the unassigned and archived lines when they are empty', () {
      final snapshot = build();

      expect(snapshot.containsKey('unassigned_balance'), isFalse);
      expect(snapshot.containsKey('archived_accounts_balance'), isFalse);
    });
  });

  group('budgets', () {
    test('shows spent and remaining for categories with a limit, by name', () {
      final spending = [
        ...history,
        _tx(DateTime(2026, 12, 4), 400000, TransactionType.expense),
      ];

      final budgets = build(spending: spending, limits: {'food': 1900000})['budgets'] as List;

      // Food this month: the 1.500.000 and the 400.000.
      expect(budgets, [
        {'category': 'Food', 'limit': 1900000.0, 'spent': 1900000.0, 'remaining': 0.0},
      ]);
    });

    test('an overspent budget has a negative remainder', () {
      final budgets = build(limits: {'food': 1000000})['budgets'] as List;

      expect((budgets.single as Map)['remaining'], -500000.0);
    });

    test('a limit for a category that is gone, or of zero, is left out', () {
      final budgets = build(limits: {'ghost': 500000, 'fun': 0})['budgets'] as List;

      expect(budgets, isEmpty);
    });
  });

  group('goals', () {
    test('works out what is left, per month, and where the goal should be by now', () {
      final goal = _goal(
        'Laptop',
        createdAt: DateTime(2026, 6, 15, 10),
        deadline: DateTime(2027, 6, 15, 10),
      );

      final result = (build(goals: [goal])['goals'] as List).single as Map;

      expect(result['name'], 'Laptop');
      expect(result['remaining'], 9000000.0);
      expect(result['percent_done'], 25.0);
      expect(result['deadline'], '2027-06-15');
      expect(result['months_left'], closeTo(6.0, 0.1));
      expect(result['needed_per_month'] as double, closeTo(1500000, 20000));
      // Six of twelve months have gone.
      expect(result['expected_percent_by_now'] as double, closeTo(50, 1));
    });

    test('a goal with no deadline has no pace', () {
      final result = (build(goals: [_goal('Someday')])['goals'] as List).single as Map;

      expect(result['months_left'], isNull);
      expect(result['needed_per_month'], isNull);
      expect(result['expected_percent_by_now'], isNull);
      expect(result['remaining'], 9000000.0);
    });

    test('a goal whose deadline has passed needs nothing per month', () {
      final goal = _goal('Late', createdAt: DateTime(2026, 1, 1), deadline: DateTime(2026, 11, 1));

      final result = (build(goals: [goal])['goals'] as List).single as Map;

      expect(result['months_left'], 0.0);
      expect(result['needed_per_month'], isNull);
      expect(result['expected_percent_by_now'], 100.0);
    });

    test('completed and deleted goals are left out', () {
      final goals = build(
        goals: [
          _goal('Done', current: 12000000),
          _goal('Gone', deleted: true),
          _goal('Open'),
        ],
      )['goals'] as List;

      expect(goals.map((g) => (g as Map)['name']), ['Open']);
    });
  });

  group('data quality', () {
    test('counts the days with an entry in the last two weeks', () {
      final spending = [
        _tx(DateTime(2026, 12, 15), 1000, TransactionType.expense),
        _tx(DateTime(2026, 12, 15, 20), 2000, TransactionType.expense),
        _tx(DateTime(2026, 12, 12), 1000, TransactionType.expense),
        _tx(DateTime(2026, 12, 2), 1000, TransactionType.expense),
        _tx(DateTime(2026, 12, 1), 1000, TransactionType.expense),
      ];

      final quality = build(spending: spending)['data_quality'] as Map;

      // The 15th, the 12th and the 2nd; the 1st is 14 days back, outside the window.
      expect(quality['days_with_entries_last_14'], 3);
    });

    test('adds corrections of the last 90 days, signed', () {
      final quality = build(
        corrections: [
          _correction(DateTime(2026, 12, 2), 100000, TransactionType.expense),
          _correction(DateTime(2026, 11, 1), 30000, TransactionType.income),
          _correction(DateTime(2026, 6, 1), 999999, TransactionType.expense),
        ],
      )['data_quality'] as Map;

      expect(quality['corrections_net_last_90_days'], -70000.0);
    });

    test('corrections are not part of the spending figures', () {
      final withCorrection = build(
        corrections: [_correction(DateTime(2026, 12, 2), 100000, TransactionType.expense)],
      );

      expect(withCorrection['month_to_date'], build()['month_to_date']);
    });
  });
}
