import 'package:crowzy_finance/core/theme/app_theme.dart';
import 'package:crowzy_finance/data/models/account_model.dart';
import 'package:crowzy_finance/data/models/account_type.dart';
import 'package:crowzy_finance/data/models/category_model.dart';
import 'package:crowzy_finance/data/models/transaction_model.dart';
import 'package:crowzy_finance/data/models/transaction_type.dart';
import 'package:crowzy_finance/features/accounts/providers/account_provider.dart';
import 'package:crowzy_finance/features/accounts/providers/reconcile_provider.dart';
import 'package:crowzy_finance/features/accounts/ui/account_detail_screen.dart';
import 'package:crowzy_finance/features/accounts/ui/correction_receipt_screen.dart';
import 'package:crowzy_finance/features/accounts/utils/corrections.dart';
import 'package:crowzy_finance/features/categories/providers/category_provider.dart';
import 'package:crowzy_finance/features/transactions/providers/transaction_provider.dart';
import 'package:crowzy_finance/features/transactions/ui/transaction_detail_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

final _now = DateTime.now();
final _today = DateTime(_now.year, _now.month, _now.day, 12);

late List<TransactionModel> _transactions;
final _corrected = <double>[];

class _Accounts extends AccountList {
  @override
  Future<List<AccountModel>> build() async => [
    AccountModel(
      id: 'bca',
      userId: 'u1',
      name: 'BCA',
      type: AccountType.bank,
      initialBalance: 1000000,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    ),
  ];
}

class _Transactions extends TransactionList {
  @override
  Future<List<TransactionModel>> build() async => _transactions;
}

class _Categories extends CategoryList {
  @override
  Future<List<CategoryModel>> build() async => const [];
}

class _FakeActions implements ReconcileActions {
  @override
  double? shownBalance(String accountId) => 900000;

  @override
  Future<double?> correct({
    required String accountId,
    required double realBalance,
    String? note,
  }) async {
    _corrected.add(realBalance);
    return realBalance - 900000;
  }

  @override
  Future<void> settle({
    required String correctionId,
    required TransactionType addedType,
    required double addedAmount,
    required String? addedAccountId,
  }) async {}
}

TransactionModel _tx(String id, double amount, TransactionType type, {String category = 'food'}) =>
    TransactionModel(
      id: id,
      userId: 'u1',
      amount: amount,
      type: type,
      categoryId: category,
      accountId: 'bca',
      date: _today,
      createdAt: _today,
      updatedAt: _today,
    );

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  setUp(() {
    _corrected.clear();
    // 1.000.000 to start with, 100.000 spent: the app says 900.000.
    _transactions = [_tx('lunch', 100000, TransactionType.expense)];
  });

  Future<void> pumpApp(WidgetTester tester, Widget screen) async {
    await tester.binding.setSurfaceSize(const Size(390, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          accountListProvider.overrideWith(_Accounts.new),
          transactionListProvider.overrideWith(_Transactions.new),
          categoryListProvider.overrideWith(_Categories.new),
          reconcileActionsProvider.overrideWithValue(_FakeActions()),
          lastUsedAccountIdProvider.overrideWithValue(null),
          lastUsedCategoryIdProvider.overrideWith((ref, type) => null),
        ],
        child: MaterialApp(
          theme: AppTheme.dark,
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => screen),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
  }

  Future<void> openSheet(WidgetTester tester) async {
    await pumpApp(tester, const AccountDetailScreen(accountId: 'bca'));
    await tester.tap(find.text('Check balance'));
    await tester.pumpAndSettle();
  }

  Future<void> enterReal(WidgetTester tester, String digits) async {
    await tester.enterText(find.byType(TextFormField), digits);
    await tester.pumpAndSettle();
  }

  group('the sheet', () {
    testWidgets('opens from the account page and shows what the app says', (tester) async {
      await openSheet(tester);

      expect(find.text('BCA · CHECK BALANCE'), findsOneWidget);
      expect(find.text("What's really in it?"), findsOneWidget);
      expect(find.text('Crowzy says'), findsOneWidget);
      expect(find.text('900.000'), findsWidgets);
      expect(find.text('—'), findsOneWidget, reason: 'no difference until a figure is typed');
      expect(find.text('Correct balance'), findsNothing);
    });

    testWidgets('a lower real balance reads as a small gap', (tester) async {
      await openSheet(tester);
      await enterReal(tester, '875000');

      expect(find.text('−25.000'), findsOneWidget);
      expect(find.textContaining('adds one balance correction to BCA'), findsOneWidget);
      expect(find.textContaining('not counted as spending or income'), findsOneWidget);
      expect(find.text('Correct balance'), findsOneWidget);
      expect(find.text('Add a missing transaction'), findsOneWidget);
    });

    testWidgets('a higher real balance shows a plus', (tester) async {
      await openSheet(tester);
      await enterReal(tester, '910000');

      expect(find.text('+10.000'), findsOneWidget);
    });

    testWidgets('a gap over a tenth warns to add what is remembered first', (tester) async {
      await openSheet(tester);
      await enterReal(tester, '500000');

      expect(find.textContaining("That's a big gap"), findsOneWidget);
      expect(find.text('Correct balance'), findsOneWidget);
    });

    testWidgets('a matching balance has nothing to correct, only Done', (tester) async {
      await openSheet(tester);
      await enterReal(tester, '900000');

      expect(find.text('Balances match. Nothing to correct.'), findsOneWidget);
      expect(find.text('Done'), findsOneWidget);
      expect(find.text('Correct balance'), findsNothing);
      expect(find.text('Add a missing transaction'), findsNothing);
    });

    testWidgets('Correct balance writes the real balance and closes the sheet', (tester) async {
      await openSheet(tester);
      await enterReal(tester, '875000');

      await tester.tap(find.text('Correct balance'));
      await tester.pumpAndSettle();

      expect(_corrected, [875000]);
      expect(find.text("What's really in it?"), findsNothing);
    });
  });

  group('the receipt of a correction', () {
    final correction = _tx(
      'fix',
      25000,
      TransactionType.expense,
      category: correctionCategoryFor(TransactionType.expense),
    );

    testWidgets('shows the amount in ink, says it was not spent, and has no Edit', (tester) async {
      _transactions = [_tx('lunch', 100000, TransactionType.expense), correction];
      await pumpApp(tester, const CorrectionReceiptScreen(transactionId: 'fix'));

      expect(find.text('CORRECTION RECEIPT'), findsOneWidget);
      expect(find.text('IDR · FIXES THE BALANCE, NOT SPENT'), findsOneWidget);
      expect(find.text('−25.000'), findsWidgets);
      expect(find.text('BALANCE CHANGED'), findsOneWidget);
      expect(find.text('Add the missing transaction'), findsOneWidget);
      expect(find.text('Delete'), findsOneWidget);
      expect(find.text('Edit'), findsNothing);
    });

    testWidgets('is what a transaction page opens for a correction', (tester) async {
      _transactions = [correction];
      await pumpApp(tester, const TransactionDetailScreen(transactionId: 'fix'));

      expect(find.text('CORRECTION RECEIPT'), findsOneWidget);
      expect(find.text('Edit'), findsNothing);
    });

    testWidgets('says so when the correction is gone', (tester) async {
      _transactions = [];
      await pumpApp(tester, const CorrectionReceiptScreen(transactionId: 'fix'));

      expect(find.text('This correction no longer exists'), findsOneWidget);
    });
  });
}
