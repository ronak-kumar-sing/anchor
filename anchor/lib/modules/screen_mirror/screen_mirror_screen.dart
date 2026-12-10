import 'dart:async';
import 'dart:io';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../core/design/anchor_theme.dart';
import '../../core/responsive/responsive_content_layout.dart';
import '../../core/router/app_router.dart';
import '../../core/services/cloud_sync_service.dart';
import '../../core/services/focus_guard_service.dart';
import '../../core/services/usage_stats_service.dart';
import '../../core/widgets/anchor_background.dart';
import '../../core/widgets/slice_widgets.dart';
import '../../data/local/database.dart';
import '../../providers/database_provider.dart';
import '../../providers/screen_time_provider.dart';
import '../../providers/settings_provider.dart';

/// Screen Mirror — Real-time screen time awareness + Focus Session Timer.
class ScreenMirrorScreen extends ConsumerStatefulWidget {
  const ScreenMirrorScreen({super.key});

  @override
  ConsumerState<ScreenMirrorScreen> createState() => _ScreenMirrorScreenState();
}

class _ScreenMirrorScreenState extends ConsumerState<ScreenMirrorScreen> {
  Timer? _refreshTimer;
  Timer? _focusTimer;

  int _focusDurationMinutes = 25;
  int _remainingSeconds = 25 * 60;
  bool _focusRunning = false;

  @override
  void initState() {
    super.initState();
    if (!kIsWeb && (Platform.isAndroid || Platform.isMacOS)) {
      _refreshTimer = Timer.periodic(const Duration(seconds: 5), (_) {
        ref.invalidate(todayScreenTimeProvider);
        ref.invalidate(screenTimeByCategoryProvider);
        ref.invalidate(weeklyScreenTimeProvider);
        ref.invalidate(rawUsageStatsProvider);
        if (Platform.isMacOS) {
          ref.invalidate(macScreenTimeInfoProvider);
        }
      });
    }
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    _focusTimer?.cancel();
    super.dispose();
  }

  void _selectPreset(int minutes) {
    if (_focusRunning) return;
    setState(() {
      _focusDurationMinutes = minutes;
      _remainingSeconds = minutes * 60;
    });
  }

