import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../core/design/anchor_theme.dart';
import '../../core/responsive/responsive_content_layout.dart';
import '../../core/router/app_router.dart';
import '../../core/widgets/anchor_background.dart';
import '../../core/widgets/slice_widgets.dart';
import '../../features/streak/models/streak_widget_data.dart';
import '../../features/streak/services/streak_calculator.dart';
import '../../features/streak/services/widget_sync_service.dart';
import '../../providers/journey_config_provider.dart';
import '../../providers/task_provider.dart';

/// Live streak data for the widget preview.
final _widgetStreakPreviewProvider =
    FutureProvider<StreakWidgetData>((ref) async {
  try {
    final journey = await ref.watch(journeyConfigProvider.future);
    final streakDays = await ref.watch(streakDaysProvider.future);

    final totalDays = journey.totalDays;
    final completedDays = streakDays.where((d) => d.isCompleted).length;
    final daysLeft = journey.daysRemaining;
    final percentage = totalDays > 0
        ? ((completedDays / totalDays) * 100.0).clamp(0.0, 100.0)
        : 0.0;

    final currentStreak = calculateCurrentStreak(streakDays);
    final last7 = last7Days(streakDays);

    return StreakWidgetData(
      habitName: journey.label,
      currentStreak: currentStreak,
      targetDays: totalDays,
      daysLeft: daysLeft,
      percentage: percentage,
      last7Days: last7,
      accentColorHex: AnchorTheme.accent.toHex(),
    );
  } catch (e) {
    debugPrint('Widget streak preview error: $e');
    return const StreakWidgetData(
      habitName: 'Focus Goal',
      currentStreak: 0,
      targetDays: 365,
      daysLeft: 365,
      percentage: 0.0,
      last7Days: [false, false, false, false, false, false, false],
      accentColorHex: '#C6F52C',
    );
  }
});

/// Home screen widgets & dynamic wallpaper gallery.
class WidgetsScreen extends ConsumerStatefulWidget {
  const WidgetsScreen({super.key});

  @override
  ConsumerState<WidgetsScreen> createState() => _WidgetsScreenState();
}

class _WidgetsScreenState extends ConsumerState<WidgetsScreen> {
  bool _pinningStreak = false;
  bool _pinningTasks = false;

  Future<void> _pinStreakWidget() async {
    setState(() => _pinningStreak = true);
    final success = await WidgetSyncService.pinStreakWidget();
    if (!mounted) return;
    setState(() => _pinningStreak = false);
    _showPinResult('Streak widget pin requested', success);
  }

  Future<void> _pinTasksWidget() async {
    setState(() => _pinningTasks = true);
    final success = await WidgetSyncService.pinTasksWidget();
    if (!mounted) return;
    setState(() => _pinningTasks = false);
    _showPinResult('Tasks widget pin requested', success);
  }

  void _showPinResult(String message, bool success) {
    if (!mounted) return;
    final isAndroid = !kIsWeb && Platform.isAndroid;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          success
              ? '$message ✓'
              : (isAndroid
                  ? 'Could not open launcher pin dialog — add widget from your home screen.'
                  : 'Home screen pinning is available on Android devices.'),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final mobileBody = Scaffold(
      backgroundColor: AnchorTheme.background,
      body: AnchorBackground(
        child: _buildContent(context, isMobileLayout: true),
      ),
    );

    return ResponsiveContentLayout(
      mobileBody: mobileBody,
      desktopBody: _buildContent(context, isMobileLayout: false),
    );
  }

  Widget _buildContent(BuildContext context, {required bool isMobileLayout}) {
    final streakAsync = ref.watch(_widgetStreakPreviewProvider);
    final topTasksAsync = ref.watch(topTasksProvider);

    final streakCard = _buildWidgetCard(
      title: 'Streak Widget',
      description:
          'Keep your daily focus streak and 7-day cadence visible on your Android home screen.',
      preview: streakAsync.when(
        data: (data) => _StreakWidgetPreview(data: data),
        loading: () => const _PreviewLoading(),
        error: (_, _) => const _PreviewError(),
      ),
      buttonText: 'Pin Streak Widget',
      buttonIcon: Icons.add_to_home_screen_rounded,
      isLoading: _pinningStreak,
      onPressed: _pinStreakWidget,
    );

    final tasksCard = _buildWidgetCard(
      title: 'Tasks Widget',
      description:
          'View your top prioritized tasks synced directly from Task Center and Todoist.',
      preview: topTasksAsync.when(
        data: (tasks) => _TasksWidgetPreview(
          tasks: tasks
              .take(4)
              .map((t) => TaskWidgetData(
                    id: t.id,
                    title: t.title,
                    isCompleted: t.isCompleted,
                    category: t.label,
                  ))
              .toList(),
        ),
        loading: () => const _PreviewLoading(),
        error: (_, _) => const _PreviewError(),
      ),
      buttonText: 'Pin Tasks Widget',
      buttonIcon: Icons.checklist_rounded,
      isLoading: _pinningTasks,
      onPressed: _pinTasksWidget,
    );

    final wallpaperPromoCard = CleanCard(
      onTap: () => isMobileLayout
          ? context.push(Routes.wallpaper)
          : context.go(Routes.wallpaper),
      padding: const EdgeInsets.all(20),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: AnchorTheme.accent.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Icon(Icons.wallpaper_rounded,
                color: AnchorTheme.accent, size: 22),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Dynamic Countdown Wallpaper',
                  style: AnchorTheme.display(16),
                ),
                const SizedBox(height: 3),
                Text(
                  'Customize and auto-update a minimalist dot-grid wallpaper every midnight.',
                  style: GoogleFonts.inter(
                    fontSize: 12.5,
                    color: AnchorTheme.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          const Icon(Icons.arrow_forward_rounded,
              color: AnchorTheme.accent, size: 20),
        ],
      ),
    );

