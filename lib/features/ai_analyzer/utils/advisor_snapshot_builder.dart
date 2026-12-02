import '../../../core/utils/date_formatter.dart';
import '../../../data/models/account_model.dart';
import '../../../data/models/category_model.dart';
import '../../../data/models/transaction_model.dart';
import '../../../data/models/transaction_type.dart';
import '../../../data/models/wishlist_model.dart';
import '../../accounts/utils/account_balance.dart';
import '../../accounts/utils/corrections.dart';
import '../../budgets/utils/category_spend.dart';
import '../../reports/repository/report_repository.dart';
import '../../reports/utils/report_stats.dart';

/// The figures an advisor needs to weigh a decision ("can I afford this?"),
/// worked out here so the model reasons over them instead of doing arithmetic.
/// Only summaries leave the device, never individual transactions.
///
/// [spending] is the spending list (transfers and corrections already left
/// out); balances come from [balances] and [totalBalance], which include
/// everything, corrections too.
Map<String, dynamic> buildAdvisorSnapshot({
  required List<AccountModel> accounts,
  required Map<String, double> balances,
  required double totalBalance,
  required List<TransactionModel> spending,
  required List<TransactionModel> corrections,
  required List<CategoryModel> categories,
  required Map<String, double> categoryLimits,
  required List<WishlistModel> wishlists,
  DateTime? now,
}) {
  const repo = ReportRepository();
  final today = now ?? DateTime.now();
  final month = DateFormatter.startOfMonth(today);
  final daysInMonth = DateTime(today.year, today.month + 1, 0).day;
  final daysLeft = daysInMonth - today.day;

  // This month so far.
  final monthTx = repo.transactionsForMonth(spending, today);
  final mtd = repo.summarize(monthTx);
  final avgDaily = dailyAverage(dailyExpenses(monthTx, month), month: month, now: today);

  // A typical month: the last (up to) three completed months that have data.
  final buckets = repo.monthlyBuckets(spending, categories, months: 4, now: today);
  final completed = buckets
      .take(3)
      .where((b) => b.totalIncome > 0 || b.totalExpense > 0)
      .toList();
  final typicalIncome = completed.isEmpty
      ? null
      : completed.fold(0.0, (sum, b) => sum + b.totalIncome) / completed.length;
  final typicalExpense = completed.isEmpty
      ? null
      : completed.fold(0.0, (sum, b) => sum + b.totalExpense) / completed.length;

  // Daily spend rate for the rest of the month: this month's own pace once a
  // week of it has passed, a typical month's before then (a few days say little).
  final dailyRate = today.day >= 7 || typicalExpense == null
      ? avgDaily
      : typicalExpense / daysInMonth;
  final expectedRest = dailyRate * daysLeft;
  final endIfNoMoreIncome = totalBalance - expectedRest;
  final usualIncomeStillToCome = typicalIncome == null
      ? null
      : (typicalIncome - mtd.totalIncome).clamp(0, double.infinity).toDouble();

  // Budgets: only categories with a limit.
  final categoryById = {for (final c in categories) c.id: c};
  final spentByCategory = totalsByCategory(spending, today);
  final budgets = [
    for (final entry in categoryLimits.entries)
      if (categoryById[entry.key] case final category? when entry.value > 0)
        {
          'category': category.name,
          'limit': _money(entry.value),
          'spent': _money(spentByCategory[entry.key] ?? 0),
          'remaining': _money(entry.value - (spentByCategory[entry.key] ?? 0)),
        },
  ];

  // Accounts that can be listed by name, and money that cannot.
  final active = accounts.where((a) => !a.isDeleted && !a.isArchived).toList();
  final archivedBalance = accounts
      .where((a) => !a.isDeleted && a.isArchived)
      .fold(0.0, (sum, a) => sum + (balances[a.id] ?? a.initialBalance));
  final unassigned = balances[unassignedAccountId] ?? 0;

  return {
    'today': _date(today),
    'days_left_in_month': daysLeft,
    'accounts': [
      for (final a in active)
        {
          'name': a.name,
          'type': a.type.label,
          'balance': _money(balances[a.id] ?? a.initialBalance),
          'is_main': a.isMain,
        },
    ],
    if (unassigned != 0) 'unassigned_balance': _money(unassigned),
    if (archivedBalance != 0) 'archived_accounts_balance': _money(archivedBalance),
    'month_to_date': {
      'income': _money(mtd.totalIncome),
      'expense': _money(mtd.totalExpense),
      'avg_daily_expense': _money(avgDaily),
    },
    'typical_month': completed.isEmpty
        ? null
        : {
            'income': _money(typicalIncome!),
            'expense': _money(typicalExpense!),
            'based_on_months': completed.length,
          },
    'projection': {
      'expected_expense_rest_of_month': _money(expectedRest),
      'balance_end_of_month_if_no_more_income': _money(endIfNoMoreIncome),
      'balance_end_of_month_if_usual_income': usualIncomeStillToCome == null
          ? null
          : _money(endIfNoMoreIncome + usualIncomeStillToCome),
    },
    'runway_months': typicalExpense == null || typicalExpense <= 0
        ? null
        : _oneDecimal(totalBalance / typicalExpense),
    'budgets': budgets,
    'goals': [
      for (final w in wishlists)
        if (!w.isDeleted && !w.isCompleted) _goal(w, today),
    ],
    'data_quality': {
      'days_with_entries_last_14': _daysWithEntries(spending, today, 14),
      'corrections_net_last_90_days': _money(_correctionsNet(corrections, today, 90)),
    },
  };
}

