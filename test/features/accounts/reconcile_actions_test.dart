import 'dart:io';

import 'package:crowzy_finance/core/constants/default_categories.dart';
import 'package:crowzy_finance/data/models/account_model.dart';
import 'package:crowzy_finance/data/models/account_type.dart';
import 'package:crowzy_finance/data/models/transaction_model.dart';
import 'package:crowzy_finance/data/models/transaction_type.dart';
import 'package:crowzy_finance/features/accounts/providers/account_provider.dart';
import 'package:crowzy_finance/features/accounts/providers/reconcile_provider.dart';
import 'package:crowzy_finance/features/accounts/utils/corrections.dart';
import 'package:crowzy_finance/features/auth/providers/auth_provider.dart';
import 'package:crowzy_finance/features/transactions/providers/transaction_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

final _bca = AccountModel(
  id: 'bca',
  userId: 'u1',
  name: 'BCA',
  type: AccountType.bank,
  initialBalance: 1000000,
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
);

class _Accounts extends AccountList {
  @override
  Future<List<AccountModel>> build() async => [_bca];
}

void main() {
  late Box<Map> transactionBox;
  late Box metaBox;
  late ProviderContainer container;

  setUp(() async {
    Hive.init(Directory.systemTemp.createTempSync().path);
    transactionBox = await Hive.openBox<Map>('test_reconcile_transactions');
    metaBox = await Hive.openBox('test_reconcile_meta');
    container = ProviderContainer(overrides: [
      transactionBoxProvider.overrideWithValue(transactionBox),
      syncMetaBoxProvider.overrideWithValue(metaBox),
      accountListProvider.overrideWith(_Accounts.new),
      currentUserProvider.overrideWithValue(
        const User(id: 'u1', appMetadata: {}, userMetadata: {}, aud: '', createdAt: ''),
      ),
    ]);
    addTearDown(container.dispose);
    container.listen(transactionListProvider, (_, _) {});
    container.listen(accountListProvider, (_, _) {});
    await container.read(transactionListProvider.future);
    await container.read(accountListProvider.future);

    // 1.000.000 to start, and 100.000 spent: the app says 900.000.
    await transactionBox.put(
      'rent',
      TransactionModel(
        id: 'rent',
        userId: 'u1',
        amount: 100000,
        type: TransactionType.expense,
        categoryId: 'food',
        accountId: 'bca',
        date: DateTime(2026, 10, 1),
        createdAt: DateTime(2026, 10, 1),
        updatedAt: DateTime(2026, 10, 1),
      ).toJson(),
    );
    container.invalidate(transactionListProvider);
    await container.read(transactionListProvider.future);
  });

  tearDown(() async {
    await transactionBox.deleteFromDisk();
    await metaBox.deleteFromDisk();
  });

  /// The list provider is invalidated after a write; wait for it to reload.
  Future<void> reloaded() async {
    await container.read(transactionListProvider.future);
  }

  ReconcileActions actions() => container.read(reconcileActionsProvider);

  List<TransactionModel> allRows() => [
    for (final raw in transactionBox.values)
      TransactionModel.fromJson(Map<String, dynamic>.from(raw)),
  ];

  List<TransactionModel> corrections() =>
      allRows().where((t) => isCorrection(t) && !t.isDeleted).toList();

  test('the app shows what it works out', () {
    expect(actions().shownBalance('bca'), 900000);
    expect(actions().shownBalance('nowhere'), isNull);
  });

  group('correct', () {
    test('a lower real balance writes one expense correction for the gap', () async {
      final gap = await actions().correct(accountId: 'bca', realBalance: 800000);
      await reloaded();

      expect(gap, -100000);
      final written = corrections().single;
      expect(written.type, TransactionType.expense);
      expect(written.amount, 100000);
      expect(written.categoryId, DefaultCategories.correctionOutId);
      expect(written.accountId, 'bca');
      expect(written.transferGroupId, isNull);
      expect(written.isSynced, isFalse, reason: 'it syncs like any transaction');
      expect(actions().shownBalance('bca'), 800000, reason: 'the balance now matches reality');
    });

    test('a higher real balance writes an income correction', () async {
      final gap = await actions().correct(accountId: 'bca', realBalance: 925000);
      await reloaded();

      expect(gap, 25000);
      final written = corrections().single;
      expect(written.type, TransactionType.income);
      expect(written.categoryId, DefaultCategories.correctionInId);
      expect(actions().shownBalance('bca'), 925000);
    });

    test('a matching balance writes nothing', () async {
      final gap = await actions().correct(accountId: 'bca', realBalance: 900000);

      expect(gap, isNull);
      expect(corrections(), isEmpty);
    });

    test('does not remember the correction category as the last one used', () async {
      await actions().correct(accountId: 'bca', realBalance: 800000);

      expect(metaBox.keys, isEmpty);
    });

    test('an unknown account is refused', () async {
      expect(
        () => actions().correct(accountId: 'nowhere', realBalance: 1),
        throwsStateError,
      );
    });
  });

  group('settle', () {
    Future<String> correctBy100k() async {
      await actions().correct(accountId: 'bca', realBalance: 800000);
      return corrections().single.id;
    }

    test('a remembered expense shrinks the correction and the balance stays put', () async {
      final id = await correctBy100k();

      // The 15.000 of food is added for real, then the correction is settled.
      await container
          .read(transactionListProvider.notifier)
          .addTransaction(
            amount: 15000,
            type: TransactionType.expense,
            categoryId: 'food',
            date: DateTime.now(),
            accountId: 'bca',
          );
      await actions().settle(
        correctionId: id,
        addedType: TransactionType.expense,
        addedAmount: 15000,
        addedAccountId: 'bca',
      );
      await reloaded();

      final left = corrections().single;
      expect(left.amount, 85000);
      expect(left.type, TransactionType.expense);
      expect(left.isSynced, isFalse);
      expect(actions().shownBalance('bca'), 800000);
    });

    test('explaining all of it removes the correction', () async {
      final id = await correctBy100k();

      await actions().settle(
        correctionId: id,
        addedType: TransactionType.expense,
        addedAmount: 100000,
        addedAccountId: 'bca',
      );

      expect(corrections(), isEmpty);
      expect(allRows().firstWhere((t) => t.id == id).isDeleted, isTrue);
    });

    test('a transaction on another account leaves the correction alone', () async {
      final id = await correctBy100k();

      await actions().settle(
        correctionId: id,
        addedType: TransactionType.expense,
        addedAmount: 15000,
        addedAccountId: 'dana',
      );

      expect(corrections().single.amount, 100000);
    });

    test('a correction that was deleted meanwhile is left deleted', () async {
      final id = await correctBy100k();
      await container.read(transactionListProvider.notifier).deleteTransaction(id);

      await actions().settle(
        correctionId: id,
        addedType: TransactionType.expense,
        addedAmount: 15000,
        addedAccountId: 'bca',
      );

      expect(corrections(), isEmpty);
    });
  });
}
