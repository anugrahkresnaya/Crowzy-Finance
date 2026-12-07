import 'package:crowzy_finance/data/models/account_model.dart';
import 'package:crowzy_finance/data/models/account_type.dart';
import 'package:crowzy_finance/features/accounts/ui/widgets/reconcile_sheet.dart';
import 'package:crowzy_finance/features/ai_analyzer/ui/widgets/chat_qa_tab.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final bca = AccountModel(
    id: 'bca',
    userId: 'u1',
    name: 'BCA',
    type: AccountType.bank,
    createdAt: DateTime(2026),
    updatedAt: DateTime(2026),
  );

  test('a correction says the new balance and that it is not spending', () {
    expect(
      balanceFixReply(
        bca,
        const ReconcileResult(ReconcileAction.corrected, gap: 50000, realBalance: 1400000),
      ),
      'Done: BCA now shows Rp 1.400.000. I added a balance correction of +50.000, '
      'which is not counted as spending or income.',
    );
  });

  test('a balance that already matched says so', () {
    expect(
      balanceFixReply(bca, const ReconcileResult(ReconcileAction.matched, realBalance: 1350000)),
      'BCA already shows Rp 1.350.000, so there was nothing to correct.',
    );
  });

  test('choosing to add the missing transaction says what comes next', () {
    expect(
      balanceFixReply(bca, const ReconcileResult(ReconcileAction.addMissing)),
      "Add the transaction you missed. If BCA still doesn't match after that, "
      'tell me its real balance again.',
    );
  });

  test('closing the sheet changes nothing', () {
    expect(balanceFixReply(bca, null), 'Okay, I left BCA as it is.');
  });
}
