import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_motion.dart';
import '../../../../core/theme/app_text.dart';
import '../../../../core/utils/amount_input.dart';
import '../../../../core/utils/app_page_route.dart';
import '../../../../core/utils/currency_formatter.dart';
import '../../../../core/widgets/amount_field.dart';
import '../../../../data/models/account_model.dart';
import '../../../transactions/ui/add_edit_transaction_screen.dart';
import '../../providers/reconcile_provider.dart';
import '../../utils/corrections.dart';

/// What the user did in the sheet.
enum ReconcileAction {
  /// A correction was written for [ReconcileResult.gap].
  corrected,

  /// The balances already matched; nothing was written.
  matched,

  /// They chose to add the transaction they forgot instead.
  addMissing,
}

class ReconcileResult {
  const ReconcileResult(this.action, {this.gap = 0, this.realBalance});

  final ReconcileAction action;

  /// How far the balance moved: negative when the real balance was lower.
  final double gap;

  /// The balance the user typed.
  final double? realBalance;
}

/// "What's really in it?": the user types what the account really holds and the
/// app closes the gap with one correction, or sends them to add the
/// transactions they forgot. [initialRealBalance] fills the field in, for when
/// the amount is already known (from the chat); nothing is written until the
/// user confirms. Returns what they did, or null if they closed the sheet.
Future<ReconcileResult?> showReconcileSheet(
  BuildContext context, {
  required AccountModel account,
  required double shownBalance,
  double? initialRealBalance,
}) {
  return showModalBottomSheet<ReconcileResult>(
    context: context,
    sheetAnimationStyle: AppMotion.sheetAnimation(context),
    isScrollControlled: true,
    builder: (sheetContext) => _ReconcileSheet(
      account: account,
      shownBalance: shownBalance,
      initialRealBalance: initialRealBalance,
      pageContext: context,
    ),
  );
}

class _ReconcileSheet extends ConsumerStatefulWidget {
  const _ReconcileSheet({
    required this.account,
    required this.shownBalance,
    required this.initialRealBalance,
    required this.pageContext,
  });

  final AccountModel account;
  final double shownBalance;
  final double? initialRealBalance;

  /// The screen the sheet was opened from, used to open the transaction form
  /// once the sheet has closed.
  final BuildContext pageContext;

  @override
  ConsumerState<_ReconcileSheet> createState() => _ReconcileSheetState();
}

class _ReconcileSheetState extends ConsumerState<_ReconcileSheet> {
  late final _controller = TextEditingController(text: _prefill(widget.initialRealBalance));
  bool _saving = false;

  /// The field only takes whole, positive amounts.
  static String _prefill(double? amount) => amount == null || amount < 0
      ? ''
      : ThousandsInputFormatter.group(amount.round().toString());

  @override
  void initState() {
    super.initState();
    _controller.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  double? get _real => _controller.text.trim().isEmpty
      ? null
      : ThousandsInputFormatter.parse(_controller.text);

  Future<void> _correct(double real) async {
    setState(() => _saving = true);
    try {
      final gap = await ref
          .read(reconcileActionsProvider)
          .correct(accountId: widget.account.id, realBalance: real);
      if (!mounted) return;
      Navigator.of(context).pop(
        gap == null
            ? ReconcileResult(ReconcileAction.matched, realBalance: real)
            : ReconcileResult(ReconcileAction.corrected, gap: gap, realBalance: real),
      );
    } catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not correct the balance: $error')),
      );
    }
  }

  void _addMissing() {
    final pageContext = widget.pageContext;
    Navigator.of(context).pop(ReconcileResult(ReconcileAction.addMissing, realBalance: _real));
    if (!pageContext.mounted) return;
    pushSlide(pageContext, AddEditTransactionScreen(initialAccountId: widget.account.id));
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final shown = widget.shownBalance;
    final real = _real;
    final gap = real == null ? 0.0 : real - shown;
    final size = real == null ? null : gapSize(shown: shown, real: real);
    final name = widget.account.name;

    final differenceColor = gap < 0
        ? AppColors.expense
        : gap > 0
        ? AppColors.income
        : AppColors.ivory;

    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          22,
          6,
          22,
          12 + MediaQuery.of(context).viewInsets.bottom,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('${name.toUpperCase()} · CHECK BALANCE', style: AppText.eyebrow(context)),
            const SizedBox(height: 2),
            Text("What's really in it?", style: AppText.amount(context, size: 28)),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
              decoration: BoxDecoration(
                color: AppColors.background,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: AppColors.hairlineSoft),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Crowzy says',
                          style: textTheme.bodyMedium?.copyWith(color: AppColors.textMuted),
                        ),
                      ),
                      Text(
                        CurrencyFormatter.number(shown),
                        style: AppText.amount(context, size: 20),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Text('REAL BALANCE', style: AppText.eyebrow(context)),
                  const SizedBox(height: 6),
                  AmountField(
                    controller: _controller,
                    size: 40,
                    centered: false,
                    allowZero: true,
                    underlineInset: 0,
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Difference',
                          style: textTheme.bodyMedium?.copyWith(color: AppColors.textMuted),
                        ),
                      ),
                      Text(
                        real == null
                            ? '—'
                            : gap == 0
                            ? '0'
                            : '${gap < 0 ? '−' : '+'}${CurrencyFormatter.number(gap.abs())}',
                        style: AppText.amount(context, size: 22, color: differenceColor),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (size == GapSize.match)
              _Note(
                text: 'Balances match. Nothing to correct.',
                color: AppColors.income,
              ),
            if (size == GapSize.small)
              _Note(
                text:
                    'Crowzy adds one balance correction to $name, dated today. It fixes the '
                    'balance but is not counted as spending or income.',
                color: AppColors.textMuted,
              ),
            if (size == GapSize.large) const _LargeGapNotice(),
            const SizedBox(height: 18),
            if (size == GapSize.match)
              FilledButton(
                onPressed: () => Navigator.of(context).pop(
                  ReconcileResult(ReconcileAction.matched, realBalance: real),
                ),
                child: const Text('Done'),
              ),
            if (size == GapSize.small || size == GapSize.large) ...[
              FilledButton(
                onPressed: _saving ? null : () => _correct(real!),
                child: _saving
                    ? const SizedBox(
                        height: 20,
                        width: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Correct balance'),
              ),
              const SizedBox(height: 10),
              OutlinedButton(
                onPressed: _saving ? null : _addMissing,
                child: const Text('Add a missing transaction'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note({required this.text, required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Text(
        text,
        style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: color, height: 1.5),
      ),
    );
  }
}

class _LargeGapNotice extends StatelessWidget {
  const _LargeGapNotice();

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: AppColors.noticeBackground,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.noticeBorder),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 1),
            child: Icon(Icons.warning_amber_rounded, size: 18, color: AppColors.expense),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              "That's a big gap, usually a few transactions that were never logged. Add the "
              'ones you remember first, or correct it and start fresh from today. The '
              'correction is not counted as spending.',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(height: 1.5),
            ),
          ),
        ],
      ),
    );
  }
}
