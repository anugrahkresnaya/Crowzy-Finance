import 'package:crowzy_finance/data/models/transaction_model.dart';
import 'package:crowzy_finance/data/models/transaction_type.dart';
import 'package:crowzy_finance/features/accounts/utils/corrections.dart';
import 'package:crowzy_finance/features/ai_analyzer/utils/chat_context_builder.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 12, 15);

  TransactionModel correction(
    String id,
    double amount,
    TransactionType type,
    DateTime date, {
    bool deleted = false,
  }) => TransactionModel(
    id: id,
    userId: 'u1',
    amount: amount,
    type: type,
    categoryId: correctionCategoryFor(type),
    accountId: 'bca',
    date: date,
    createdAt: date,
    updatedAt: date,
    isDeleted: deleted,
  );

  List<Map<String, dynamic>> corrections(List<TransactionModel> rows) {
    final context = buildChatContext(
      transactions: const [],
      categories: const [],
      wishlists: const [],
      allTimeBalance: 0,
      corrections: rows,
      now: now,
    );
    return (context['balance_corrections'] as List).cast<Map<String, dynamic>>();
  }

  test('says nothing about corrections when there are none', () {
    expect(corrections(const []), isEmpty);
  });

  test('adds each month up, signed, oldest first, with how many there were', () {
    final result = corrections([
      correction('a', 100000, TransactionType.expense, DateTime(2026, 12, 2)),
      correction('b', 30000, TransactionType.income, DateTime(2026, 12, 9)),
      correction('c', 5000, TransactionType.expense, DateTime(2026, 10, 20)),
    ]);

    expect(result, [
      {'month': '2026-10', 'net': -5000.0, 'count': 1},
      {'month': '2026-12', 'net': -70000.0, 'count': 2},
    ]);
  });

  test('leaves out deleted corrections, other categories and months over a year back', () {
    final lunch = TransactionModel(
      id: 'lunch',
      userId: 'u1',
      amount: 68000,
      type: TransactionType.expense,
      categoryId: 'food',
      date: DateTime(2026, 12, 1),
      createdAt: DateTime(2026, 12, 1),
      updatedAt: DateTime(2026, 12, 1),
    );
    final result = corrections([
      correction('gone', 9000, TransactionType.expense, DateTime(2026, 12, 3), deleted: true),
      correction('old', 9000, TransactionType.expense, DateTime(2025, 11, 30)),
      correction('edge', 4000, TransactionType.income, DateTime(2026, 1, 1)),
      lunch,
    ]);

    expect(result, [
      {'month': '2026-01', 'net': 4000.0, 'count': 1},
    ]);
  });
}