  void _toggleFocusTimer() {
    if (_focusRunning) {
      _focusTimer?.cancel();
      setState(() => _focusRunning = false);
      ref.read(focusGuardProvider.notifier).setFocusSessionActive(false);
      return;
    }

    setState(() => _focusRunning = true);
    ref.read(focusGuardProvider.notifier).setFocusSessionActive(true);
    _focusTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_remainingSeconds <= 1) {
        timer.cancel();
        setState(() {
          _focusRunning = false;
          _remainingSeconds = _focusDurationMinutes * 60;
        });
        ref.read(focusGuardProvider.notifier).setFocusSessionActive(false);
        _logSession(
          appName: 'Anchor Deep Focus',
          category: 'productive',
          seconds: _focusDurationMinutes * 60,
        );
      } else {
        setState(() => _remainingSeconds--);
      }
    });
  }

  Future<void> _logElapsedNow() async {
    final elapsedSeconds = (_focusDurationMinutes * 60) - _remainingSeconds;
    final toLog = elapsedSeconds >= 60 ? elapsedSeconds : _focusDurationMinutes * 60;
    _focusTimer?.cancel();
    setState(() {
      _focusRunning = false;
      _remainingSeconds = _focusDurationMinutes * 60;
    });
    await ref.read(focusGuardProvider.notifier).setFocusSessionActive(false);
    await _logSession(
      appName: 'Anchor Deep Focus',
      category: 'productive',
      seconds: toLog,
    );
  }

  Future<void> _logSession({
    required String appName,
    required String category,
    required int seconds,
  }) async {
    final now = DateTime.now();
    final db = ref.read(databaseProvider);
    await db.into(db.screenTimeSessions).insert(
          ScreenTimeSessionsCompanion(
            id: Value('focus_${now.millisecondsSinceEpoch}'),
            date: Value(DateTime(now.year, now.month, now.day)),
            appName: Value(appName),
            category: Value(category),
            startTime: Value(now.subtract(Duration(seconds: seconds))),
            endTime: Value(now),
            durationSeconds: Value(seconds),
          ),
        );

    ref.invalidate(todayScreenTimeProvider);
    ref.invalidate(screenTimeByCategoryProvider);
    ref.invalidate(weeklyScreenTimeProvider);

    if (mounted) {
      final mins = (seconds / 60).round();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Logged ${mins}m $category session ✓')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final todayMinutes = ref.watch(todayScreenTimeProvider).valueOrNull ?? 0;
    final rawStats = ref.watch(rawUsageStatsProvider).valueOrNull ?? const [];
    final macInfo = (!kIsWeb && Platform.isMacOS)
        ? (ref.watch(macScreenTimeInfoProvider).valueOrNull ??
            const MacScreenTimeInfo())
        : null;
    final cloudSync = ref.watch(cloudSyncProvider);
    final remotePhone = cloudSync.remotePhoneStats;

    final rawTotalMins = rawStats.fold<int>(
          0,
          (sum, s) => sum + s.totalTimeInForegroundMs,
        ) ~/
        60000;
    final effectiveTodayMins = todayMinutes > 0
        ? todayMinutes
        : (rawTotalMins > 0
            ? rawTotalMins
            : ((!kIsWeb && !Platform.isAndroid && remotePhone != null)
                ? remotePhone.todayScreenTimeMinutes
                : 0));
    final categoryMinutes =
        ref.watch(screenTimeByCategoryProvider).valueOrNull ?? {};
    final weeklyMinutes = ref.watch(weeklyScreenTimeProvider).valueOrNull ?? {};
    final limitMinutes =
        ref.watch(settingsProvider).valueOrNull?.distractionLimitMinutes ?? 120;

    final productiveMinutes = categoryMinutes['productive'] ?? 0;
    final distractedMinutes =
        (categoryMinutes['distracted'] ?? 0) + (categoryMinutes['Game'] ?? 0);
    final neutralMinutes = categoryMinutes['neutral'] ?? 0;

    final totalHours = effectiveTodayMins ~/ 60;
    final totalMins = effectiveTodayMins % 60;
    final health = _calculateHealth(productiveMinutes, effectiveTodayMins);

    final mobileBody = Scaffold(
      backgroundColor: AnchorTheme.background,
      body: AnchorBackground(
        child: _buildMobileBody(
          context,
          totalHours: totalHours,
          totalMins: totalMins,
          health: health,
          productiveMinutes: productiveMinutes,
          neutralMinutes: neutralMinutes,
          distractedMinutes: distractedMinutes,
          limitMinutes: limitMinutes,
          weeklyMinutes: weeklyMinutes,
          rawStats: rawStats,
          macInfo: macInfo,
          remotePhone: remotePhone,
        ),
      ),
    );

    return ResponsiveContentLayout(
      mobileBody: mobileBody,
      desktopBody: _buildDesktopBody(
        context,
        totalHours: totalHours,
        totalMins: totalMins,
        health: health,
        productiveMinutes: productiveMinutes,
        neutralMinutes: neutralMinutes,
        distractedMinutes: distractedMinutes,
        limitMinutes: limitMinutes,
        weeklyMinutes: weeklyMinutes,
        rawStats: rawStats,
        macInfo: macInfo,
        remotePhone: remotePhone,
      ),
    );
  }

  Widget _buildHeader(BuildContext context, {required bool isMobileLayout}) {
    return AnchorPageHeader(
      eyebrow: 'AWARENESS',
      title: 'Screen Mirror',
      subtitle: 'Real-time focus & distraction ledger',
      actions: [
        AnchorIconButton(
          icon: Icons.tune_rounded,
          tooltip: 'Configure distraction limit',
          onTap: () => isMobileLayout
              ? context.push(Routes.settings)
              : context.go(Routes.settings),
        ),
      ],
    );
  }

  Widget _buildMobileBody(
    BuildContext context, {
    required int totalHours,
    required int totalMins,
    required _HealthStatus health,
    required int productiveMinutes,
    required int neutralMinutes,
    required int distractedMinutes,
    required int limitMinutes,
    required Map<DateTime, int> weeklyMinutes,
    required List<AppUsageStat> rawStats,
    required MacScreenTimeInfo? macInfo,
    required SyncedPhoneStats? remotePhone,
  }) {
    return Column(
      children: [
        _buildHeader(context, isMobileLayout: true),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 108),
            child: Column(
              children: [
                if (macInfo != null) ...[
                  _MacScreenTimeSourceCard(
                    info: macInfo,
                    onRefresh: () {
                      ref.invalidate(macScreenTimeInfoProvider);
                      ref.invalidate(rawUsageStatsProvider);
                      ref.invalidate(todayScreenTimeProvider);
                    },
                  ),
                  const SizedBox(height: 16),
                ],
                _TotalTimeCard(
                  hours: totalHours,
                  minutes: totalMins,
                  health: health,
                ),
                const SizedBox(height: 16),
                _buildFocusTimerCard(),
                const SizedBox(height: 16),
                _HealthIndicator(health: health),
                const SizedBox(height: 16),
                _LimitCard(
                  distractedMinutes: distractedMinutes,
                  limitMinutes: limitMinutes,
                ),
                const SizedBox(height: 16),
                _CategoryBreakdown(
                  productive: productiveMinutes,
                  neutral: neutralMinutes,
                  distracted: distractedMinutes,
                  limit: limitMinutes,
                ),
                const SizedBox(height: 16),
                _TopAppsUsageCard(stats: rawStats),
                if (remotePhone != null && !kIsWeb && !Platform.isAndroid) ...[
                  const SizedBox(height: 16),
                  _SyncedPhoneScreenTimeCard(stats: remotePhone),
                ],
                const SizedBox(height: 16),
                _WeeklyTrendCard(weeklyData: weeklyMinutes),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildDesktopBody(
    BuildContext context, {
    required int totalHours,
    required int totalMins,
    required _HealthStatus health,
    required int productiveMinutes,
    required int neutralMinutes,
    required int distractedMinutes,
    required int limitMinutes,
    required Map<DateTime, int> weeklyMinutes,
    required List<AppUsageStat> rawStats,
    required MacScreenTimeInfo? macInfo,
    required SyncedPhoneStats? remotePhone,
  }) {
    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 40),
      child: Column(
        children: [
          _buildHeader(context, isMobileLayout: false),
          const SizedBox(height: 16),
          if (macInfo != null) ...[
            _MacScreenTimeSourceCard(
              info: macInfo,
              onRefresh: () {
                ref.invalidate(macScreenTimeInfoProvider);
                ref.invalidate(rawUsageStatsProvider);
                ref.invalidate(todayScreenTimeProvider);
              },
            ),
            const SizedBox(height: 16),
          ],
          DesktopTwoColumnLayout(
            leftFlex: 6,
            rightFlex: 5,
            spacing: 20,
            left: Column(
              children: [
                _TotalTimeCard(
                  hours: totalHours,
                  minutes: totalMins,
                  health: health,
                ),
                const SizedBox(height: 16),
                _CategoryBreakdown(
                  productive: productiveMinutes,
                  neutral: neutralMinutes,
                  distracted: distractedMinutes,
                  limit: limitMinutes,
                ),
                const SizedBox(height: 16),
                _TopAppsUsageCard(stats: rawStats),
                const SizedBox(height: 16),
                _WeeklyTrendCard(weeklyData: weeklyMinutes),
              ],
            ),
            right: Column(
              children: [
                _buildFocusTimerCard(),
                const SizedBox(height: 16),
                _HealthIndicator(health: health),
                const SizedBox(height: 16),
                _LimitCard(
                  distractedMinutes: distractedMinutes,
                  limitMinutes: limitMinutes,
                ),
                if (remotePhone != null && !kIsWeb && !Platform.isAndroid) ...[
                  const SizedBox(height: 16),
                  _SyncedPhoneScreenTimeCard(stats: remotePhone),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFocusTimerCard() {
    final guard = ref.watch(focusGuardProvider);
    final mins = (_remainingSeconds ~/ 60).toString().padLeft(2, '0');
    final secs = (_remainingSeconds % 60).toString().padLeft(2, '0');
    final progress = 1.0 -
        (_remainingSeconds / (_focusDurationMinutes * 60)).clamp(0.0, 1.0);

    return CleanCard(
      padding: const EdgeInsets.all(22),
      showGlow: _focusRunning,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const SectionHeader(label: 'Focus Session Timer'),
              const Spacer(),
              StatusPill(
                label: _focusRunning ? 'FOCUS · B&W' : 'READY',
                color:
                    _focusRunning ? AnchorTheme.accent : AnchorTheme.textMuted,
              ),
            ],
          ),
          const SizedBox(height: 18),
          Center(
            child: Text(
              '$mins:$secs',
              style: AnchorTheme.display(52,
                  weight: FontWeight.w800,
                  color: _focusRunning
                      ? AnchorTheme.accent
                      : AnchorTheme.textPrimary),
            ),
          ),
          const SizedBox(height: 14),
          AnchorProgressBar(progress: progress, height: 6),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [15, 25, 50].map((m) {
              final selected = _focusDurationMinutes == m;
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: ChoiceChip(
                  label: Text('${m}m'),
                  selected: selected,
                  onSelected: _focusRunning ? null : (_) => _selectPreset(m),
                  selectedColor: AnchorTheme.accent,
                  backgroundColor: AnchorTheme.cardInset,
                  labelStyle: GoogleFonts.inter(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: selected
                        ? AnchorTheme.onAccent
                        : AnchorTheme.textSecondary,
                  ),
                  side: BorderSide(
                    color:
                        selected ? AnchorTheme.accent : AnchorTheme.cardBorder,
                  ),
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: PrimaryButton(
                  _focusRunning ? 'Pause' : 'Start Focus',
                  _toggleFocusTimer,
                  icon: _focusRunning
                      ? Icons.pause_rounded
                      : Icons.play_arrow_rounded,
                  height: 44,
                ),
              ),
              const SizedBox(width: 10),
              PrimaryButton(
                'Log Now',
                _logElapsedNow,
                isOutlined: true,
                height: 44,
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Black & White display while in Focus Mode',
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    color: AnchorTheme.textSecondary,
                  ),
                ),
              ),
              Switch(
                value: guard.focusBlackAndWhite,
                activeThumbColor: AnchorTheme.accent,
                onChanged: (v) => ref
                    .read(focusGuardProvider.notifier)
                    .setFocusBlackAndWhite(v),
              ),
            ],
          ),
        ],
      ),
    );
  }

  _HealthStatus _calculateHealth(int productive, int total) {
    if (total == 0) return _HealthStatus.noData;
    final ratio = productive / total;
    if (ratio >= 0.5) return _HealthStatus.good;
    if (ratio >= 0.3) return _HealthStatus.fair;
    return _HealthStatus.poor;
  }
}

enum _HealthStatus { good, fair, poor, noData }

class _TotalTimeCard extends StatelessWidget {
  final int hours;
  final int minutes;
  final _HealthStatus health;

  const _TotalTimeCard({
    required this.hours,
    required this.minutes,
    required this.health,
  });

  @override
  Widget build(BuildContext context) {
    final Color healthColor = _healthColor(health);

    return CleanCard(
      padding: const EdgeInsets.all(22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const SectionHeader(label: "Today's Total"),
              Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: healthColor,
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text('$hours',
                  style: AnchorTheme.display(58,
                      weight: FontWeight.w800, height: 1)),
              const SizedBox(width: 4),
              Padding(
                padding: const EdgeInsets.only(bottom: 7),
                child: Text('h',
                    style: GoogleFonts.inter(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                        color: AnchorTheme.textSecondary)),
              ),
              const SizedBox(width: 12),
              Text('$minutes',
                  style: AnchorTheme.display(58,
                      weight: FontWeight.w800, height: 1)),
              const SizedBox(width: 4),
              Padding(
                padding: const EdgeInsets.only(bottom: 7),
                child: Text('m',
                    style: GoogleFonts.inter(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                        color: AnchorTheme.textSecondary)),
              ),
            ],
          ),
          const SizedBox(height: 16),
          StatusPill(
            label: _healthMessage(health).toUpperCase(),
            color: healthColor,
          ),
        ],
      ),
    ).animate().fadeIn(duration: 280.ms);
  }

  Color _healthColor(_HealthStatus health) {
    switch (health) {
      case _HealthStatus.good:
        return AnchorTheme.statusGreen;
      case _HealthStatus.fair:
        return AnchorTheme.statusOrange;
      case _HealthStatus.poor:
        return AnchorTheme.statusRed;
      case _HealthStatus.noData:
        return AnchorTheme.textMuted;
    }
  }

  String _healthMessage(_HealthStatus health) {
    switch (health) {
      case _HealthStatus.noData:
        return 'Start a focus session or grant usage access';
      case _HealthStatus.good:
        return 'Productive ratio is healthy';
      case _HealthStatus.fair:
        return 'Borderline — watch distractions';
      case _HealthStatus.poor:
        return 'Significantly distracted today';
    }
  }
}

class _CategoryBreakdown extends StatelessWidget {
  final int productive;
  final int neutral;
  final int distracted;
  final int limit;

  const _CategoryBreakdown({
    required this.productive,
    required this.neutral,
    required this.distracted,
    required this.limit,
  });

  @override
  Widget build(BuildContext context) {
    final total = productive + neutral + distracted;
    if (total == 0) {
      return CleanCard(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 28),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.monitor_outlined,
                    size: 38, color: AnchorTheme.textMuted),
                const SizedBox(height: 12),
                Text(
                  (!kIsWeb && (Platform.isAndroid || Platform.isMacOS))
                      ? 'No activity tracked yet today.\nUsage categories will populate here automatically.'
                      : 'Start a focus session above to log productive desktop time.',
                  textAlign: TextAlign.center,
                  style: GoogleFonts.inter(
                    fontSize: 13.5,
                    color: AnchorTheme.textMuted,
                    height: 1.5,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return CleanCard(
      padding: const EdgeInsets.all(22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionHeader(label: 'Category Breakdown'),
          const SizedBox(height: 20),
          _CategoryBar(
            label: 'Productive',
            minutes: productive,
            total: total,
            barColor: AnchorTheme.statusGreen,
            icon: Icons.trending_up_rounded,
          ),
          const SizedBox(height: 18),
          _CategoryBar(
            label: 'Neutral',
            minutes: neutral,
            total: total,
            barColor: AnchorTheme.statusOrange,
            icon: Icons.remove_rounded,
          ),
          const SizedBox(height: 18),
          _CategoryBar(
            label: 'Distracted',
            minutes: distracted,
            total: total,
            barColor: AnchorTheme.statusRed,
            icon: Icons.warning_amber_rounded,
            limit: limit,
          ),
        ],
      ),
    );
  }
}

class _CategoryBar extends StatelessWidget {
  final String label;
  final int minutes;
  final int total;
  final Color barColor;
  final IconData icon;
  final int? limit;

  const _CategoryBar({
    required this.label,
    required this.minutes,
    required this.total,
    required this.barColor,
    required this.icon,
    this.limit,
  });

  @override
  Widget build(BuildContext context) {
    final fraction = total > 0 ? minutes / total : 0.0;
    final hours = minutes ~/ 60;
    final mins = minutes % 60;
    final timeStr = hours > 0 ? '${hours}h ${mins}m' : '${mins}m';
    final overLimit = limit != null && minutes > limit!;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                color: barColor.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(icon, size: 15, color: barColor),
            ),
            const SizedBox(width: 10),
            Text(
              label,
              style: GoogleFonts.inter(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                color: AnchorTheme.textPrimary,
              ),
            ),
            const Spacer(),
            Text(
              timeStr,
              style: AnchorTheme.display(
                14,
                color: overLimit
                    ? AnchorTheme.statusRed
                    : AnchorTheme.textSecondary,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        AnchorProgressBar(
          progress: fraction,
          height: 7,
          trackColor: AnchorTheme.cardInset,
          fillColor: barColor,
        ),
        if (limit != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              'Limit: ${limit! ~/ 60}h ${limit! % 60}m',
              style: GoogleFonts.inter(
                fontSize: 11,
                color: AnchorTheme.textMuted,
              ),
            ),
          ),
      ],
    );
  }
}

