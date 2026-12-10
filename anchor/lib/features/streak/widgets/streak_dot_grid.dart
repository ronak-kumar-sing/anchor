import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import '../../../core/design/anchor_theme.dart';
import '../../../core/theme/slice_spacing.dart';
import '../models/streak_day.dart';

class StreakDotGrid extends StatelessWidget {
  final List<StreakDay> streakData;
  final int targetDays;
  final Color? accentColor;
  final double? glowIntensity;
  final String? semanticLabel;

  const StreakDotGrid({
    super.key,
    required this.streakData,
    required this.targetDays,
    this.accentColor,
    this.glowIntensity,
    this.semanticLabel,
  });

  @override
  Widget build(BuildContext context) {
    final activeAccent = accentColor ?? AnchorTheme.accent;
    final double intensity = glowIntensity ?? 1.0;

    if (streakData.isEmpty) {
      return const SizedBox.shrink();
    }

    final sortedData = List<StreakDay>.from(streakData)
      ..sort((a, b) => a.date.compareTo(b.date));

    final firstDay = sortedData.first.date;
    final firstMonday = firstDay.subtract(Duration(days: firstDay.weekday - 1));

    final lastDay = sortedData.last.date;
    final lastSunday = lastDay.add(Duration(days: 7 - lastDay.weekday));

    final totalDays = lastSunday.difference(firstMonday).inDays + 1;
    final List<StreakDay?> gridDays = List.filled(totalDays, null);

    final dataMap = {
      for (var day in sortedData)
        DateTime(day.date.year, day.date.month, day.date.day): day
    };

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);

    for (int i = 0; i < totalDays; i++) {
      final currentQueryDate = firstMonday.add(Duration(days: i));
      final queryDateKey = DateTime(
          currentQueryDate.year, currentQueryDate.month, currentQueryDate.day);
      gridDays[i] = dataMap[queryDateKey] ??
          StreakDay(date: currentQueryDate, isCompleted: false);
    }

    final int rows = (totalDays / 7).ceil();

    return RepaintBoundary(
      child: LayoutBuilder(
        builder: (context, constraints) {
          const double spacing = SliceSpacing.xs;
          final double maxWidth = constraints.maxWidth;
          final double dotSize =
              ((maxWidth - (spacing * 6)) / 7).clamp(8.0, 28.0);

          return Semantics(
            label: semanticLabel ?? 'Streak Progress Grid',
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.only(bottom: 8.0),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: ['M', 'T', 'W', 'T', 'F', 'S', 'S'].map((day) {
                      return SizedBox(
                        width: dotSize,
                        child: Text(
                          day,
                          textAlign: TextAlign.center,
                          style:
                              Theme.of(context).textTheme.labelSmall?.copyWith(
                                    color: AnchorTheme.textMuted,
                                    fontWeight: FontWeight.w700,
                                  ),
                        ),
                      );
                    }).toList(),
                  ),
                ),
                GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 7,
                    crossAxisSpacing: spacing,
                    mainAxisSpacing: spacing,
                  ),
                  itemCount: totalDays,
                  itemBuilder: (context, index) {
                    final day = gridDays[index]!;
                    final isToday = DateTime(
                            day.date.year, day.date.month, day.date.day) ==
                        today;

                    final col = index % 7;
                    final row = index ~/ 7;
                    const centerCol = 3;
                    final centerRow = rows / 2;
                    final distance = math.sqrt(math.pow(col - centerCol, 2) +
                        math.pow(row - centerRow, 2));
                    final delay = Duration(
                        milliseconds: math.min(500, (distance * 25).toInt()));

                    Widget dot = _buildDot(
                        context, day, isToday, activeAccent, intensity, dotSize);

                    dot = dot
                        .animate(delay: delay)
                        .fadeIn(duration: 280.ms, curve: Curves.easeOut)
                        .scale(
                          begin: const Offset(0.4, 0.4),
                          end: const Offset(1.0, 1.0),
                          duration: 280.ms,
                          curve: Curves.easeOutBack,
                        );

                    if (isToday) {
                      dot = dot
                          .animate(
                            onPlay: (controller) =>
                                controller.repeat(reverse: true),
                          )
                          .scale(
                            begin: const Offset(0.95, 0.95),
                            end: const Offset(1.08, 1.08),
                            duration: 1100.ms,
                            curve: Curves.easeInOut,
                          );
                    }

                    final formattedDate =
                        '${day.date.year}-${day.date.month}-${day.date.day}';
                    final statusText =
                        day.isCompleted ? 'completed' : 'incomplete';
                    return Semantics(
                      label: '$formattedDate: $statusText',
                      focused: isToday,
                      child: Center(child: dot),
                    );
                  },
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildDot(BuildContext context, StreakDay day, bool isToday,
      Color activeAccent, double intensity, double dotSize) {
    if (day.isCompleted) {
      final double fillOpacity = (day.intensity ?? 1.0).clamp(0.25, 1.0);
      return Container(
        width: dotSize,
        height: dotSize,
        decoration: BoxDecoration(
          color: activeAccent.withValues(alpha: fillOpacity),
          borderRadius: BorderRadius.circular(4.0),
          boxShadow: [
            BoxShadow(
              color: activeAccent.withValues(alpha: 0.3 * intensity),
              blurRadius: 6.0 * intensity,
              spreadRadius: 0.5 * intensity,
            ),
          ],
        ),
      );
    } else {
      return Container(
        width: dotSize,
        height: dotSize,
        decoration: BoxDecoration(
          color: AnchorTheme.cardInset,
          borderRadius: BorderRadius.circular(4.0),
          border: Border.all(
            color: isToday
                ? activeAccent.withValues(alpha: 0.7)
                : AnchorTheme.cardBorder,
            width: isToday ? 1.5 : 1.0,
          ),
        ),
      );
    }
  }
}
