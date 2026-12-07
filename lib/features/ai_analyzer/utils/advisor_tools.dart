import '../../../data/models/category_model.dart';
import '../../../data/models/transaction_model.dart';
import '../../../data/models/transaction_type.dart';

/// The read-only questions the model may ask about the user's records, answered
/// here on the device. Every answer is an aggregate (totals, counts, shares):
/// no single transaction is ever returned. The tool names and inputs are
/// declared once, in the `chat-qa` Edge Function; [names] must match them.
///
/// [spending] is the spending list: transfers and balance corrections are
/// already left out of it.
class AdvisorTools {
  AdvisorTools({
    required this.spending,
    required this.categories,
    DateTime? now,
  }) : _now = now ?? DateTime.now();

  final List<TransactionModel> spending;
  final List<CategoryModel> categories;
  final DateTime _now;

  static const totalsForRange = 'totals_for_range';
  static const spendingByCategory = 'spending_by_category';
  static const categoryByMonth = 'category_by_month';

  static const names = [totalsForRange, spendingByCategory, categoryByMonth];

  /// Longest range a question may cover, and the most categories one answer lists.
  static const maxRangeDays = 731;
  static const maxCategories = 15;
  static const maxMonths = 12;

  /// Runs [name] with [input]. Never throws: a request that cannot be answered
  /// comes back as `{error: ...}` for the model to read.
  Map<String, dynamic> run(String name, Map<String, dynamic> input) {
    try {
      return switch (name) {
        totalsForRange => _totals(input),
        spendingByCategory => _byCategory(input),
        categoryByMonth => _categoryByMonth(input),
        _ => {'error': 'Unknown tool "$name".'},
      };
    } catch (_) {
      return {'error': 'Could not answer that request.'};
    }
  }

  Map<String, dynamic> _totals(Map<String, dynamic> input) {
    final range = _range(input);
    if (range.error != null) return {'error': range.error};

    final inRange = _inRange(range.from!, range.to!);
    var income = 0.0;
    var expense = 0.0;
    for (final t in inRange) {
      if (t.type == TransactionType.income) {
        income += t.amount;
      } else {
        expense += t.amount;
      }
    }

    // A range that runs into the future is averaged over the days so far.
    final today = DateTime(_now.year, _now.month, _now.day);
    final lastCounted = range.to!.isAfter(today) ? today : range.to!;
    final days = lastCounted.difference(range.from!).inDays + 1;

    return {
      'from': _date(range.from!),
      'to': _date(range.to!),
      'income': _money(income),
      'expense': _money(expense),
      'net': _money(income - expense),
      'days': days < 0 ? 0 : days,
      'avg_daily_expense': days > 0 ? _money(expense / days) : null,
      'transactions': inRange.length,
    };
  }

  Map<String, dynamic> _byCategory(Map<String, dynamic> input) {
    final range = _range(input);
    if (range.error != null) return {'error': range.error};

    final typeName = input['type'];
    if (typeName != null && typeName != 'expense' && typeName != 'income') {
      return {'error': 'type must be "expense" or "income".'};
    }
    final type = typeName == 'income' ? TransactionType.income : TransactionType.expense;

    final names = {for (final c in categories) c.id: c.name};
    final totals = <String, double>{};
    final counts = <String, int>{};
    for (final t in _inRange(range.from!, range.to!)) {
      if (t.type != type) continue;
      final name = names[t.categoryId] ?? 'Uncategorized';
      totals[name] = (totals[name] ?? 0) + t.amount;
      counts[name] = (counts[name] ?? 0) + 1;
    }

    final ranked = totals.keys.toList()..sort((a, b) => totals[b]!.compareTo(totals[a]!));
    final grand = totals.values.fold(0.0, (a, b) => a + b);
    final shown = ranked.take(maxCategories).toList();
    final rest = ranked.skip(maxCategories).fold(0.0, (sum, k) => sum + totals[k]!);

    return {
      'from': _date(range.from!),
      'to': _date(range.to!),
      'type': type.name,
      'total': _money(grand),
      'categories': [
        for (final name in shown)
          {
            'category': name,
            'total': _money(totals[name]!),
            'count': counts[name],
            'share_percent': grand > 0 ? _oneDecimal(totals[name]! / grand * 100) : 0.0,
          },
      ],
      if (rest > 0) 'other_categories_total': _money(rest),
    };
  }