class _HealthIndicator extends StatelessWidget {
  final _HealthStatus health;
  const _HealthIndicator({required this.health});

  @override
  Widget build(BuildContext context) {
    final (label, color, icon) = switch (health) {
      _HealthStatus.good => (
          'On Track',
          AnchorTheme.statusGreen,
          Icons.check_circle_rounded
        ),
      _HealthStatus.fair => (
          'Borderline',
          AnchorTheme.statusOrange,
          Icons.warning_rounded
        ),
      _HealthStatus.poor => (
          'Needs Attention',
          AnchorTheme.statusRed,
          Icons.error_rounded
        ),
      _HealthStatus.noData => (
          'Ready to Track',
          AnchorTheme.textMuted,
          Icons.hourglass_empty_rounded
        ),
    };

    return CleanCard(
      padding: const EdgeInsets.all(20),
      child: Row(
        children: [
          Container(
            width: 50,
            height: 50,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              shape: BoxShape.circle,
              border: Border.all(color: color.withValues(alpha: 0.35)),
            ),
            child: Icon(icon, size: 24, color: color),
          ),
          const SizedBox(width: 16),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SectionHeader(label: 'Health Status'),
              const SizedBox(height: 4),
              Text(
                label,
                style: AnchorTheme.display(18, color: color),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _LimitCard extends StatelessWidget {
  final int distractedMinutes;
  final int limitMinutes;

  const _LimitCard({
    required this.distractedMinutes,
    required this.limitMinutes,
  });

  @override
  Widget build(BuildContext context) {
    final remaining = limitMinutes - distractedMinutes;
    final overLimit = remaining < 0;
    final progress =
        limitMinutes > 0 ? (distractedMinutes / limitMinutes).clamp(0.0, 1.0) : 0.0;
    final barColor = overLimit ? AnchorTheme.statusRed : AnchorTheme.accent;

    return CleanCard(
      padding: const EdgeInsets.all(22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHeader(
            label: 'Distraction Limit',
            color: overLimit ? AnchorTheme.statusRed : AnchorTheme.accent,
          ),
          const SizedBox(height: 14),
          Text(
            overLimit
                ? 'Over limit by ${(-remaining) ~/ 60}h ${(-remaining) % 60}m'
                : '${remaining ~/ 60}h ${remaining % 60}m remaining',
            style: AnchorTheme.display(
              22,
              color:
                  overLimit ? AnchorTheme.statusRed : AnchorTheme.textPrimary,
            ),
          ),
          const SizedBox(height: 12),
          AnchorProgressBar(
            progress: progress,
            height: 8,
            trackColor: AnchorTheme.cardInset,
            fillColor: barColor,
          ),
          const SizedBox(height: 10),
          Text(
            'Daily cap: ${limitMinutes ~/ 60}h ${limitMinutes % 60}m',
            style: GoogleFonts.inter(
              fontSize: 12,
              color: AnchorTheme.textMuted,
            ),
          ),
        ],
      ),
    );
  }
}

class _WeeklyTrendCard extends StatelessWidget {
  final Map<DateTime, int> weeklyData;
  const _WeeklyTrendCard({required this.weeklyData});

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final weekStart = DateTime(now.year, now.month, now.day)
        .subtract(Duration(days: now.weekday - 1));

    final days = <Map<String, dynamic>>[];
    int maxMinutes = 1;

    for (int i = 0; i < 7; i++) {
      final day = weekStart.add(Duration(days: i));
      final dayKey = DateTime(day.year, day.month, day.day);
      final minutes = weeklyData[dayKey] ?? 0;
      if (minutes > maxMinutes) maxMinutes = minutes;

      final isToday = day.year == now.year &&
          day.month == now.month &&
          day.day == now.day;

      const dayLabels = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];
      days.add({
        'label': dayLabels[i],
        'minutes': minutes,
        'isToday': isToday,
      });
    }

    return CleanCard(
      padding: const EdgeInsets.all(22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionHeader(label: 'Weekly Trend'),
          const SizedBox(height: 22),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: days.map((d) {
              final height = (d['minutes'] as int) / maxMinutes;
              return _DayBar(
                day: d['label'] as String,
                height: height.clamp(0.06, 1.0),
                minutes: d['minutes'] as int,
                isToday: d['isToday'] as bool,
              );
            }).toList(),
          ),
          const SizedBox(height: 14),
          Text(
            weeklyData.isEmpty
                ? 'Log a focus session or sync Android stats to populate your weekly bar chart.'
                : 'Combined focus & screen activity this week',
            style: GoogleFonts.inter(
              fontSize: 11.5,
              color: AnchorTheme.textMuted,
            ),
          ),
        ],
      ),
    );
  }
}

