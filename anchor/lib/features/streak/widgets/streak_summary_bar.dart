import 'package:flutter/material.dart';
import '../../../core/design/anchor_theme.dart';

class StreakSummaryBar extends StatelessWidget {
  final String habitName;
  final int daysLeft;
  final double percentage;

  const StreakSummaryBar({
    super.key,
    required this.habitName,
    required this.daysLeft,
    required this.percentage,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8.0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Text(
              habitName,
              style: AnchorTheme.display(17),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 12),
          Row(
            children: [
              Text(
                '${daysLeft}d left',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: AnchorTheme.accent,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                ' · ',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: AnchorTheme.textMuted,
                ),
              ),
              Text(
                '${percentage.toInt()}%',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: AnchorTheme.textSecondary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
