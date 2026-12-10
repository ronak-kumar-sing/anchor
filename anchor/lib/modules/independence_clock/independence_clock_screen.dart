import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/design/anchor_theme.dart';
import '../../core/responsive/responsive_content_layout.dart';
import '../../core/router/app_router.dart';
import '../../core/widgets/anchor_background.dart';
import '../../core/widgets/slice_widgets.dart';
import '../../features/streak/models/streak_day.dart';
import '../../features/streak/widgets/streak_clock_screen.dart';
import '../../providers/database_provider.dart';
import '../../providers/journey_config_provider.dart';
import '../../providers/settings_provider.dart';
import '../morning_brief/morning_brief_screen.dart';
import 'widgets/clock_widgets.dart';

/// Focus streak count provider.
final journalStreakProvider = FutureProvider<int>((ref) async {
  final dao = ref.watch(journalDaoProvider);
  return dao.getStreak(
      (entry) => entry.focusRating != null && entry.focusRating! >= 3);
});

/// Checked-in dates for the current week (Monday to Sunday).
final currentWeekCheckInsProvider =
    FutureProvider<List<DateTime>>((ref) async {
  final dao = ref.watch(journalDaoProvider);
  final now = DateTime.now();
  final monday = DateTime(now.year, now.month, now.day)
      .subtract(Duration(days: now.weekday - 1));
  final sunday = monday.add(const Duration(days: 7));

  final entries = await dao.getEntriesForRange(monday, sunday);
  return entries
      .where((e) => e.focusRating != null && e.focusRating! >= 1)
      .map((e) => e.date)
      .toList();
});

/// Checked-in dates for a specific month.
final monthlyCheckInsProvider =
    FutureProvider.family<List<DateTime>, DateTime>((ref, monthDate) async {
  final dao = ref.watch(journalDaoProvider);
  final startOfMonth = DateTime(monthDate.year, monthDate.month, 1);
  final endOfMonth = DateTime(monthDate.year, monthDate.month + 1, 1)
      .subtract(const Duration(seconds: 1));

  final entries = await dao.getEntriesForRange(startOfMonth, endOfMonth);
  return entries.map((e) => e.date).toList();
});

class IndependenceClockScreen extends ConsumerStatefulWidget {
  const IndependenceClockScreen({super.key});

  @override
  ConsumerState<IndependenceClockScreen> createState() =>
      _IndependenceClockScreenState();
}