    return Column(
      children: [
        AnchorPageHeader(
          eyebrow: 'SURFACES',
          title: 'Widgets & Wallpaper',
          subtitle: 'Keep your goals ambient across your device',
          onBack: isMobileLayout
              ? () {
                  if (context.canPop()) {
                    context.pop();
                  } else {
                    context.go(Routes.independenceClock);
                  }
                }
              : null,
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              isMobileLayout ? 20 : 0,
              8,
              isMobileLayout ? 20 : 0,
              isMobileLayout ? 40 : 40,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                wallpaperPromoCard,
                const SizedBox(height: 20),
                const SectionHeader(label: 'Android Home Screen Widgets'),
                const SizedBox(height: 12),
                if (isMobileLayout) ...[
                  streakCard,
                  const SizedBox(height: 16),
                  tasksCard,
                ] else
                  DesktopTwoColumnLayout(
                    leftFlex: 1,
                    rightFlex: 1,
                    spacing: 18,
                    left: streakCard,
                    right: tasksCard,
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildWidgetCard({
    required String title,
    required String description,
    required Widget preview,
    required String buttonText,
    required IconData buttonIcon,
    required bool isLoading,
    required VoidCallback onPressed,
  }) {
    return CleanCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: AnchorTheme.display(17)),
          const SizedBox(height: 4),
          Text(
            description,
            style: GoogleFonts.inter(
              fontSize: 13,
              color: AnchorTheme.textSecondary,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 20),
          Center(
            child: Container(
              width: 280,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AnchorTheme.backgroundDeep,
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: AnchorTheme.cardBorderHover),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: preview,
              ),
            ),
          ),
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            child: PrimaryButton(
              buttonText,
              isLoading ? null : onPressed,
              icon: buttonIcon,
            ),
          ),
        ],
      ),
    );
  }
}

class _PreviewLoading extends StatelessWidget {
  const _PreviewLoading();

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 156,
      color: AnchorTheme.cardBg,
      child: const Center(
        child: SizedBox(
          width: 20,
          height: 20,
          child:
              CircularProgressIndicator(strokeWidth: 2, color: AnchorTheme.accent),
        ),
      ),
    );
  }
}

class _PreviewError extends StatelessWidget {
  const _PreviewError();

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 156,
      color: AnchorTheme.cardBg,
      child: Center(
        child: Text(
          'Unable to load preview',
          style: GoogleFonts.inter(fontSize: 13, color: AnchorTheme.textMuted),
        ),
      ),
    );
  }
}

class _StreakWidgetPreview extends StatelessWidget {
  final StreakWidgetData data;
  const _StreakWidgetPreview({required this.data});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      color: AnchorTheme.cardBg,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            data.habitName.toUpperCase(),
            style: GoogleFonts.inter(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: AnchorTheme.textMuted,
              letterSpacing: 1.0,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 4),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                '${data.currentStreak}',
                style: AnchorTheme.display(36, weight: FontWeight.w800),
              ),
              const SizedBox(width: 5),
              Text(
                'DAYS',
                style: GoogleFonts.inter(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  color: AnchorTheme.accent,
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Row(
            children: [
              Text(
                '${data.daysLeft}d left',
                style: GoogleFonts.inter(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: AnchorTheme.accent,
                ),
              ),
              Text(
                ' · ',
                style: GoogleFonts.inter(
                    fontSize: 11, color: AnchorTheme.textMuted),
              ),
              Text(
                '${math.min(100, data.percentage.toInt())}%',
                style: GoogleFonts.inter(
                    fontSize: 11, color: AnchorTheme.textPrimary),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: List.generate(data.last7Days.length, (i) {
              final active = data.last7Days[i];
              return Expanded(
                child: Container(
                  height: 12,
                  margin: EdgeInsets.only(
                      right: i == data.last7Days.length - 1 ? 0 : 4),
                  decoration: BoxDecoration(
                    color: active ? AnchorTheme.accent : Colors.transparent,
                    borderRadius: BorderRadius.circular(3),
                    border: active
                        ? null
                        : Border.all(
                            color: AnchorTheme.cardBorderHover, width: 1),
                  ),
                ),
              );
            }),
          ),
        ],
      ),
    );
  }
}

class _TasksWidgetPreview extends StatelessWidget {
  final List<TaskWidgetData> tasks;
  const _TasksWidgetPreview({required this.tasks});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      color: AnchorTheme.cardBg,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Text(
                "TODAY'S FOCUS",
                style: GoogleFonts.inter(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  color: AnchorTheme.accent,
                  letterSpacing: 1.0,
                ),
              ),
              const Spacer(),
              Text(
                '${tasks.length}',
                style: GoogleFonts.inter(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: AnchorTheme.textMuted,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (tasks.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Center(
                child: Text(
                  'All tasks clear for today.',
                  style: GoogleFonts.inter(
                      fontSize: 12, color: AnchorTheme.textMuted),
                ),
              ),
            )
          else
            ...tasks.map(
              (task) => Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    Icon(
                      task.isCompleted
                          ? Icons.check_circle_rounded
                          : Icons.radio_button_unchecked_rounded,
                      size: 15,
                      color: task.isCompleted
                          ? AnchorTheme.accent
                          : AnchorTheme.textMuted,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        task.title,
                        style: GoogleFonts.inter(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: AnchorTheme.textPrimary,
                          decoration: task.isCompleted
                              ? TextDecoration.lineThrough
                              : null,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
