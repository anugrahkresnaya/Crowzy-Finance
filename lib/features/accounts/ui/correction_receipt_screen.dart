import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/utils/app_page_route.dart';
import '../../../core/utils/confirm_dialog.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../core/utils/date_formatter.dart';
import '../../../core/widgets/empty_state.dart';
import '../../../core/widgets/receipt_slip.dart';
import '../../../data/models/transaction_model.dart';
import '../../../data/models/transaction_type.dart';
import '../../transactions/providers/transaction_provider.dart';
import '../../transactions/ui/add_edit_transaction_screen.dart';
import '../providers/account_provider.dart';

/// One balance correction shown as a receipt. It cannot be edited: what was
/// remembered afterwards is added as a real transaction (which shrinks the
/// correction by the same amount), and anything else is fixed by deleting the
/// correction and checking the balance again. The amount is in plain ink: it
/// fixes the balance, it was not spent.
class CorrectionReceiptScreen extends ConsumerWidget {
  const CorrectionReceiptScreen({super.key, required this.transactionId});

  final String transactionId;

  Future<void> _delete(BuildContext context, WidgetRef ref) async {
    final confirmed = await confirmDialog(
      context,
      title: 'Delete correction?',
      message: "The account's balance goes back to what it was before this correction.",
    );
    if (!confirmed) return;

    await ref.read(transactionListProvider.notifier).deleteTransaction(transactionId);
    if (context.mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final transactions = ref.watch(transactionListProvider).value ?? const [];
    final accounts = ref.watch(accountListProvider).value ?? const [];
    final correction = transactions.firstWhereOrNull((t) => t.id == transactionId);
    final accountName = accounts.firstWhereOrNull((a) => a.id == correction?.accountId)?.name;

    return Scaffold(
      appBar: AppBar(title: const Text('Balance correction')),
      body: correction == null
          ? const EmptyState(
              icon: Icons.receipt_long_outlined,
              message: 'This correction no longer exists',
            )
          : SafeArea(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(27, 8, 27, 24),
                children: [
                  _Receipt(correction: correction, accountName: accountName),
                  const SizedBox(height: 14),
                  Text(
                    'Remember what it was? Add it and this correction shrinks by the same '
                    'amount, so your balance stays right. Or delete it and check the balance '
                    'again.',
                    textAlign: TextAlign.center,
                    style: Theme.of(context)
                        .textTheme
                        .bodySmall
                        ?.copyWith(color: AppColors.textFaint, height: 1.5),
                  ),
                  const SizedBox(height: 16),
                  OutlinedButton(
                    onPressed: () => pushSlide(
                      context,
                      AddEditTransactionScreen(
                        initialAccountId: correction.accountId,
                        settleCorrectionId: correction.id,
                      ),
                    ),
                    child: const Text('Add the missing transaction'),
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.expense,
                      backgroundColor: AppColors.noticeBackground,
                      side: const BorderSide(color: AppColors.noticeBorder),
                    ),
                    onPressed: () => _delete(context, ref),
                    child: const Text('Delete'),
                  ),
                ],
              ),
            ),
    );
  }
}

class _Receipt extends StatelessWidget {
  const _Receipt({required this.correction, required this.accountName});

  final TransactionModel correction;
  final String? accountName;

  @override
  Widget build(BuildContext context) {
    final isIncome = correction.type == TransactionType.income;
    final signed = CurrencyFormatter.signed(correction.amount, income: isIncome);
    final note = correction.note?.isNotEmpty == true ? correction.note! : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const ReceiptPrinterSlot(),
        ReceiptPrint(
          child: ReceiptSlip(
            tornTop: true,
            animateLines: true,
            linesDelay: const Duration(milliseconds: 650),
            children: [
              const ReceiptHeading(title: 'CROWZY FINANCE', subtitle: 'CORRECTION RECEIPT'),
              const ReceiptDivider(),
              Center(
                child: Text(
                  'CHECK BALANCE${accountName == null ? '' : ' · ${accountName!.toUpperCase()}'}',
                  textAlign: TextAlign.center,
                  style: ReceiptText.muted(context).copyWith(letterSpacing: 12 * 0.12),
                ),
              ),
              const SizedBox(height: 8),
              Center(
                child: Text(
                  signed,
                  style: ReceiptText.amount(context, size: 48, color: AppColors.ink),
                ),
              ),
              Center(
                child: Text(
                  'IDR · FIXES THE BALANCE, NOT SPENT',
                  style: ReceiptText.muted(context),
                ),
              ),
              const ReceiptDivider(),
              if (accountName != null) ReceiptRow(label: 'Account', value: accountName!),
              ReceiptRow(label: 'Date', value: DateFormatter.receiptDate(correction.date)),
              if (note != null) ReceiptRow(label: 'Note', value: note),
              ReceiptRow(
                label: 'Status',
                value: correction.isSynced ? 'Synced' : 'Waiting to sync',
              ),
              const ReceiptDivider(margin: EdgeInsets.only(top: 14, bottom: 12)),
              ReceiptTotal(label: 'BALANCE CHANGED', amount: signed, color: AppColors.ink),
              const SizedBox(height: 16),
              const ReceiptBarcode(),
              const SizedBox(height: 8),
              const ReceiptFooter('THANK YOU FOR TRACKING'),
            ],
          ),
        ),
      ],
    );
  }
}