class _DayBar extends StatelessWidget {
  final String day;
  final double height;
  final int minutes;
  final bool isToday;

  const _DayBar({
    required this.day,
    required this.height,
    required this.minutes,
    this.isToday = false,
  });

  @override
  Widget build(BuildContext context) {
    final hours = minutes ~/ 60;
    final mins = minutes % 60;
    final timeStr = hours > 0 ? '${hours}h ${mins}m' : '${mins}m';

    return Tooltip(
      message: timeStr,
      child: Column(
        children: [
          Container(
            width: 24,
            height: 82 * height,
            decoration: BoxDecoration(
              color: isToday
                  ? AnchorTheme.accent
                  : (minutes > 0
                      ? AnchorTheme.accent.withValues(alpha: 0.35)
                      : AnchorTheme.trackBg),
              borderRadius: BorderRadius.circular(5),
            ),
          ),
          const SizedBox(height: 8),
            Text(
              day,
              style: GoogleFonts.inter(
                fontSize: 11,
                fontWeight: isToday ? FontWeight.w700 : FontWeight.w500,
                color: isToday ? AnchorTheme.accent : AnchorTheme.textMuted,
              ),
            ),
          ],
        ),
    );
  }
}

class _MacScreenTimeSourceCard extends StatelessWidget {
  final MacScreenTimeInfo info;
  final VoidCallback onRefresh;

