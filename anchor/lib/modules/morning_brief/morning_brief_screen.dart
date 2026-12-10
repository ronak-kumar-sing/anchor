import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';

import '../../core/design/anchor_theme.dart';
import '../../core/responsive/responsive_content_layout.dart';
import '../../core/router/app_router.dart';
import '../../core/utils/task_extensions.dart';
import '../../core/widgets/anchor_background.dart';
import '../../core/widgets/skeleton_loader.dart';
import '../../core/widgets/slice_widgets.dart';
import '../../data/local/database.dart';
import '../../data/remote/weather_api.dart';
import '../../models/progress_model.dart';
import '../../providers/api_provider.dart';
import '../../providers/database_provider.dart';
import '../../providers/journey_config_provider.dart';
import '../../providers/progress_provider.dart';
import '../../providers/settings_provider.dart';
import '../../providers/sync_provider.dart';
import '../../providers/task_provider.dart';
import '../english/english_card_widget.dart';
import '../english/english_provider.dart';
import '../english/english_test_screen.dart';
import '../english/english_words_list_screen.dart';
import '../independence_clock/independence_clock_screen.dart';
import '../task_center/task_center_screen.dart';
import 'daily_brief_service.dart';

/// Weather state provider.
final weatherProvider = FutureProvider<WeatherData?>((ref) async {
  final settings = await ref.watch(settingsProvider.future);
  final lat = settings.weatherLat;
  final lon = settings.weatherLon;
  final api = ref.read(weatherApiProvider);

  final targetLat = lat ?? 30.9009;
  final targetLon = lon ?? 75.8573;

  return api.getCurrentWeather(lat: targetLat, lon: targetLon);
});

/// Morning Briefing generator provider.
final morningBriefingProvider = FutureProvider<String?>((ref) async {
  final settings = await ref.watch(settingsProvider.future);
  final journey = await ref.watch(journeyConfigProvider.future);
  final daysRemaining = journey.daysRemaining;
  final topTasks = await ref.watch(topTasksProvider.future);

  final overdueCount = topTasks.where((t) => t.isOverdue).length;

  final yesterday = DateTime.now().subtract(const Duration(days: 1));
  final dateOnly = DateTime(yesterday.year, yesterday.month, yesterday.day);
  final db = ref.read(databaseProvider);
  final yesterdayEntry = await (db.select(db.journalEntries)
        ..where((e) => e.date.equals(dateOnly)))
      .getSingleOrNull();

  final screenTimeStr = yesterdayEntry?.screenTimeMinutes != null
      ? '${yesterdayEntry!.screenTimeMinutes} minutes'
      : null;

  final progressList = await ref.watch(weeklyProgressProvider.future);
  final studyProgress = progressList.firstWhere(
    (p) =>
        p.dimensionName.toLowerCase().contains('study') ||
        p.dimensionName.toLowerCase().contains('academic'),
    orElse: () => WeeklyProgress(
      dimensionId: 'study',
      dimensionName: 'Study',
      currentWeekTotal: 0.0,
      lastWeekTotal: 0.0,
      weeklyTarget: 10.0,
      colorHex: '#C6F52C',
      unit: 'hrs',
    ),
  );
  final weeklyStudyStr =
      '${studyProgress.currentWeekTotal} / ${studyProgress.weeklyTarget} hours';

  final taskTitles = topTasks.map((t) => t.title).toList();
  await ref.read(localAiServiceProvider).initialize();
  final gemini = ref.read(geminiApiProvider);

  return DailyBriefService.getBrief(
    gemini: gemini,
    daysRemaining: daysRemaining,
    independenceLabel: settings.independenceLabel,
    topTasks: taskTitles,
    yesterdayScreenTime: screenTimeStr,
    weeklyStudyHours: weeklyStudyStr,
    overdueTaskCount: overdueCount,
  );
});

class MorningBriefScreen extends ConsumerStatefulWidget {
  const MorningBriefScreen({super.key});

  @override
  ConsumerState<MorningBriefScreen> createState() => _MorningBriefScreenState();
}

