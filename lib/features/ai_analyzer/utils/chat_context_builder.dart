import '../../../data/models/category_model.dart';
import '../../../data/models/transaction_model.dart';
import '../../../data/models/transaction_type.dart';
import '../../../data/models/wishlist_model.dart';
import '../../../core/constants/default_categories.dart';
import '../../accounts/utils/corrections.dart';
import '../../reports/repository/report_repository.dart';

/// Builds the aggregated payload sent to the `chat-qa` Edge Function. Only
/// summaries/aggregates ever leave the device — never raw transaction rows.
Map<String, dynamic> buildChatContext({
  required List<TransactionModel> transactions,
  required List<CategoryModel> categories,
  required List<WishlistModel> wishlists,
  required double allTimeBalance,
  List<TransactionModel> corrections = const [],
  DateTime? now,
}) {
  const repo = ReportRepository();
  final weekly = repo.weeklyBuckets(transactions, categories, now: now);
  final monthly = repo.monthlyBuckets(transactions, categories, now: now);

  // Named periods, so "last week" or "this month" needs no working out from
  // the buckets below. Weeks run Monday to Sunday, as in "weekly".
  Map<String, dynamic> period(DateTime from, DateTime to, double income, double expense,
          Map<String, double> byCategory) =>
      {
        'from': _date(from),
        'to': _date(to),
        'income': income,
        'expense': expense,
        'expense_by_category': byCategory,
      };
  final thisWeek = weekly.last;
  final lastWeek = weekly[weekly.length - 2];
  final thisMonth = monthly.last;
  final lastMonth = monthly[monthly.length - 2];

  return {
    'current_balance': allTimeBalance,
    'periods': {
      'this_week': period(thisWeek.weekStart, _plusDays(thisWeek.weekStart, 6), thisWeek.totalIncome,
          thisWeek.totalExpense, thisWeek.expenseByCategory),
      'last_week': period(lastWeek.weekStart, _plusDays(lastWeek.weekStart, 6), lastWeek.totalIncome,
          lastWeek.totalExpense, lastWeek.expenseByCategory),
      'this_month': period(thisMonth.month, _lastDayOf(thisMonth.month), thisMonth.totalIncome,
          thisMonth.totalExpense, thisMonth.expenseByCategory),
      'last_month': period(lastMonth.month, _lastDayOf(lastMonth.month), lastMonth.totalIncome,
          lastMonth.totalExpense, lastMonth.expenseByCategory),
    },
    // The names the user files things under, so a question can be matched to
    // the right one ("transport" may be "Transportasi" here).
    'categories': {
      'expense': [
        for (final c in categories)
          if (!c.isDeleted &&
              c.type == TransactionType.expense &&
              !DefaultCategories.isSystemCategory(c.id))
            c.name,
      ],
      'income': [
        for (final c in categories)
          if (!c.isDeleted &&
              c.type == TransactionType.income &&
              !DefaultCategories.isSystemCategory(c.id))
            c.name,
      ],
    },
    'weekly': [
      for (final b in weekly)
        {
          'week_start': b.weekStart.toIso8601String().split('T').first,
          'income': b.totalIncome,
          'expense': b.totalExpense,
          'expense_by_category': b.expenseByCategory,
        },
    ],
    'monthly': [
      for (final b in monthly)
        {
          'month': '${b.month.year}-${b.month.month.toString().padLeft(2, '0')}',
          'income': b.totalIncome,
          'expense': b.totalExpense,
          'expense_by_category': b.expenseByCategory,
        },
    ],
    'balance_corrections': _correctionsByMonth(corrections, now ?? DateTime.now()),
    'wishlist_goals': [
      for (final w in wishlists.where((w) => !w.isDeleted))
        {
          'name': w.name,
          'target_amount': w.targetAmount,
          'current_amount': w.currentAmount,
          'deadline': w.deadline?.toIso8601String().split('T').first,
          'is_completed': w.isCompleted,
        },
    ],
  };
}

/// What balance corrections added up to in each of the last 12 months, oldest
/// first, leaving out months with none. A correction closes the gap between the
/// balance the app worked out and the real one, so a negative figure is money
/// that left an account without a logged transaction. They are not part of the
/// income or expense above, but they are in `current_balance`.
List<Map<String, dynamic>> _correctionsByMonth(
  List<TransactionModel> corrections,
  DateTime now,
) {
  final firstMonth = DateTime(now.year, now.month - 11);
  final net = <String, double>{};
  final count = <String, int>{};

  for (final c in corrections) {
    if (!isCorrection(c) || c.isDeleted) continue;
    final month = DateTime(c.date.year, c.date.month);
    if (month.isBefore(firstMonth) || month.isAfter(DateTime(now.year, now.month))) continue;
    final key = '${month.year}-${month.month.toString().padLeft(2, '0')}';
    net[key] = (net[key] ?? 0) + (c.type == TransactionType.income ? c.amount : -c.amount);
    count[key] = (count[key] ?? 0) + 1;
  }

  final months = net.keys.toList()..sort();
  return [
    for (final key in months) {'month': key, 'net': net[key], 'count': count[key]},
  ];
}

String _date(DateTime date) => date.toIso8601String().split('T').first;

DateTime _plusDays(DateTime date, int days) => DateTime(date.year, date.month, date.day + days);

DateTime _lastDayOf(DateTime month) => DateTime(month.year, month.month + 1, 0);