  const _MacScreenTimeSourceCard({
    required this.info,
    required this.onRefresh,
  });

  @override
  Widget build(BuildContext context) {
    final full = info.hasFullDiskAccess;
    return CleanCard(
      padding: const EdgeInsets.all(18),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: (full ? AnchorTheme.statusGreen : AnchorTheme.accent)
                  .withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              full ? Icons.verified_rounded : Icons.laptop_mac_rounded,
              size: 20,
              color: full ? AnchorTheme.statusGreen : AnchorTheme.accent,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  full
                      ? 'Full Mac Screen Time Connected (KnowledgeC)'
                      : 'Live Mac Screen Time Active (Idle-Aware)',
                  style: GoogleFonts.inter(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: AnchorTheme.textPrimary,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  full
                      ? 'Reading full today\'s macOS app usage history automatically${info.frontmostAppName.isNotEmpty ? ' · Active: ${info.frontmostAppName}' : ''}.'
                      : 'Tracking active Mac apps now. Grant Full Disk Access to import earlier today\'s macOS Screen Time history.',
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    color: AnchorTheme.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          if (!full)
            PrimaryButton(
              'Full History',
              () => UsageStatsService().openFullDiskAccessSettings(),
              height: 36,
              icon: Icons.lock_open_rounded,
            ),
          const SizedBox(width: 6),
          AnchorIconButton(
            icon: Icons.refresh_rounded,
            tooltip: 'Refresh Mac Screen Time',
            onTap: onRefresh,
          ),
        ],
      ),
    );
  }
}