class _MorningBriefScreenState extends ConsumerState<MorningBriefScreen> {
  bool _wordsInitialized = false;
  bool _refreshing = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _ensureWordsLoaded());
  }

  Future<void> _ensureWordsLoaded() async {
    if (_wordsInitialized || !mounted) return;
    _wordsInitialized = true;
    final settings = await ref.read(settingsProvider.future);
    if (!mounted) return;
    await ref.read(localAiServiceProvider).initialize();
    if (!mounted) return;
    await ref.read(englishProvider.notifier).loadTodayWords(
          geminiApiKey: settings.geminiApiKey,
          geminiModel: settings.geminiModel,
          aiClient: ref.read(geminiApiProvider),
        );
  }

  Future<void> _refreshAll({bool forceBrief = false}) async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    try {
      if (forceBrief) {
        await DailyBriefService.invalidateToday();
      }
      ref.invalidate(topTasksProvider);
      ref.invalidate(morningBriefingProvider);
      ref.invalidate(weatherProvider);
      ref.invalidate(journeyConfigProvider);

      final settings = await ref.read(settingsProvider.future);
      await ref.read(englishProvider.notifier).loadTodayWords(
            geminiApiKey: settings.geminiApiKey,
            geminiModel: settings.geminiModel,
            aiClient: ref.read(geminiApiProvider),
          );
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  String _greetingForNow(String name) {
    final hour = DateTime.now().hour;
    final prefix = hour < 12
        ? 'Good Morning'
        : hour < 17
            ? 'Good Afternoon'
            : 'Good Evening';
    final cleanName = name.trim().isEmpty ? 'Student' : name.trim();
    return '$prefix, $cleanName';
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider).valueOrNull;
    final journey = ref.watch(journeyConfigProvider).valueOrNull;
    final name = settings?.userName ?? 'Student';
    final dateStr = DateFormat('EEEE, MMM d').format(DateTime.now());

    final mobileBody = Scaffold(
      backgroundColor: AnchorTheme.background,
      body: AnchorBackground(
        child: Column(
          children: [
            AnchorPageHeader(
              eyebrow: dateStr,
              title: _greetingForNow(name),
              actions: [
                AnchorIconButton(
                  icon: Icons.phone_android_rounded,
                  tooltip: 'SmarterPhone Retro Mode',
                  onTap: () => context.go(Routes.smarterPhone),
                ),
                const SizedBox(width: 8),
                AnchorIconButton(
                  icon: Icons.refresh_rounded,
                  tooltip: 'Refresh brief',
                  onTap: () => _refreshAll(forceBrief: true),
                ),
                const SizedBox(width: 8),
                AnchorIconButton(
                  icon: Icons.settings_outlined,
                  tooltip: 'Settings',
                  onTap: () => context.push(Routes.settings),
                ),
              ],
            ),
            Expanded(
              child: RefreshIndicator(
                color: AnchorTheme.accent,
                backgroundColor: AnchorTheme.cardBg,
                onRefresh: () => _refreshAll(forceBrief: true),
                child: SingleChildScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 108),
                  child: _buildMobileColumn(settings, journey),
                ),
              ),
            ),
          ],
        ),
      ),
    );

    return ResponsiveContentLayout(
      mobileBody: mobileBody,
      desktopBody: _buildDesktopBody(settings, journey, name, dateStr),
    );
  }

  Widget _buildMobileColumn(AppSetting? settings, JourneyConfig? journey) {
    return Column(
      children: [
        FadeSlideIn(
          delaySeconds: 0.03,
          child: _CountdownCard(
            journey: journey,
            label: settings?.independenceLabel ?? 'Target Date',
          ),
        ),
        const SizedBox(height: AnchorTheme.stackGap),
        FadeSlideIn(
          delaySeconds: 0.06,
          child: _TasksCard(
            onQuickAdd: () => _openQuickAddTask(context),
          ),
        ),
        const SizedBox(height: AnchorTheme.stackGap),
        const FadeSlideIn(
          delaySeconds: 0.09,
          child: _AICoachCard(),
        ),
        const SizedBox(height: AnchorTheme.stackGap),
        const FadeSlideIn(
          delaySeconds: 0.12,
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: _WeatherCard()),
                SizedBox(width: 14),
                Expanded(child: _CheckInCard()),
              ],
            ),
          ),
        ),
        const SizedBox(height: AnchorTheme.stackGap),
        _buildWordOfDaySection(delay: 0.15),
        const FadeSlideIn(
          delaySeconds: 0.18,
          child: _IntentionCard(),
        ),
      ],
    );
  }

  Widget _buildDesktopBody(
    AppSetting? settings,
    JourneyConfig? journey,
    String name,
    String dateStr,
  ) {
    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 40),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AnchorPageHeader(
            eyebrow: dateStr,
            title: _greetingForNow(name),
            subtitle: 'Your daily cockpit — orient in under 60 seconds',
            actions: [
              PrimaryButton(
                'Ask Coach',
                () => context.go(Routes.aiCoach),
                icon: Icons.auto_awesome_rounded,
                isOutlined: true,
                height: 38,
              ),
              const SizedBox(width: 10),
              AnchorIconButton(
                icon: _refreshing ? Icons.sync : Icons.refresh_rounded,
                tooltip: 'Refresh brief & tasks',
                onTap: () => _refreshAll(forceBrief: true),
              ),
            ],
          ),
          const SizedBox(height: 16),
          DesktopTwoColumnLayout(
            leftFlex: 7,
            rightFlex: 5,
            spacing: 20,
            left: Column(
              children: [
                FadeSlideIn(
                  delaySeconds: 0.03,
                  child: _CountdownCard(
                    journey: journey,
                    label: settings?.independenceLabel ?? 'Target Date',
                  ),
                ),
                const SizedBox(height: 16),
                FadeSlideIn(
                  delaySeconds: 0.06,
                  child: _TasksCard(
                    onQuickAdd: () => _openQuickAddTask(context),
                  ),
                ),
                const SizedBox(height: 16),
                const FadeSlideIn(
                  delaySeconds: 0.09,
                  child: _IntentionCard(),
                ),
              ],
            ),
            right: Column(
              children: [
                const FadeSlideIn(
                  delaySeconds: 0.05,
                  child: _AICoachCard(),
                ),
                const SizedBox(height: 16),
                const FadeSlideIn(
                  delaySeconds: 0.08,
                  child: IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(flex: 4, child: _WeatherCard()),
                        SizedBox(width: 14),
                        Expanded(flex: 6, child: _CheckInCard()),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                _buildWordOfDaySection(delay: 0.12),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildWordOfDaySection({required double delay}) {
    return Consumer(
      builder: (context, ref, _) {
        final englishState = ref.watch(englishProvider);
        if (!englishState.hasWords) {
          return const SizedBox.shrink();
        }
        return FadeSlideIn(
          delaySeconds: delay,
          child: Padding(
            padding: const EdgeInsets.only(bottom: AnchorTheme.stackGap),
            child: WordOfTheDayCard(
              word: englishState.words.first,
              totalWordsCount: englishState.words.length,
              testTaken: englishState.testTaken,
              testScore: englishState.testScore,
              onSeeAll: () {
                Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) =>
                      EnglishWordsListScreen(words: englishState.words),
                ));
              },
              onStartTest: () {
                Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => EnglishTestScreen(words: englishState.words),
                ));
              },
            ),
          ),
        );
      },
    );
  }

  void _openQuickAddTask(BuildContext context) {
    showAnchorModal(
      context: context,
      builder: (_) => const AddTaskBottomSheet(),
    );
  }
}

