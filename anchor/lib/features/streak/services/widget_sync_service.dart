import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/design/anchor_theme.dart';
import '../../../core/platform/native_bridge.dart';
import '../../../providers/journey_config_provider.dart';
import '../../../providers/task_provider.dart';
import '../models/streak_day.dart';
import '../models/streak_widget_data.dart';
import 'streak_calculator.dart';

/// Data model serialized for the Android Tasks home-screen widget.
class TaskWidgetData {
  final String id;
  final String title;
  final bool isCompleted;
  final String? category;

  const TaskWidgetData({
    required this.id,
    required this.title,
    required this.isCompleted,
    this.category,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'isCompleted': isCompleted,
        'category': category ?? 'General',
      };
}

/// Reactively listens to streak & task data and syncs native OS widgets on Android.
final widgetSyncProvider = Provider<void>((ref) {
  ref.listen<AsyncValue<List<StreakDay>>>(streakDaysProvider, (prev, next) {
    final days = next.valueOrNull;
    if (days != null && days.isNotEmpty) {
      final journey = ref.read(journeyConfigProvider).valueOrNull;
      final totalDays = days.length;
      final completedDays = days.where((d) => d.isCompleted).length;
      final daysLeft = journey?.daysRemaining ?? math.max(0, totalDays - completedDays);
      final percentage = totalDays > 0
          ? ((completedDays / totalDays) * 100.0).clamp(0.0, 100.0)
          : 0.0;

      final currentStreak = calculateCurrentStreak(days);
      final last7 = last7Days(days);

      final widgetData = StreakWidgetData(
        habitName: journey?.label ?? 'Focus Goal',
        currentStreak: currentStreak,
        targetDays: totalDays,
        daysLeft: daysLeft,
        percentage: percentage,
        last7Days: last7,
        accentColorHex: AnchorTheme.accent.toHex(),
      );

      WidgetSyncService.syncStreakData(widgetData);
    }
  }, fireImmediately: true);

  ref.listen(topTasksProvider, (prev, next) {
    final tasks = next.valueOrNull;
    if (tasks != null) {
      final items = tasks
          .take(8)
          .map((t) => TaskWidgetData(
                id: t.id,
                title: t.title,
                isCompleted: t.isCompleted,
                category: t.label,
              ))
          .toList();
      WidgetSyncService.syncTaskData(items);
    }
  }, fireImmediately: true);
});

class WidgetSyncService {
  WidgetSyncService._();

  static bool get _isAndroid => !kIsWeb && Platform.isAndroid;

  /// Syncs streak data to native widgets
  static Future<void> syncStreakData(StreakWidgetData data) async {
    if (!_isAndroid) return;
    try {
      final jsonStr = jsonEncode(data.toJson());
      await NativeBridge.widgetSyncChannel.invokeMethod('syncStreakData', {
        'data': jsonStr,
      });
    } on PlatformException catch (e) {
      debugPrint('Failed to sync streak widget data: ${e.message}');
    }
  }

  /// Syncs task list to native Android tasks widget
  static Future<void> syncTaskData(List<TaskWidgetData> tasks) async {
    if (!_isAndroid) return;
    try {
      final jsonStr = jsonEncode(tasks.map((t) => t.toJson()).toList());
      await NativeBridge.widgetSyncChannel.invokeMethod('syncTaskData', {
        'tasks': jsonStr,
      });
    } on PlatformException catch (e) {
      debugPrint('Failed to sync tasks widget data: ${e.message}');
    }
  }

  /// Request to pin the streak widget to the home screen
  static Future<bool> pinStreakWidget() async {
    if (!_isAndroid) return false;
    try {
      final result =
          await NativeBridge.widgetSyncChannel.invokeMethod('pinStreakWidget');
      return result == true;
    } on PlatformException catch (e) {
      debugPrint('Failed to pin streak widget: $e');
      return false;
    }
  }

  /// Request to pin the tasks widget to the home screen
  static Future<bool> pinTasksWidget() async {
    if (!_isAndroid) return false;
    try {
      final result =
          await NativeBridge.widgetSyncChannel.invokeMethod('pinTasksWidget');
      return result == true;
    } on PlatformException catch (e) {
      debugPrint('Failed to pin tasks widget: $e');
      return false;
    }
  }
}