class _TopAppsUsageCard extends StatelessWidget {
  final List<AppUsageStat> stats;

  const _TopAppsUsageCard({required this.stats});

  @override
  Widget build(BuildContext context) {
    final sorted = stats
        .where((s) => s.totalTimeInForegroundMs >= 5000)
        .toList()
      ..sort((a, b) =>
          b.totalTimeInForegroundMs.compareTo(a.totalTimeInForegroundMs));
    final top = sorted.take(8).toList();
    final maxMs = top.isNotEmpty ? top.first.totalTimeInForegroundMs : 1;

    return CleanCard(
      padding: const EdgeInsets.all(22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const SectionHeader(label: 'Apps Used Today'),
              const Spacer(),
              Text(
                '${sorted.length} app${sorted.length == 1 ? '' : 's'}',
                style: GoogleFonts.inter(
                  fontSize: 12,
                  color: AnchorTheme.textMuted,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (top.isEmpty)
            Text(
              'Switch between apps or grant Full Disk Access to populate per-app Mac usage.',
              style: GoogleFonts.inter(
                fontSize: 13,
                color: AnchorTheme.textMuted,
              ),
            )
          else
            for (final stat in top) ...[
              _AppUsageRow(stat: stat, maxMs: maxMs),
              if (stat != top.last) const SizedBox(height: 12),
            ],
        ],
      ),
    );
  }
}

class _AppUsageRow extends StatelessWidget {
  final AppUsageStat stat;
  final int maxMs;