Map<String, dynamic> _goal(WishlistModel w, DateTime today) {
  final remaining = w.targetAmount - w.currentAmount;
  final deadline = w.deadline;

  double? monthsLeft;
  double? expectedPercent;
  if (deadline != null) {
    final daysLeft = deadline.difference(today).inHours / 24;
    monthsLeft = daysLeft <= 0 ? 0 : daysLeft / 30.44;

    // The same linear expectation the server's wishlist alert uses: nothing is
    // stored about when money was added, only when the goal began.
    final span = deadline.difference(w.createdAt).inSeconds;
    if (span > 0) {
      final elapsed = today.difference(w.createdAt).inSeconds;
      expectedPercent = (elapsed / span).clamp(0, 1) * 100;
    }
  }

  return {
    'name': w.name,
    'target': _money(w.targetAmount),
    'current': _money(w.currentAmount),
    'remaining': _money(remaining),
    'percent_done': w.targetAmount > 0 ? _oneDecimal(w.currentAmount / w.targetAmount * 100) : null,
    'deadline': deadline == null ? null : _date(deadline),
    'months_left': monthsLeft == null ? null : _oneDecimal(monthsLeft),
    'needed_per_month': monthsLeft == null || monthsLeft <= 0 ? null : _money(remaining / monthsLeft),
    'expected_percent_by_now': expectedPercent == null ? null : _oneDecimal(expectedPercent),
  };
}

/// How many of the last [days] days (today included) have a recorded entry: a
/// low count means the figures above may be missing things.
int _daysWithEntries(List<TransactionModel> transactions, DateTime today, int days) {
  final first = DateTime(today.year, today.month, today.day - (days - 1));
  final seen = <DateTime>{};
  for (final t in transactions) {
    final day = DateTime(t.date.year, t.date.month, t.date.day);
    if (!day.isBefore(first) && !day.isAfter(DateTime(today.year, today.month, today.day))) {
      seen.add(day);
    }
  }
  return seen.length;
}

double _correctionsNet(List<TransactionModel> corrections, DateTime today, int days) {
  final since = DateTime(today.year, today.month, today.day - days);
  var net = 0.0;
  for (final c in corrections) {
    if (!isCorrection(c) || c.isDeleted || c.date.isBefore(since) || c.date.isAfter(today)) {
      continue;
    }
    net += c.type == TransactionType.income ? c.amount : -c.amount;
  }
  return net;
}

double _money(double value) => value.roundToDouble();

double _oneDecimal(double value) => (value * 10).roundToDouble() / 10;

String _date(DateTime date) => date.toIso8601String().split('T').first;