  Map<String, dynamic> _categoryByMonth(Map<String, dynamic> input) {
    final wanted = (input['category'] as String?)?.trim().toLowerCase();
    if (wanted == null || wanted.isEmpty) return {'error': 'category is required.'};

    final months = input['months'] ?? 6;
    if (months is! num || months < 1 || months > maxMonths) {
      return {'error': 'months must be between 1 and $maxMonths.'};
    }

    final matched = _matchCategories(wanted);
    final ids = {for (final c in matched) c.id};
    if (ids.isEmpty) {
      return {
        'error': 'No category called "${input['category']}".',
        'categories': [for (final c in categories.take(30)) c.name],
      };
    }

    final count = months.toInt();
    final firstMonth = DateTime(_now.year, _now.month - (count - 1));
    final totals = List<double>.filled(count, 0);
    final counts = List<int>.filled(count, 0);
    for (final t in spending) {
      if (!ids.contains(t.categoryId)) continue;
      final index = (t.date.year - firstMonth.year) * 12 + t.date.month - firstMonth.month;
      if (index < 0 || index >= count) continue;
      totals[index] += t.amount;
      counts[index]++;
    }

    return {
      'category': input['category'],
      // Which of the user's categories were counted, when the name was not exact.
      'matched_categories': {for (final c in matched) c.name}.toList(),
      'months': [
        for (var i = 0; i < count; i++)
          {
            'month': _month(DateTime(firstMonth.year, firstMonth.month + i)),
            'total': _money(totals[i]),
            'count': counts[i],
          },
      ],
      'average_per_month': _money(totals.fold(0.0, (a, b) => a + b) / count),
    };
  }

  /// The categories a name refers to: those with exactly that name, ignoring
  /// case; failing that, those whose name contains it or is contained in it
  /// ("transport" finds "Transportasi", "food & drinks" finds "Food").
  List<CategoryModel> _matchCategories(String wanted) {
    String norm(String name) => name.trim().toLowerCase();
    final live = categories.where((c) => !c.isDeleted).toList();
    final exact = live.where((c) => norm(c.name) == wanted).toList();
    if (exact.isNotEmpty) return exact;
    return live.where((c) {
      final name = norm(c.name);
      return name.isNotEmpty && (name.contains(wanted) || wanted.contains(name));
    }).toList();
  }

  List<TransactionModel> _inRange(DateTime from, DateTime to) {
    final end = DateTime(to.year, to.month, to.day + 1);
    return [
      for (final t in spending)
        if (!t.date.isBefore(from) && t.date.isBefore(end)) t,
    ];
  }

  ({DateTime? from, DateTime? to, String? error}) _range(Map<String, dynamic> input) {
    final from = _parseDate(input['from']);
    final to = _parseDate(input['to']);
    if (from == null || to == null) {
      return (from: null, to: null, error: 'from and to are required, as YYYY-MM-DD.');
    }
    if (to.isBefore(from)) return (from: null, to: null, error: 'to is before from.');
    if (to.difference(from).inDays + 1 > maxRangeDays) {
      return (from: null, to: null, error: 'The range is limited to two years.');
    }
    return (from: from, to: to, error: null);
  }

  DateTime? _parseDate(Object? value) {
    if (value is! String || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) return null;
    final parsed = DateTime.tryParse(value);
    // DateTime.tryParse rolls 2026-02-31 over into March; refuse it instead.
    if (parsed == null || _date(parsed) != value) return null;
    return parsed;
  }
}

double _money(double value) => value.roundToDouble();

double _oneDecimal(double value) => (value * 10).roundToDouble() / 10;

String _date(DateTime date) => date.toIso8601String().split('T').first;

String _month(DateTime date) => '${date.year}-${date.month.toString().padLeft(2, '0')}';