  const _AppUsageRow({required this.stat, required this.maxMs});

  @override
  Widget build(BuildContext context) {
    final secs = stat.totalTimeInForegroundMs ~/ 1000;
    final mins = secs ~/ 60;
    final hrs = mins ~/ 60;
    final remMins = mins % 60;
    final timeLabel = hrs > 0
        ? '${hrs}h ${remMins}m'
        : (mins > 0 ? '${mins}m' : '${secs}s');
    final cat = getDefaultCategory(stat.packageName);
    final color = switch (cat) {
      'productive' => AnchorTheme.statusGreen,
      'Game' || 'distracted' => AnchorTheme.statusRed,
      _ => AnchorTheme.accent,
    };
    final frac = (stat.totalTimeInForegroundMs / maxMs).clamp(0.05, 1.0);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                stat.effectiveName,
                style: GoogleFonts.inter(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: AnchorTheme.textPrimary,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(5),
              ),
              child: Text(
                cat.toUpperCase(),
                style: GoogleFonts.inter(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w700,
                  color: color,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Text(
              timeLabel,
              style: AnchorTheme.display(13.5, color: AnchorTheme.textPrimary),
            ),
          ],
        ),
        const SizedBox(height: 6),
        AnchorProgressBar(
          progress: frac,
          height: 5,
          trackColor: AnchorTheme.cardInset,
          fillColor: color,
        ),
      ],
    );
  }
}

