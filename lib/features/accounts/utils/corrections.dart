import '../../../core/constants/default_categories.dart';
import '../../../core/utils/date_formatter.dart';
import '../../../data/models/transaction_model.dart';
import '../../../data/models/transaction_type.dart';

/// Whether [transaction] is a balance correction: the entry that closes the gap
/// when an account's real balance differs from what the app worked out. It
/// moves the balance but is neither spending nor earning.
bool isCorrection(TransactionModel transaction) =>
    DefaultCategories.isCorrectionCategory(transaction.categoryId);

/// The category a correction of [type] is filed under.
String correctionCategoryFor(TransactionType type) => type == TransactionType.income
    ? DefaultCategories.correctionInId
    : DefaultCategories.correctionOutId;

double _signed(TransactionType type, double amount) =>
    type == TransactionType.income ? amount : -amount;

/// What the corrections dated in [month] add up to: negative when the app had
/// recorded more money than there really was. Reports show it as "Unexplained".
double correctionsInMonth(Iterable<TransactionModel> transactions, DateTime month) {
  var total = 0.0;
  for (final t in transactions) {
    if (isCorrection(t) && DateFormatter.isSameMonth(t.date, month)) {
      total += _signed(t.type, t.amount);
    }
  }
  return total;
}

/// What a correction becomes once a real transaction that explains part of it
/// is added to the same account. The correction already stood in for the
/// missing money, so it moves the other way by the same amount: an expense that
/// was missing makes the correction smaller, a missing income makes it bigger,
/// and it can even flip sides. Null means nothing is left to correct.
({TransactionType type, double amount})? adjustedCorrection({
  required TransactionModel correction,
  required TransactionType addedType,
  required double addedAmount,
}) {
  final remaining = _signed(correction.type, correction.amount) - _signed(addedType, addedAmount);
  if (remaining.abs() < 0.005) return null;
  return (
    type: remaining > 0 ? TransactionType.income : TransactionType.expense,
    amount: remaining.abs(),
  );
}

/// How far the real balance is from the one the app works out.
enum GapSize {
  /// The two agree.
  match,

  /// A gap worth one correction.
  small,

  /// More than a tenth of the balance: usually a few transactions that were
  /// never logged, so adding them is better than correcting the lot.
  large,
}

GapSize gapSize({required double shown, required double real}) {
  final gap = (real - shown).abs();
  if (gap < 0.005) return GapSize.match;
  return gap > shown.abs() * 0.1 ? GapSize.large : GapSize.small;
}
