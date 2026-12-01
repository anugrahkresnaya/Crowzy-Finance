import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:uuid/uuid.dart';

import '../../../data/models/transaction_model.dart';
import '../../../data/models/transaction_type.dart';
import '../../auth/providers/auth_provider.dart';
import '../../transactions/providers/transaction_provider.dart';
import '../utils/account_balance.dart';
import '../utils/corrections.dart';
import 'account_provider.dart';

part 'reconcile_provider.g.dart';

// Kept alive for the same reason as the transfer actions: its methods await
// storage, and a provider read once and not listened to would be disposed
// part-way through.
@Riverpod(keepAlive: true)
ReconcileActions reconcileActions(Ref ref) => ReconcileActions(ref);

/// Writes and adjusts balance corrections. A correction is an ordinary
/// transaction (marked unsynced, so it syncs like any other) in one of the two
/// Balance correction categories.
class ReconcileActions {
  ReconcileActions(this._ref);

  final Ref _ref;

  /// What the app currently works out for [accountId], or null if the account
  /// is not known.
  double? shownBalance(String accountId) {
    final accounts = _ref.read(accountListProvider).value ?? const [];
    final transactions = _ref.read(transactionListProvider).value ?? const [];
    return accountBalances(accounts: accounts, transactions: transactions)[accountId];
  }

  /// Adds one correction to [accountId] so its balance becomes [realBalance].
  /// Returns the signed amount it moved the balance by, or null when the balance
  /// already matched and nothing was written.
  Future<double?> correct({
    required String accountId,
    required double realBalance,
    String? note,
  }) async {
    final shown = shownBalance(accountId);
    if (shown == null) throw StateError('Unknown account');
    final gap = realBalance - shown;
    if (gap.abs() < 0.005) return null;

    final userId = _ref.read(currentUserProvider)?.id;
    if (userId == null) throw StateError('No authenticated user');

    final type = gap > 0 ? TransactionType.income : TransactionType.expense;
    final now = DateTime.now();
    final trimmed = note?.trim();
    await _ref.read(transactionRepositoryProvider).save(
      TransactionModel(
        id: const Uuid().v4(),
        userId: userId,
        amount: gap.abs(),
        type: type,
        categoryId: correctionCategoryFor(type),
        note: trimmed == null || trimmed.isEmpty ? null : trimmed,
        accountId: accountId,
        date: now,
        createdAt: now,
        updatedAt: now,
        isSynced: false,
      ),
    );
    _ref.invalidate(transactionListProvider);
    return gap;
  }

  /// Settles a correction against a real transaction that was added to explain
  /// part of it, so the balance stays where the correction put it. Does nothing
  /// when the transaction is on another account or the correction is gone.
  Future<void> settle({
    required String correctionId,
    required TransactionType addedType,
    required double addedAmount,
    required String? addedAccountId,
  }) async {
    final repository = _ref.read(transactionRepositoryProvider);
    final correction = repository.findIncludingDeleted(correctionId);
    if (correction == null ||
        correction.isDeleted ||
        !isCorrection(correction) ||
        correction.accountId != addedAccountId) {
      return;
    }

    final next = adjustedCorrection(
      correction: correction,
      addedType: addedType,
      addedAmount: addedAmount,
    );
    final now = DateTime.now();
    await repository.save(
      next == null
          ? correction.copyWith(isDeleted: true, updatedAt: now, isSynced: false)
          : correction.copyWith(
              type: next.type,
              amount: next.amount,
              categoryId: correctionCategoryFor(next.type),
              updatedAt: now,
              isSynced: false,
            ),
    );
    _ref.invalidate(transactionListProvider);
  }
}