class _SyncedPhoneScreenTimeCard extends StatelessWidget {
  final SyncedPhoneStats stats;

  const _SyncedPhoneScreenTimeCard({required this.stats});

  @override
  Widget build(BuildContext context) {
    final total = stats.todayScreenTimeMinutes;
    final totalStr = '${total ~/ 60}h ${total % 60}m';
    return CleanCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.smartphone_rounded,
                  size: 18, color: AnchorTheme.accent),
              const SizedBox(width: 8),
              SectionHeader(label: '${stats.deviceName} · Synced'),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: _MiniMetricTile(label: 'PHONE SCREEN', value: totalStr),
              ),
              Expanded(
                child: _MiniMetricTile(
                  label: 'BGMI TODAY',
                  value: '${stats.todayBgmiMinutes}m',
                ),
              ),
              Expanded(
                child: _MiniMetricTile(
                  label: 'ALL GAMES',
                  value: '${stats.todayGameMinutes}m',
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MiniMetricTile extends StatelessWidget {
  final String label;
  final String value;
  const _MiniMetricTile({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: GoogleFonts.inter(
            fontSize: 10,
            fontWeight: FontWeight.w600,
            color: AnchorTheme.textMuted,
          ),
        ),
        const SizedBox(height: 3),
        Text(value, style: AnchorTheme.display(18)),
      ],
    );
  }
}
