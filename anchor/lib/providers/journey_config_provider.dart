import 'dart:math' as math;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../features/streak/models/streak_day.dart';
import '../features/streak/services/streak_calculator.dart';
import 'database_provider.dart';
import 'settings_provider.dart';
import 'task_provider.dart';

/// Central configuration for the independence journey.
class JourneyConfig {
  final DateTime? goalDate;
  final DateTime? startDate;
  final int totalDays;
  final int daysRemaining;
  final double progress;
  final String label;
  final bool isGoalReached;

  const JourneyConfig({
    this.goalDate,
    this.startDate,
    this.totalDays = 365,
    this.daysRemaining = 365,
    this.progress = 0.0,
    this.label = 'INDEPENDENCE CLOCK',
    this.isGoalReached = false,
  });

  /// Whether the user has set a custom start date.
  bool get hasStartDate => startDate != null;

  /// Number of days elapsed inside the configured window.
  int get elapsedDays => (totalDays - daysRemaining).clamp(0, totalDays);
}

/// Computes the journey configuration from settings.
final journeyConfigProvider = FutureProvider<JourneyConfig>((ref) async {
  final settings = await ref.watch(settingsProvider.future);
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);

  final goalDate = settings.independenceDate;
  final startDate = settings.independenceStartDate;
  final rawLabel = settings.independenceLabel?.trim();
  final label = (rawLabel != null && rawLabel.isNotEmpty)
      ? rawLabel
      : 'INDEPENDENCE CLOCK';

  final int totalDays;
  if (goalDate != null && startDate != null) {
    final goalDay = DateTime(goalDate.year, goalDate.month, goalDate.day);
    final startDay = DateTime(startDate.year, startDate.month, startDate.day);
    totalDays = math.max(1, goalDay.difference(startDay).inDays);
  } else {
    totalDays = 365;
  }

  final int rawRemaining;
  if (goalDate != null) {
    final goalDay = DateTime(goalDate.year, goalDate.month, goalDate.day);
    rawRemaining = goalDay.difference(today).inDays;
  } else {
    rawRemaining = 365;
  }

  final bool isGoalReached = goalDate != null && rawRemaining <= 0;
  final int daysRemaining = math.max(0, rawRemaining);

  final double progress = totalDays > 0
      ? (1.0 - (daysRemaining / totalDays)).clamp(0.0, 1.0)
      : 0.0;

  return JourneyConfig(
    goalDate: goalDate,
    startDate: startDate,
    totalDays: totalDays,
    daysRemaining: daysRemaining,
    progress: progress,
    label: label,
    isGoalReached: isGoalReached,
  );
});

/// Automatically highlights daily streak progress across the journey window
/// from journal check-ins, progress metrics, and completed Anchor tasks.
final streakDaysProvider = FutureProvider<List<StreakDay>>((ref) async {
  final journalDao = ref.watch(journalDaoProvider);
  final progressDao = ref.watch(progressDaoProvider);
  final journey = await ref.watch(journeyConfigProvider.future);
  final completedTasks =
      ref.watch(completedTasksProvider).valueOrNull ?? const [];

  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final totalDays = math.max(1, journey.totalDays);

  final completedTasksByDay = <DateTime, int>{};
  DateTime? earliestTaskDay;
  for (final t in completedTasks) {
    final dt = t.completedAt ?? t.createdAt;
    final key = DateTime(dt.year, dt.month, dt.day);
    completedTasksByDay[key] = (completedTasksByDay[key] ?? 0) + 1;
    if (earliestTaskDay == null || key.isBefore(earliestTaskDay)) {
      earliestTaskDay = key;
    }
  }

  final DateTime effectiveStart;
  if (journey.startDate != null) {
    effectiveStart = DateTime(
      journey.startDate!.year,
      journey.startDate!.month,
      journey.startDate!.day,
    );
  } else if (journey.goalDate != null) {
    final goalDay = DateTime(
      journey.goalDate!.year,
      journey.goalDate!.month,
      journey.goalDate!.day,
    );
    effectiveStart = goalDay.subtract(Duration(days: totalDays));
  } else if (earliestTaskDay != null) {
    effectiveStart = earliestTaskDay;
  } else {
    effectiveStart = today;
  }

  final entries = await journalDao.getEntriesForRange(effectiveStart, today);
  final entryMap = {
    for (final e in entries) DateTime(e.date.year, e.date.month, e.date.day): e,
  };

  final progressValues =
      await progressDao.getAllValuesForRange(effectiveStart, today);
  final progressByDay = <DateTime, double>{};
  for (final v in progressValues) {
    final key = DateTime(v.date.year, v.date.month, v.date.day);
    progressByDay[key] = (progressByDay[key] ?? 0.0) + v.value;
  }
  final maxDayTotal = progressByDay.values.fold<double>(
    0.0,
    (max, value) => value > max ? value : max,
  );

  return List<StreakDay>.generate(totalDays, (i) {
    final date = effectiveStart.add(Duration(days: i));
    final dateKey = DateTime(date.year, date.month, date.day);
    final entry = entryMap[dateKey];
    final dayTotal = progressByDay[dateKey] ?? 0.0;
    final tasksDone = completedTasksByDay[dateKey] ?? 0;

    final hasJournal = entry != null &&
        ((entry.focusRating != null && entry.focusRating! >= 1) ||
            (entry.moodRating != null && entry.moodRating! >= 1) ||
            (entry.energyRating != null && entry.energyRating! >= 1) ||
            (entry.sleepRating != null && entry.sleepRating! >= 1) ||
            (entry.moodNote != null && entry.moodNote!.trim().isNotEmpty) ||
            (entry.reflection != null &&
                entry.reflection!.trim().isNotEmpty) ||
            entry.tasksCompleted > 0);
    final isCompleted = hasJournal || dayTotal > 0 || tasksDone > 0;

    if (!isCompleted) {
      return StreakDay(date: date, isCompleted: false, intensity: 0.0);
    }

    final focusScore = entry?.focusRating != null
        ? (entry!.focusRating! / 5.0).clamp(0.4, 1.0)
        : 0.6;
    final activityScore = maxDayTotal > 0
        ? (dayTotal / maxDayTotal).clamp(0.5, 1.0)
        : (tasksDone > 0 ? math.min(1.0, 0.55 + tasksDone * 0.15) : 0.65);

    final double intensity = math.max(
      0.55,
      ((focusScore * 0.5 + activityScore * 0.5)).clamp(0.55, 1.0),
    );

    return StreakDay(
      date: date,
      isCompleted: true,
      intensity: intensity,
    );
  });
});

/// Current consecutive active day streak (counting today or yesterday's unbroken run).
final currentStreakProvider = FutureProvider<int>((ref) async {
  final days = await ref.watch(streakDaysProvider.future);
  final todayStreak = calculateCurrentStreak(days);
  if (todayStreak > 0) return todayStreak;
  final yesterday = DateTime.now().subtract(const Duration(days: 1));
  return calculateCurrentStreak(days, from: yesterday);
});
