import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_text.dart';
import '../../../../core/utils/currency_formatter.dart';
import '../../../../core/utils/date_formatter.dart';
import '../../../../core/utils/icon_mapper.dart';
import '../../../../core/widgets/press_scale.dart';
import '../../../../data/models/category_model.dart';
import '../../../../data/models/transaction_model.dart';
import '../../../../data/models/transaction_type.dart';
import '../../../accounts/utils/corrections.dart';

/// One transaction as a hairline-divided row. The note is the headline when
/// there is one (the category name otherwise); the line beneath combines the
/// date (when [showDate]), the category and, if given, the account.
class TransactionTile extends StatelessWidget {
  const TransactionTile({
    super.key,
    required this.transaction,
    required this.category,
    this.onTap,
    this.showDate = true,
    this.accountLabel,
  });

  final TransactionModel transaction;
  final CategoryModel? category;
  final VoidCallback? onTap;
  final bool showDate;

  /// The account the transaction belongs to (or, for a transfer fee, the
  /// transfer's route), added to the line beneath. Hidden when null.
  final String? accountLabel;

  @override
  Widget build(BuildContext context) {
    final isIncome = transaction.type == TransactionType.income;
    final correction = isCorrection(transaction);
    // A correction only moves the balance, so it is neither green nor red.
    final color = correction
        ? AppColors.textLabel
        : isIncome
        ? AppColors.income
        : AppColors.expense;
    final categoryName = category?.name ?? 'Uncategorized';
    final note = !correction && transaction.note?.isNotEmpty == true ? transaction.note! : null;
    final title = correction ? 'Balance correction' : (note ?? categoryName);
    final subtitle = [
      if (showDate) DateFormatter.relativeDay(transaction.date),
      if (note != null) categoryName,
      ?accountLabel,
      if (correction) 'Check balance',
    ].join(' · ');

    return PressScale(
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 12),
            decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: AppColors.divider)),
            ),
            child: Row(
              children: [
                CustomPaint(
                  foregroundPainter: correction ? const _DashedCirclePainter() : null,
                  child: Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: AppColors.surface,
                      border: correction ? null : Border.all(color: AppColors.hairline),
                    ),
                    child: Icon(
                      correction
                          ? Icons.check_rounded
                          : IconMapper.iconFor(category?.icon ?? 'category'),
                      color: correction ? AppColors.textLabel : AppColors.brass,
                      size: 19,
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context)
                            .textTheme
                            .bodyLarge
                            ?.copyWith(fontWeight: FontWeight.w500),
                      ),
                      if (subtitle.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context)
                              .textTheme
                              .bodySmall
                              ?.copyWith(color: AppColors.textMuted),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  CurrencyFormatter.signed(transaction.amount, income: isIncome),
                  style: AppText.amount(context, color: color),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The dashed outline that marks a correction's icon as "not a real purchase".
class _DashedCirclePainter extends CustomPainter {
  const _DashedCirclePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = AppColors.textFaint
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final path = Path()..addOval(Offset.zero & size);
    for (final metric in path.computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        canvas.drawPath(metric.extractPath(distance, distance + 3), paint);
        distance += 6;
      }
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