class _CountdownCard extends StatelessWidget {
  final JourneyConfig? journey;
  final String label;

  const _CountdownCard({this.journey, required this.label});

  @override
  Widget build(BuildContext context) {
    final days = journey?.daysRemaining ?? 0;
    final totalDays = journey?.totalDays ?? 365;
    final progress = journey?.progress ?? 0.0;
    final currentDay =
        totalDays > 0 ? (totalDays - days).clamp(1, totalDays) : 1;

    return CleanCard(
      padding: const EdgeInsets.all(22),
      showGlow: true,
      gradient: LinearGradient(
        colors: [
          AnchorTheme.accent.withValues(alpha: 0.07),
          AnchorTheme.cardBg,
        ],
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
      ),
      onTap: () => context.go(Routes.independenceClock),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  journey != null ? '$days' : '—',
                  style: AnchorTheme.display(
                    48,
                    weight: FontWeight.w800,
                    letterSpacing: -2.0,
                    height: 1.0,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'DAYS REMAINING',
                  style: GoogleFonts.inter(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.5,
                    color: AnchorTheme.textMuted,
                  ),
                ),
              ],
            ),
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                mainAxisSize: MainAxisSize.min,
                children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 160),
                    child: Text(
                      label.isEmpty ? 'Target Goal' : label,
                      style: GoogleFonts.inter(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: AnchorTheme.accent,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(height: 7),
                  SizedBox(
                    width: 104,
                    child: AnchorProgressBar(
                      progress: progress,
                      height: 6,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Day $currentDay of $totalDays',
                    style: GoogleFonts.inter(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: AnchorTheme.textSecondary,
                    ),
                  ),
                ],
              ),
              const SizedBox(width: 16),
              SizedBox(
                width: 58,
                height: 58,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    SizedBox(
                      width: 58,
                      height: 58,
                      child: CircularProgressIndicator(
                        value: progress,
                        strokeWidth: 4,
                        strokeCap: StrokeCap.round,
                        backgroundColor: AnchorTheme.trackBg,
                        valueColor: const AlwaysStoppedAnimation<Color>(
                          AnchorTheme.accent,
                        ),
                      ),
                    ),
                    Text(
                      '${(progress * 100).toStringAsFixed(0)}%',
                      style: AnchorTheme.display(12, weight: FontWeight.w700),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _TasksCard extends ConsumerWidget {
  final VoidCallback onQuickAdd;
  const _TasksCard({required this.onQuickAdd});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final topTasksAsync = ref.watch(topTasksProvider);

    return CleanCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              GestureDetector(
                onTap: () => context.go(Routes.taskCenter),
                child: MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: Row(
                    children: [
                      const SectionHeader(label: "Today's Focus"),
                      const SizedBox(width: 8),
                      topTasksAsync.when(
                        data: (tasks) => StatusPill(
                          label: '${tasks.length}',
                          color: AnchorTheme.accent,
                        ),
                        loading: () => const SizedBox(
                          width: 12,
                          height: 12,
                          child: CircularProgressIndicator(
                            strokeWidth: 1.5,
                            color: AnchorTheme.accent,
                          ),
                        ),
                        error: (_, _) => const Icon(
                          Icons.error_outline_rounded,
                          size: 14,
                          color: AnchorTheme.statusRed,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const Spacer(),
              MouseRegion(
                cursor: SystemMouseCursors.click,
                child: GestureDetector(
                  onTap: onQuickAdd,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: AnchorTheme.accent.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: AnchorTheme.accent.withValues(alpha: 0.35),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.add_rounded,
                            size: 14, color: AnchorTheme.accent),
                        const SizedBox(width: 4),
                        Text(
                          'Add',
                          style: GoogleFonts.inter(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: AnchorTheme.accent,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              MouseRegion(
                cursor: SystemMouseCursors.click,
                child: GestureDetector(
                  onTap: () => context.go(Routes.taskCenter),
                  child: Text(
                    'All →',
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AnchorTheme.textSecondary,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          topTasksAsync.when(
            data: (tasks) {
              if (tasks.isEmpty) {
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Row(
                    children: [
                      const Icon(Icons.check_circle_outline_rounded,
                          size: 18, color: AnchorTheme.statusGreen),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'No active tasks — add a priority or enjoy the breathing room.',
                          style: GoogleFonts.inter(
                            fontSize: 13,
                            color: AnchorTheme.textMuted,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              }
              return ListView.separated(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: tasks.length,
                separatorBuilder: (_, _) => Container(
                  height: 1,
                  color: AnchorTheme.cardBorder,
                  margin: const EdgeInsets.symmetric(vertical: 14),
                ),
                itemBuilder: (context, index) => _MiniTask(task: tasks[index]),
              );
            },
            loading: () => Column(
              children: List.generate(
                3,
                (_) => const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8.0),
                  child: AnchorSkeletonTaskItem(),
                ),
              ),
            ),
            error: (_, _) => Padding(
              padding: const EdgeInsets.symmetric(vertical: 12.0),
              child: Text(
                'Failed to load tasks.',
                style: GoogleFonts.inter(
                  fontSize: 13,
                  color: AnchorTheme.statusRed,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MiniTask extends ConsumerWidget {
  final Task task;
  const _MiniTask({required this.task});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    Color priorityColor;
    if (task.isOverdue || task.priority == 1) {
      priorityColor = AnchorTheme.statusRed;
    } else if (task.priority == 2) {
      priorityColor = AnchorTheme.statusOrange;
    } else if (task.priority == 3) {
      priorityColor = AnchorTheme.statusBlue;
    } else {
      priorityColor = AnchorTheme.accent;
    }

    final hasDescription =
        task.description != null && task.description!.trim().isNotEmpty;
    final hasDueDate = task.dueDate != null;

    Future<void> completeTask() async {
      if (task.todoistId != null) {
        try {
          await ref.read(todoistApiProvider).closeTask(task.todoistId!);
        } catch (_) {}
      }
      await ref.read(taskDaoProvider).completeTask(task.id);

      ref.invalidate(activeTasksProvider);
      ref.invalidate(overdueTasksProvider);
      ref.invalidate(tasksDueTodayProvider);
      ref.invalidate(completedTasksProvider);
      ref.invalidate(topTasksProvider);

      ref.read(syncServiceProvider).syncTasks().then((_) {
        ref.invalidate(activeTasksProvider);
        ref.invalidate(overdueTasksProvider);
        ref.invalidate(tasksDueTodayProvider);
        ref.invalidate(completedTasksProvider);
        ref.invalidate(topTasksProvider);
      });

      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            duration: Duration(seconds: 1),
            content: Text('Task completed ✓'),
          ),
        );
      }
    }

    Future<void> deleteTask() async {
      if (task.todoistId != null) {
        try {
          await ref.read(todoistApiProvider).deleteTask(task.todoistId!);
        } catch (_) {}
      }
      await ref.read(taskDaoProvider).deleteTask(task.id);

      ref.invalidate(activeTasksProvider);
      ref.invalidate(overdueTasksProvider);
      ref.invalidate(tasksDueTodayProvider);
      ref.invalidate(completedTasksProvider);
      ref.invalidate(topTasksProvider);

      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            duration: Duration(seconds: 1),
            content: Text('Task deleted'),
          ),
        );
      }
    }

    void editTask() {
      showAnchorModal(
        context: context,
        builder: (_) => AddTaskBottomSheet(taskToEdit: task),
      );
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            onTap: completeTask,
            child: Container(
              width: 22,
              height: 22,
              margin: const EdgeInsets.only(top: 1, right: 12),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: priorityColor.withValues(alpha: 0.85),
                  width: 1.8,
                ),
              ),
              child: const Center(
                child: Icon(
                  Icons.check_rounded,
                  size: 13,
                  color: Colors.transparent,
                ),
              ),
            ),
          ),
        ),
        Expanded(
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: editTask,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          task.title,
                          style: GoogleFonts.inter(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w600,
                            color: AnchorTheme.textPrimary,
                          ),
                        ),
                      ),
                      if (task.isOverdue) ...[
                        const SizedBox(width: 8),
                        const StatusPill(
                          label: 'OVERDUE',
                          color: AnchorTheme.statusRed,
                        ),
                      ],
                    ],
                  ),
                  if (hasDescription) ...[
                    const SizedBox(height: 3),
                    Text(
                      task.description!,
                      style: GoogleFonts.inter(
                        fontSize: 12.5,
                        color: AnchorTheme.textSecondary,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                  if (hasDueDate) ...[
                    const SizedBox(height: 6),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.calendar_today_rounded,
                          size: 11,
                          color: task.isOverdue
                              ? AnchorTheme.statusRed
                              : AnchorTheme.textMuted,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          task.isDueToday
                              ? 'Today'
                              : DateFormat('MMM d').format(task.dueDate!),
                          style: GoogleFonts.inter(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: task.isOverdue
                                ? AnchorTheme.statusRed
                                : AnchorTheme.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
        IconButton(
          icon: const Icon(
            Icons.delete_outline_rounded,
            color: AnchorTheme.textMuted,
            size: 18,
          ),
          tooltip: 'Delete task',
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
          onPressed: deleteTask,
        ),
      ],
    );
  }
}

class _AICoachCard extends ConsumerWidget {
  const _AICoachCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final briefingAsync = ref.watch(morningBriefingProvider);
    ref.watch(localAiServiceProvider);
    final gemini = ref.watch(geminiApiProvider);

    return CleanCard(
      onTap: () => context.go(Routes.aiCoach),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: AnchorTheme.accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(
                  Icons.auto_awesome_rounded,
                  size: 15,
                  color: AnchorTheme.accent,
                ),
              ),
              const SizedBox(width: 10),
              const SectionHeader(label: 'AI Daily Coach'),
              const Spacer(),
              Text(
                'Open Chat →',
                style: GoogleFonts.inter(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: AnchorTheme.accent,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          briefingAsync.when(
            data: (text) => Text(
              text != null && text.isNotEmpty
                  ? '"$text"'
                  : '"Lock in your top task first and protect your deep focus block today."',
              style: GoogleFonts.inter(
                fontSize: 14,
                fontStyle: FontStyle.italic,
                color: AnchorTheme.textPrimary,
                height: 1.55,
              ),
            ),
            loading: () => const AnchorSkeletonText(lines: 3),
            error: (_, _) => Text(
              '"Focus on your highest-priority task and keep your streak alive today."',
              style: GoogleFonts.inter(
                fontSize: 14,
                fontStyle: FontStyle.italic,
                color: AnchorTheme.textPrimary,
                height: 1.55,
              ),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Icon(
                Icons.memory_rounded,
                size: 12,
                color: gemini.isConfigured
                    ? AnchorTheme.statusGreen
                    : AnchorTheme.textMuted,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  gemini.isConfigured
                      ? gemini.activeEngineLabel
                      : 'Local snapshot · Tap Open Chat to install offline AI',
                  style: GoogleFonts.inter(
                    fontSize: 11,
                    color: gemini.isConfigured
                        ? AnchorTheme.statusGreen
                        : AnchorTheme.textMuted,
                    fontWeight: FontWeight.w500,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _WeatherCard extends ConsumerWidget {
  const _WeatherCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final weatherAsync = ref.watch(weatherProvider);
    final settings = ref.watch(settingsProvider).valueOrNull;
    final city = (settings?.weatherCity?.isNotEmpty == true)
        ? settings!.weatherCity!
        : 'Ludhiana';

    return CleanCard(
      padding: const EdgeInsets.all(18),
      child: weatherAsync.when(
        data: (data) => _WeatherContent(data: data, city: city),
        loading: () => const AnchorSkeletonText(lines: 3),
        error: (_, _) => _WeatherContent(data: null, city: city),
      ),
    );
  }
}

class _WeatherContent extends StatelessWidget {
  final WeatherData? data;
  final String city;

  const _WeatherContent({this.data, required this.city});

  IconData _getWeatherIcon(int code) {
    if (code == 0) return Icons.wb_sunny_rounded;
    if (code <= 3) return Icons.cloud_queue_rounded;
    if (code <= 48) return Icons.filter_drama_rounded;
    if (code <= 67) return Icons.umbrella_rounded;
    if (code <= 77) return Icons.ac_unit_rounded;
    if (code <= 99) return Icons.thunderstorm_rounded;
    return Icons.wb_cloudy_rounded;
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Icon(
              data != null
                  ? _getWeatherIcon(data!.weatherCode)
                  : Icons.cloud_off_rounded,
              size: 24,
              color: data != null ? AnchorTheme.accent : AnchorTheme.textMuted,
            ),
            const SectionHeader(label: 'Weather'),
          ],
        ),
        const SizedBox(height: 16),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              data != null ? '${data!.temperature.toStringAsFixed(0)}°' : '--°',
              style: AnchorTheme.display(36, weight: FontWeight.w800),
            ),
            const SizedBox(height: 4),
            Text(
              city,
              style: GoogleFonts.inter(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                color: AnchorTheme.textSecondary,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 2),
            Text(
              data != null
                  ? data!.description.toUpperCase()
                  : 'OFFLINE',
              style: GoogleFonts.inter(
                fontSize: 10,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.9,
                color: AnchorTheme.textMuted,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ],
    );
  }
}

class _CheckInCard extends ConsumerStatefulWidget {
  const _CheckInCard();

  @override
  ConsumerState<_CheckInCard> createState() => _CheckInCardState();
}

class _CheckInCardState extends ConsumerState<_CheckInCard> {
  int? _sleep;
  int? _energy;
  int? _focus;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final e = await ref.read(journalDaoProvider).getTodayEntry();
    if (e != null && mounted) {
      setState(() {
        _sleep = e.sleepRating;
        _energy = e.energyRating;
        _focus = e.focusRating;
      });
    }
  }

  Future<void> _save(String type, int val) async {
    int? s = _sleep;
    int? en = _energy;
    int? f = _focus;

    switch (type) {
      case 'SLEEP':
        s = val;
      case 'ENERGY':
        en = val;
      case 'FOCUS':
        f = val;
    }

    await ref.read(journalDaoProvider).updateCheckIn(
          sleepRating: s,
          energyRating: en,
          focusRating: f,
        );

    ref.invalidate(streakDaysProvider);
    ref.invalidate(journalStreakProvider);
    ref.invalidate(currentWeekCheckInsProvider);

    if (mounted) {
      setState(() {
        _sleep = s;
        _energy = en;
        _focus = f;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return CleanCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          const SectionHeader(label: 'Daily Check-In'),
          const SizedBox(height: 16),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _CheckInBarRow(
                label: 'Sleep',
                selectedValue: _sleep,
                onSelected: (v) => _save('SLEEP', v),
              ),
              const SizedBox(height: 10),
              _CheckInBarRow(
                label: 'Energy',
                selectedValue: _energy,
                onSelected: (v) => _save('ENERGY', v),
              ),
              const SizedBox(height: 10),
              _CheckInBarRow(
                label: 'Focus',
                selectedValue: _focus,
                onSelected: (v) => _save('FOCUS', v),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _CheckInBarRow extends StatelessWidget {
  final String label;
  final int? selectedValue;
  final ValueChanged<int> onSelected;

  const _CheckInBarRow({
    required this.label,
    required this.selectedValue,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(
          width: 52,
          child: Text(
            label,
            style: GoogleFonts.inter(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: AnchorTheme.textSecondary,
            ),
          ),
        ),
        Expanded(
          child: Row(
            children: List.generate(5, (i) {
              final v = i + 1;
              final active = (selectedValue ?? 0) >= v;
              return Expanded(
                child: MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: GestureDetector(
                    onTap: () => onSelected(v),
                    behavior: HitTestBehavior.opaque,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 140),
                      height: 22,
                      margin: EdgeInsets.only(left: i == 0 ? 0 : 4),
                      decoration: BoxDecoration(
                        color: active
                            ? AnchorTheme.accent
                            : AnchorTheme.cardInset,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: active
                              ? AnchorTheme.accent
                              : AnchorTheme.cardBorder,
                        ),
                      ),
                      child: Center(
                        child: Text(
                          '$v',
                          style: GoogleFonts.inter(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: active
                                ? AnchorTheme.onAccent
                                : AnchorTheme.textMuted,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            }),
          ),
        ),
      ],
    );
  }
}

class _IntentionCard extends ConsumerStatefulWidget {
  const _IntentionCard();

  @override
  ConsumerState<_IntentionCard> createState() => _IntentionCardState();
}

class _IntentionCardState extends ConsumerState<_IntentionCard> {
  final _ctrl = TextEditingController();
  final _focusNode = FocusNode();
  String _lastSavedText = '';

  @override
  void initState() {
    super.initState();
    _load();
    _focusNode.addListener(_onFocusChange);
  }

  @override
  void dispose() {
    _focusNode.removeListener(_onFocusChange);
    _focusNode.dispose();
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final e = await ref.read(journalDaoProvider).getTodayEntry();
    if (e?.dailyIntention != null && mounted) {
      _ctrl.text = e!.dailyIntention!;
      _lastSavedText = e.dailyIntention!;
    }
  }

  void _onFocusChange() {
    if (!_focusNode.hasFocus) {
      _save();
    }
  }

  Future<void> _save() async {
    final text = _ctrl.text.trim();
    if (text == _lastSavedText) return;

    await ref.read(journalDaoProvider).updateIntention(text);

    ref.invalidate(streakDaysProvider);
    ref.invalidate(journalStreakProvider);

    _lastSavedText = text;

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            text.isEmpty ? 'Intention cleared' : 'Intention saved ✓',
          ),
          duration: const Duration(seconds: 1),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return AccentCard(
      borderRadius: 16,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  "TODAY'S INTENTION",
                  style: GoogleFonts.inter(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.2,
                    color: AnchorTheme.accent,
                  ),
                ),
                const SizedBox(height: 6),
                TextField(
                  controller: _ctrl,
                  focusNode: _focusNode,
                  onSubmitted: (_) => _save(),
                  style: GoogleFonts.inter(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w500,
                    color: AnchorTheme.textPrimary,
                  ),
                  decoration: InputDecoration(
                    hintText: 'One clear sentence for what makes today a win...',
                    hintStyle: GoogleFonts.inter(
                      fontSize: 13.5,
                      color: AnchorTheme.textMuted,
                    ),
                    filled: false,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    contentPadding: EdgeInsets.zero,
                    isDense: true,
                  ),
                  maxLines: 1,
                  textInputAction: TextInputAction.done,
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          AnchorIconButton(
            icon: Icons.check_rounded,
            tooltip: 'Save intention',
            onTap: () {
              _focusNode.unfocus();
              _save();
            },
          ),
        ],
      ),
    );
  }
}
