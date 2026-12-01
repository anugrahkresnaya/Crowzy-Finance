import 'package:crowzy_finance/core/constants/default_categories.dart';
import 'package:crowzy_finance/data/models/transaction_model.dart';
import 'package:crowzy_finance/data/models/transaction_type.dart';
import 'package:crowzy_finance/features/accounts/utils/corrections.dart';
import 'package:flutter_test/flutter_test.dart';

TransactionModel _tx(
  String id,
  double amount,
  TransactionType type, {
  String category = 'food',
  DateTime? date,
}) {
  final when = date ?? DateTime(2026, 10, 3);
  return TransactionModel(
    id: id,
    userId: 'u1',
    amount: amount,
    type: type,
    categoryId: category,
    accountId: 'bca',
    date: when,
    createdAt: when,
    updatedAt: when,
  );
}

TransactionModel _correction(double amount, TransactionType type, {DateTime? date}) => _tx(
  'c',
  amount,
  type,
  category: correctionCategoryFor(type),
  date: date,
);

void main() {
  group('isCorrection', () {
    test('is true for both correction categories only', () {
      expect(isCorrection(_correction(10, TransactionType.expense)), isTrue);
      expect(isCorrection(_correction(10, TransactionType.income)), isTrue);
      expect(isCorrection(_tx('a', 10, TransactionType.expense)), isFalse);
      expect(
        isCorrection(
          _tx('a', 10, TransactionType.expense, category: DefaultCategories.transferOutId),
        ),
        isFalse,
      );
    });

    test('is a system category, so pickers hide it', () {
      expect(DefaultCategories.isSystemCategory(DefaultCategories.correctionInId), isTrue);
      expect(DefaultCategories.isSystemCategory(DefaultCategories.correctionOutId), isTrue);
      expect(DefaultCategories.isSystemCategory(DefaultCategories.transferInId), isTrue);
      expect(
        DefaultCategories.isSystemCategory('00000000-0000-4000-8000-000000000005'),
        isFalse,
      );
    });

    test('the new defaults are seeded for installs that already have the old ones', () {
      final missing = DefaultCategories.missingFrom(
        DefaultCategories.build().map((c) => c.id).where((id) => !DefaultCategories.isCorrectionCategory(id)),
      );
      expect(missing.map((c) => c.id), [
        DefaultCategories.correctionInId,
        DefaultCategories.correctionOutId,
      ]);
    });
  });

  group('gapSize', () {
    test('is match when the balances agree', () {
      expect(gapSize(shown: 900000, real: 900000), GapSize.match);
    });

    test('is small up to a tenth of the balance and large beyond it', () {
      expect(gapSize(shown: 900000, real: 875000), GapSize.small);
      expect(gapSize(shown: 900000, real: 810000), GapSize.small, reason: 'exactly a tenth');
      expect(gapSize(shown: 900000, real: 800000), GapSize.large);
      expect(gapSize(shown: 900000, real: 1000000), GapSize.large);
    });

    test('any gap on an empty balance is large', () {
      expect(gapSize(shown: 0, real: 50000), GapSize.large);
    });
  });

  group('correctionsInMonth', () {
    test('adds corrections of the month, signed, and ignores everything else', () {
      final transactions = [
        _correction(100000, TransactionType.expense, date: DateTime(2026, 10, 2)),
        _correction(30000, TransactionType.income, date: DateTime(2026, 10, 20)),
        _correction(5000, TransactionType.expense, date: DateTime(2026, 9, 30)),
        _tx('lunch', 68000, TransactionType.expense, date: DateTime(2026, 10, 2)),
      ];

      expect(correctionsInMonth(transactions, DateTime(2026, 10)), -70000);
      expect(correctionsInMonth(transactions, DateTime(2026, 9)), -5000);
      expect(correctionsInMonth(transactions, DateTime(2026, 8)), 0);
    });
  });

  group('adjustedCorrection', () {
    test('a remembered expense shrinks an expense correction', () {
      final next = adjustedCorrection(
        correction: _correction(100000, TransactionType.expense),
        addedType: TransactionType.expense,
        addedAmount: 15000,
      );

      expect(next, (type: TransactionType.expense, amount: 85000.0));
    });

    test('a remembered income makes an expense correction bigger', () {
      final next = adjustedCorrection(
        correction: _correction(100000, TransactionType.expense),
        addedType: TransactionType.income,
        addedAmount: 15000,
      );

      expect(next, (type: TransactionType.expense, amount: 115000.0));
    });

    test('explaining all of it leaves nothing to correct', () {
      final next = adjustedCorrection(
        correction: _correction(100000, TransactionType.expense),
        addedType: TransactionType.expense,
        addedAmount: 100000,
      );

      expect(next, isNull);
    });

    test('explaining more than the correction flips it to the other side', () {
      final next = adjustedCorrection(
        correction: _correction(10000, TransactionType.expense),
        addedType: TransactionType.expense,
        addedAmount: 15000,
      );

      expect(next, (type: TransactionType.income, amount: 5000.0));
    });

    test('the balance never moves: correction plus the real transaction is constant', () {
      double signed(TransactionType type, double amount) =>
          type == TransactionType.income ? amount : -amount;

      final correction = _correction(100000, TransactionType.expense);
      final next = adjustedCorrection(
        correction: correction,
        addedType: TransactionType.expense,
        addedAmount: 15000,
      )!;

      expect(
        signed(next.type, next.amount) + signed(TransactionType.expense, 15000),
        signed(correction.type, correction.amount),
      );
    });
  });
}