class _IndependenceClockScreenState
    extends ConsumerState<IndependenceClockScreen> {
  Future<void> _pickDate(
    BuildContext context,
    DateTime? current, {
    bool isStartDate = false,
  }) async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final initial = current ?? (isStartDate ? today : today.add(const Duration(days: 180)));
    final firstDate = isStartDate ? DateTime(2000) : today;
    final lastDate =
        isStartDate ? today : today.add(const Duration(days: 365 * 10));

    final safeInitial = initial.isBefore(firstDate)
        ? firstDate
        : (initial.isAfter(lastDate) ? lastDate : initial);

    final picked = await showDatePicker(
      context: context,
      initialDate: safeInitial,
      firstDate: firstDate,
      lastDate: lastDate,
      builder: (context, child) => Theme(
        data: Theme.of(context).copyWith(
          colorScheme: const ColorScheme.dark(
            primary: AnchorTheme.accent,
            onPrimary: AnchorTheme.onAccent,
            surface: AnchorTheme.cardBgHigh,
            onSurface: AnchorTheme.textPrimary,
          ),
        ),
        child: child!,
      ),
    );
    if (picked == null) return;

    final dao = ref.read(settingsDaoProvider);
    if (isStartDate) {
      await dao.setIndependenceStartDate(picked);
    } else {
      await dao.updateTargetDate(picked);
    }

    await _syncWallpaperPrefs();

    ref.invalidate(settingsProvider);
    ref.invalidate(daysRemainingProvider);
    ref.invalidate(independenceDateProvider);
    ref.invalidate(journeyConfigProvider);
    ref.invalidate(streakDaysProvider);
    ref.invalidate(morningBriefingProvider);

    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isStartDate
                ? 'Start date set to ${DateFormat('MMM d, yyyy').format(picked)} ✓'
                : 'Target date updated to ${DateFormat('MMM d, yyyy').format(picked)} ✓',
          ),
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  Future<void> _editGoalLabel(BuildContext context, String currentLabel) async {
    final controller = TextEditingController(text: currentLabel);
    final updated = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Edit Goal Title', style: AnchorTheme.display(18)),
        content: TextField(
          controller: controller,
          autofocus: true,
          style: GoogleFonts.inter(fontSize: 14, color: AnchorTheme.textPrimary),
          decoration: const InputDecoration(
            hintText: 'e.g. Placement Season 2026',
          ),
          onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    controller.dispose();

    if (updated == null || updated.isEmpty) return;

    final dao = ref.read(settingsDaoProvider);
    final settings = await dao.getSettings();
    final targetDate =
        settings.independenceDate ?? DateTime.now().add(const Duration(days: 365));
    await dao.setIndependenceDate(targetDate, updated);
    await _syncWallpaperPrefs();

    ref.invalidate(settingsProvider);
    ref.invalidate(journeyConfigProvider);
    ref.invalidate(morningBriefingProvider);
  }

  Future<void> _syncWallpaperPrefs() async {
    try {
      final settings = await ref.read(settingsDaoProvider).getSettings();
      final prefs = await SharedPreferences.getInstance();
      if (settings.independenceDate != null) {
        await prefs.setString(
            'anchor_target_date', settings.independenceDate!.toIso8601String());
      }
      if (settings.independenceStartDate != null) {
        await prefs.setString('anchor_start_date',
            settings.independenceStartDate!.toIso8601String());
      }
      if (settings.independenceLabel != null) {
        await prefs.setString(
            'anchor_goal_title', settings.independenceLabel!);
      }
    } catch (e) {
      debugPrint('Failed to sync wallpaper prefs: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final journeyAsync = ref.watch(journeyConfigProvider);
    final journey = journeyAsync.valueOrNull ?? const JourneyConfig();

    final mobileBody = Scaffold(
      backgroundColor: AnchorTheme.background,
      body: AnchorBackground(
        child: _buildMobileBody(context, journey),
      ),
    );

    return ResponsiveContentLayout(
      mobileBody: mobileBody,
      desktopBody: _buildDesktopBody(context, journey),
    );
  }

  Widget _buildHeader(BuildContext context, JourneyConfig journey,
      {required bool isMobileLayout}) {
    return AnchorPageHeader(
      eyebrow: 'TIMELINE',
      title: 'Independence Clock',
      subtitle: 'Keep the finite horizon in full view',
      actions: [
        AnchorIconButton(
          icon: Icons.wallpaper_rounded,
          tooltip: 'Dynamic Wallpaper Studio',
          onTap: () => isMobileLayout
              ? context.push(Routes.wallpaper)
              : context.go(Routes.wallpaper),
        ),
        const SizedBox(width: 8),
        AnchorIconButton(
          icon: Icons.widgets_outlined,
          tooltip: 'Home Screen Widgets',
          onTap: () => isMobileLayout
              ? context.push(Routes.widgets)
              : context.go(Routes.widgets),
        ),
        if (isMobileLayout) ...[
          const SizedBox(width: 8),
          AnchorIconButton(
            icon: Icons.settings_outlined,
            tooltip: 'Settings',
            onTap: () => context.push(Routes.settings),
          ),
        ],
      ],
    );
  }

  Widget _buildMobileBody(BuildContext context, JourneyConfig journey) {
    final streakDays = ref.watch(streakDaysProvider).valueOrNull ?? const [];

    return Column(
      children: [
        _buildHeader(context, journey, isMobileLayout: true),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 108),
            child: Column(
              children: [
                FadeSlideIn(
                  delaySeconds: 0.04,
                  child: _buildHeroCard(context, journey),
                ),
                const SizedBox(height: 16),
                if (!journey.hasStartDate) ...[
                  FadeSlideIn(
                    delaySeconds: 0.06,
                    child: _buildStartDatePrompt(context, journey),
                  ),
                  const SizedBox(height: 16),
                ],
                const FadeSlideIn(
                  delaySeconds: 0.08,
                  child: _StreakTrackerCard(),
                ),
                const SizedBox(height: 16),
                FadeSlideIn(
                  delaySeconds: 0.10,
                  child: _buildPaceCheckCard(journey, streakDays),
                ),
                if (streakDays.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  FadeSlideIn(
                    delaySeconds: 0.12,
                    child: _buildStreakClockCard(journey.label, streakDays),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildDesktopBody(BuildContext context, JourneyConfig journey) {
    final streakDays = ref.watch(streakDaysProvider).valueOrNull ?? const [];

    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 40),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildHeader(context, journey, isMobileLayout: false),
          const SizedBox(height: 16),
          DesktopTwoColumnLayout(
            leftFlex: 6,
            rightFlex: 5,
            spacing: 20,
            left: FadeSlideIn(
              delaySeconds: 0.04,
              child: _buildHeroCard(context, journey),
            ),
            right: Column(
              children: [
                if (!journey.hasStartDate) ...[
                  FadeSlideIn(
                    delaySeconds: 0.06,
                    child: _buildStartDatePrompt(context, journey),
                  ),
                  const SizedBox(height: 16),
                ],
                const FadeSlideIn(
                  delaySeconds: 0.08,
                  child: _StreakTrackerCard(),
                ),
                const SizedBox(height: 16),
                FadeSlideIn(
                  delaySeconds: 0.10,
                  child: _buildPaceCheckCard(journey, streakDays),
                ),
              ],
            ),
          ),
          if (streakDays.isNotEmpty) ...[
            const SizedBox(height: 20),
            FadeSlideIn(
              delaySeconds: 0.14,
              child: _buildStreakClockCard(journey.label, streakDays),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildHeroCard(BuildContext context, JourneyConfig journey) {
    final goalDate = journey.goalDate;
    final startDate = journey.startDate;
    final startedStr =
        startDate != null ? DateFormat('MMM d, yyyy').format(startDate) : 'Set Start';
    final targetStr =
        goalDate != null ? DateFormat('MMM d, yyyy').format(goalDate) : 'Set Target';

    return CleanCard(
      padding: const EdgeInsets.symmetric(vertical: 34, horizontal: 22),
      showGlow: true,
      child: Column(
        children: [
          CountdownRing(
            progress: journey.progress,
            child: SpinningNumber(
              number: goalDate != null ? journey.daysRemaining : 0,
              textStyle: AnchorTheme.display(76, weight: FontWeight.w800, height: 1.0),
            ),
          ),
          const SizedBox(height: 22),
          Text(
            goalDate == null
                ? 'SET YOUR TARGET DATE'
                : (journey.isGoalReached ? 'TARGET REACHED' : 'DAYS REMAINING'),
            style: GoogleFonts.inter(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 2.0,
              color: AnchorTheme.accent,
            ),
          ),
          const SizedBox(height: 6),
          MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              onTap: () => _editGoalLabel(context, journey.label),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      'until ${journey.label}',
                      style: GoogleFonts.inter(
                        fontSize: 13.5,
                        color: AnchorTheme.textSecondary,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 6),
                  const Icon(
                    Icons.edit_outlined,
                    size: 13,
                    color: AnchorTheme.textMuted,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 22),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            alignment: WrapAlignment.center,
            children: [
              _DateActionPill(
                icon: Icons.flag_outlined,
                prefix: 'Start',
                value: startedStr,
                highlighted: startDate == null,
                onTap: () => _pickDate(context, startDate, isStartDate: true),
              ),
              _DateActionPill(
                icon: Icons.event_available_rounded,
                prefix: 'Target',
                value: targetStr,
                highlighted: goalDate == null,
                onTap: () => _pickDate(context, goalDate, isStartDate: false),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildStartDatePrompt(BuildContext context, JourneyConfig journey) {
    return CleanCard(
      onTap: () => _pickDate(context, journey.startDate, isStartDate: true),
      padding: const EdgeInsets.all(18),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: AnchorTheme.accent.withValues(alpha: 0.12),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.play_arrow_rounded,
              color: AnchorTheme.accent,
              size: 20,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Set your journey start date',
                  style: GoogleFonts.inter(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: AnchorTheme.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Tap here to anchor your dot-grid matrix and timeline pace.',
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    color: AnchorTheme.textSecondary,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
          const Icon(
            Icons.chevron_right_rounded,
            color: AnchorTheme.textMuted,
            size: 20,
          ),
        ],
      ),
    );
  }

  Widget _buildPaceCheckCard(
      JourneyConfig journey, List<StreakDay> streakDays) {
    final elapsedPercent = (journey.progress * 100).clamp(0.0, 100.0);
    final elapsedDays = journey.elapsedDays;
    final completedCheckIns = streakDays.where((d) => d.isCompleted).length;
    final checkInRate = elapsedDays > 0
        ? ((completedCheckIns / elapsedDays) * 100).clamp(0.0, 100.0)
        : 0.0;

    final String statusLabel;
    final Color statusColor;
    final IconData statusIcon;

    if (!journey.hasStartDate || journey.goalDate == null) {
      statusLabel = 'SETUP DATES';
      statusColor = AnchorTheme.textSecondary;
      statusIcon = Icons.schedule_rounded;
    } else if (checkInRate >= 70) {
      statusLabel = 'ON PACE';
      statusColor = AnchorTheme.statusGreen;
      statusIcon = Icons.local_fire_department_rounded;
    } else if (checkInRate >= 40) {
      statusLabel = 'BUILDING';
      statusColor = AnchorTheme.statusOrange;
      statusIcon = Icons.trending_up_rounded;
    } else {
      statusLabel = 'NEEDS FOCUS';
      statusColor = AnchorTheme.statusRed;
      statusIcon = Icons.bolt_rounded;
    }

    return CleanCard(
      padding: const EdgeInsets.all(22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Expanded(child: SectionHeader(label: 'Pace Check')),
              const SizedBox(width: 8),
              StatusPill(
                label: statusLabel,
                color: statusColor,
                icon: statusIcon,
              ),
            ],
          ),
          const SizedBox(height: 18),
          AnchorProgressBar(progress: journey.progress, height: 10),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              runSpacing: 6,
              children: [
                Text.rich(
                  TextSpan(
                    text: '${elapsedPercent.toStringAsFixed(0)}% ',
                    style: AnchorTheme.display(15, weight: FontWeight.w700),
                    children: [
                      TextSpan(
                        text: 'timeline elapsed',
                        style: GoogleFonts.inter(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w400,
                          color: AnchorTheme.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                Text(
                  journey.hasStartDate
                      ? 'Focus rate: ${checkInRate.toStringAsFixed(0)}%'
                      : 'Day ${journey.elapsedDays} / ${journey.totalDays}',
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AnchorTheme.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStreakClockCard(String label, List<StreakDay> streakData) {
    return CleanCard(
      padding: const EdgeInsets.all(22),
      child: StreakClockScreen(
        habitName: label,
        streakData: streakData,
        targetDays: streakData.length,
        accentColor: AnchorTheme.accent,
      ),
    );
  }
}

class _DateActionPill extends StatefulWidget {
  final IconData icon;
  final String prefix;
  final String value;
  final bool highlighted;
  final VoidCallback onTap;

  const _DateActionPill({
    required this.icon,
    required this.prefix,
    required this.value,
    required this.highlighted,
    required this.onTap,
  });

  @override
  State<_DateActionPill> createState() => _DateActionPillState();
}

class _DateActionPillState extends State<_DateActionPill> {
  bool _hovering = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          decoration: BoxDecoration(
            color: widget.highlighted
                ? AnchorTheme.accent.withValues(alpha: 0.12)
                : (_hovering ? AnchorTheme.cardBgHigh : AnchorTheme.cardInset),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: widget.highlighted
                  ? AnchorTheme.accent.withValues(alpha: 0.5)
                  : (_hovering
                      ? AnchorTheme.cardBorderHover
                      : AnchorTheme.cardBorder),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                widget.icon,
                size: 14,
                color: widget.highlighted
                    ? AnchorTheme.accent
                    : AnchorTheme.textSecondary,
              ),
              const SizedBox(width: 7),
              Text(
                '${widget.prefix}: ',
                style: GoogleFonts.inter(
                  fontSize: 11.5,
                  color: AnchorTheme.textMuted,
                ),
              ),
              Text(
                widget.value,
                style: GoogleFonts.inter(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: widget.highlighted
                      ? AnchorTheme.accent
                      : AnchorTheme.textPrimary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StreakTrackerCard extends ConsumerWidget {
  const _StreakTrackerCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final streakAsync = ref.watch(journalStreakProvider);
    final weekCheckInsAsync = ref.watch(currentWeekCheckInsProvider);

    final now = DateTime.now();
    final todayWeekday = now.weekday;
    const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

    return CleanCard(
      padding: const EdgeInsets.all(22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: AnchorTheme.statusRed.withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.local_fire_department_rounded,
                  size: 20,
                  color: AnchorTheme.statusRed,
                ),
              ),
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SectionHeader(label: 'Focus Streak'),
                  const SizedBox(height: 2),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      streakAsync.when(
                        data: (streak) => Text(
                          '$streak',
                          style: AnchorTheme.display(22),
                        ),
                        loading: () => Text('—', style: AnchorTheme.display(22)),
                        error: (_, _) =>
                            Text('0', style: AnchorTheme.display(22)),
                      ),
                      const SizedBox(width: 5),
                      Text(
                        'DAYS',
                        style: GoogleFonts.inter(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: AnchorTheme.textMuted,
                          letterSpacing: 1.0,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 20),
          weekCheckInsAsync.when(
            data: (checkIns) {
              final checkInDays = checkIns.map((d) => d.weekday).toSet();

              return Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: List.generate(7, (i) {
                  final dayIndex = i + 1;
                  final isToday = dayIndex == todayWeekday;
                  final isPast = dayIndex < todayWeekday;
                  final hasCheckIn = checkInDays.contains(dayIndex);

                  Widget indicator;
                  if (isToday) {
                    indicator = Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: hasCheckIn
                            ? AnchorTheme.accent
                            : AnchorTheme.accent.withValues(alpha: 0.12),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: AnchorTheme.accent,
                          width: 2,
                        ),
                      ),
                      child: hasCheckIn
                          ? const Icon(Icons.check_rounded,
                              size: 16, color: AnchorTheme.onAccent)
                          : Center(
                              child: Container(
                                width: 6,
                                height: 6,
                                decoration: const BoxDecoration(
                                  color: AnchorTheme.accent,
                                  shape: BoxShape.circle,
                                ),
                              ),
                            ),
                    )
                        .animate(
                            onPlay: (c) => c.repeat(reverse: true))
                        .scale(
                          begin: const Offset(0.95, 0.95),
                          end: const Offset(1.04, 1.04),
                          duration: 1200.ms,
                          curve: Curves.easeInOut,
                        );
                  } else if (hasCheckIn) {
                    indicator = Container(
                      width: 34,
                      height: 34,
                      decoration: const BoxDecoration(
                        color: AnchorTheme.accent,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.check_rounded,
                        size: 16,
                        color: AnchorTheme.onAccent,
                      ),
                    );
                  } else {
                    indicator = Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: AnchorTheme.cardInset,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: isPast
                              ? AnchorTheme.cardBorderHover
                              : AnchorTheme.cardBorder,
                        ),
                      ),
                      child: isPast
                          ? const Icon(
                              Icons.remove_rounded,
                              size: 14,
                              color: AnchorTheme.textMuted,
                            )
                          : null,
                    );
                  }

                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      indicator,
                      const SizedBox(height: 8),
                      Text(
                        weekdays[i],
                        style: GoogleFonts.inter(
                          fontSize: 10.5,
                          fontWeight:
                              isToday ? FontWeight.w700 : FontWeight.w500,
                          color: isToday
                              ? AnchorTheme.accent
                              : AnchorTheme.textMuted,
                        ),
                      ),
                    ],
                  );
                }),
              );
            },
            loading: () => const SizedBox(
              height: 54,
              child: Center(
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: AnchorTheme.accent,
                ),
              ),
            ),
            error: (_, _) => const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }
}
