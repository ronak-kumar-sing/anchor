import 'dart:math' as math;
import 'package:drift/drift.dart' show Value;
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shimmer/shimmer.dart';

import '../../core/design/anchor_theme.dart';
import '../../core/responsive/responsive_content_layout.dart';
import '../../core/router/app_router.dart';
import '../../core/widgets/anchor_background.dart';
import '../../core/widgets/segmented_progress_bar.dart';
import '../../core/widgets/slice_widgets.dart';
import '../../data/local/database.dart';
import '../../models/progress_model.dart';
import '../../providers/database_provider.dart';
import '../../providers/progress_provider.dart';
import 'widgets/life_trend_chart.dart';
import 'widgets/log_today_sheet.dart';
import 'widgets/workout_log_sheet.dart';

enum Period { week, month }

final selectedPeriodProvider = StateProvider<Period>((ref) => Period.week);

final progressDataProvider = FutureProvider<List<WeeklyProgress>>((ref) async {
  final period = ref.watch(selectedPeriodProvider);
  final dao = ref.watch(progressDaoProvider);
  final dimensions = await dao.getAllDimensions();
  final now = DateTime.now();

  if (period == Period.week) {
    final weekStart = DateTime(now.year, now.month, now.day)
        .subtract(Duration(days: now.weekday - 1));
    final lastWeekStart = weekStart.subtract(const Duration(days: 7));

    final results = <WeeklyProgress>[];
    for (final dim in dimensions) {
      final currentWeek = await dao.getWeeklyTotal(dim.id, weekStart);
      final lastWeek = await dao.getWeeklyTotal(dim.id, lastWeekStart);

      results.add(WeeklyProgress(
        dimensionId: dim.id,
        dimensionName: dim.name,
        currentWeekTotal: currentWeek,
        lastWeekTotal: lastWeek,
        weeklyTarget: dim.weeklyTarget,
        colorHex: dim.colorHex,
        unit: dim.unit,
      ));
    }
    return results;
  } else {
    final monthStart = DateTime(now.year, now.month, 1);
    final lastMonthStart = DateTime(now.year, now.month - 1, 1);
    final currentMonthEnd = DateTime(now.year, now.month + 1, 1)
        .subtract(const Duration(seconds: 1));
    final lastMonthEnd = monthStart.subtract(const Duration(seconds: 1));

    final results = <WeeklyProgress>[];
    for (final dim in dimensions) {
      final currentMonthValues =
          await dao.getValuesForRange(dim.id, monthStart, currentMonthEnd);
      final lastMonthValues =
          await dao.getValuesForRange(dim.id, lastMonthStart, lastMonthEnd);

      final currentTotal =
          currentMonthValues.fold<double>(0.0, (sum, v) => sum + v.value);
      final lastTotal =
          lastMonthValues.fold<double>(0.0, (sum, v) => sum + v.value);

      results.add(WeeklyProgress(
        dimensionId: dim.id,
        dimensionName: dim.name,
        currentWeekTotal: currentTotal,
        lastWeekTotal: lastTotal,
        weeklyTarget: dim.weeklyTarget * 4.0,
        colorHex: dim.colorHex,
        unit: dim.unit,
      ));
    }
    return results;
  }
});

final weeklyChartDataProvider = FutureProvider<Map<int, double>>((ref) async {
  final dao = ref.watch(progressDaoProvider);
  var selectedId = ref.watch(selectedDimensionIdProvider);
  if (selectedId == null) {
    final dims = await dao.getAllDimensions();
    if (dims.isEmpty) return {};
    selectedId = dims.first.id;
  }
  final now = DateTime.now();
  final monday = DateTime(now.year, now.month, now.day)
      .subtract(Duration(days: now.weekday - 1));
  final sunday = monday.add(const Duration(days: 7));

  final values = await dao.getValuesForRange(selectedId, monday, sunday);
  final result = <int, double>{};
  for (final v in values) {
    result[v.date.weekday] = v.value;
  }
  return result;
});

class LifeProgressScreen extends ConsumerWidget {
  const LifeProgressScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mobileBody = Scaffold(
      backgroundColor: AnchorTheme.background,
      body: AnchorBackground(
        child: _buildBody(context, ref, isMobileLayout: true),
      ),
    );

    return ResponsiveContentLayout(
      mobileBody: mobileBody,
      desktopBody: _buildBody(context, ref, isMobileLayout: false),
    );
  }

  Widget _buildBody(
    BuildContext context,
    WidgetRef ref, {
    required bool isMobileLayout,
  }) {
    final period = ref.watch(selectedPeriodProvider);
    final progressAsync = ref.watch(progressDataProvider);
    final progresses = progressAsync.valueOrNull ?? [];
    final selectedId = ref.watch(selectedDimensionIdProvider) ??
        (progresses.isNotEmpty ? progresses.first.dimensionId : null);

    return Column(
      children: [
        _buildTopBar(context, ref, period, isMobileLayout: isMobileLayout),
        Expanded(
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              isMobileLayout ? 20 : 0,
              8,
              isMobileLayout ? 20 : 0,
              isMobileLayout ? 108 : 40,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildDimensionsHeader(context),
                const SizedBox(height: 12),
                progressAsync.when(
                  data: (list) {
                    if (list.isEmpty) {
                      return const _EmptyState().animate().fadeIn(duration: 280.ms);
                    }
                    if (isMobileLayout) {
                      return Column(
                        children: List.generate(list.length, (index) {
                          final item = list[index];
                          final isSelected = item.dimensionId == selectedId;
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: _buildDimensionCard(
                                context, ref, item, isSelected, period),
                          );
                        }),
                      );
                    }
                    return _buildDesktopDimensionGrid(
                        context, ref, list, selectedId, period);
                  },
                  loading: () => const Center(
                    child: Padding(
                      padding: EdgeInsets.symmetric(vertical: 32.0),
                      child:
                          CircularProgressIndicator(color: AnchorTheme.accent),
                    ),
                  ),
                  error: (_, _) => const SizedBox.shrink(),
                ),
                const SizedBox(height: 22),

                // Charts section
                if (progresses.isNotEmpty) ...[
                  if (isMobileLayout) ...[
                    _buildTrendChartSection(ref),
                    const SizedBox(height: 16),
                    _buildWeeklyChartCard(
                        context, ref, progresses, selectedId),
                  ] else
                    DesktopTwoColumnLayout(
                      leftFlex: 1,
                      rightFlex: 1,
                      spacing: 18,
                      left: _buildTrendChartSection(ref),
                      right: _buildWeeklyChartCard(
                          context, ref, progresses, selectedId),
                    ),
                  const SizedBox(height: 22),
                ],

                // Streaks & Insights
                if (isMobileLayout) ...[
                  _buildStreaksSection(ref),
                  const SizedBox(height: 22),
                  _buildRealInsightsSection(context, ref),
                ] else
                  DesktopTwoColumnLayout(
                    leftFlex: 5,
                    rightFlex: 6,
                    spacing: 18,
                    left: _buildStreaksSection(ref),
                    right: _buildRealInsightsSection(context, ref),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildDesktopDimensionGrid(
    BuildContext context,
    WidgetRef ref,
    List<WeeklyProgress> list,
    String? selectedId,
    Period period,
  ) {
    final rows = <Widget>[];
    for (int i = 0; i < list.length; i += 2) {
      final first = list[i];
      final second = i + 1 < list.length ? list[i + 1] : null;
      rows.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _buildDimensionCard(
                  context,
                  ref,
                  first,
                  first.dimensionId == selectedId,
                  period,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: second != null
                    ? _buildDimensionCard(
                        context,
                        ref,
                        second,
                        second.dimensionId == selectedId,
                        period,
                      )
                    : const SizedBox.shrink(),
              ),
            ],
          ),
        ),
      );
    }
    return Column(children: rows);
  }

  Widget _buildTrendChartSection(WidgetRef ref) {
    return ref.watch(lifeTrendDataProvider).when(
          data: (points) => LifeTrendChart(data: points),
          loading: () => const SizedBox(
            height: 240,
            child: Center(
                child: CircularProgressIndicator(color: AnchorTheme.accent)),
          ),
          error: (_, _) => const SizedBox.shrink(),
        );
  }

  Widget _buildStreaksSection(WidgetRef ref) {
    return ref.watch(streakDataProvider).when(
          data: (streaks) => _buildStreaksCardFromDB(streaks),
          loading: () => const SizedBox.shrink(),
          error: (_, _) => const SizedBox.shrink(),
        );
  }

  Widget _buildTopBar(
    BuildContext context,
    WidgetRef ref,
    Period period, {
    required bool isMobileLayout,
  }) {
    return AnchorPageHeader(
      eyebrow: 'MEASUREMENT',
      title: 'Life Progress',
      subtitle: 'Track what compounds across weeks & months',
      actions: [
        Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: AnchorTheme.cardBg,
            borderRadius: BorderRadius.circular(100),
            border: Border.all(color: AnchorTheme.cardBorder),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildTogglePill(ref, 'Week', period == Period.week, Period.week),
              _buildTogglePill(
                  ref, 'Month', period == Period.month, Period.month),
            ],
          ),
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

  Widget _buildTogglePill(
      WidgetRef ref, String label, bool isActive, Period targetPeriod) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: () =>
            ref.read(selectedPeriodProvider.notifier).state = targetPeriod,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          decoration: BoxDecoration(
            color: isActive ? AnchorTheme.accent : Colors.transparent,
            borderRadius: BorderRadius.circular(100),
          ),
          child: Text(
            label,
            style: GoogleFonts.inter(
              fontSize: 12.5,
              fontWeight: isActive ? FontWeight.w700 : FontWeight.w500,
              color: isActive ? AnchorTheme.onAccent : AnchorTheme.textMuted,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDimensionsHeader(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        const SectionHeader(label: 'Tracked Dimensions'),
        PrimaryButton(
          'Add Dimension',
          () => _showAddDimensionBottomSheet(context),
          icon: Icons.add_rounded,
          isOutlined: true,
          height: 34,
        ),
      ],
    );
  }

  Widget _buildDimensionCard(
    BuildContext context,
    WidgetRef ref,
    WeeklyProgress progress,
    bool isSelected,
    Period period,
  ) {
    int? delta;
    IconData? trendIcon;
    final lastWeek = progress.lastWeekTotal;
    final current = progress.currentWeekTotal;
    if (lastWeek > 0) {
      final pct = ((current - lastWeek) / lastWeek * 100).round();
      delta = pct.abs();
      if (pct > 0) {
        trendIcon = Icons.arrow_upward_rounded;
      } else if (pct < 0) {
        trendIcon = Icons.arrow_downward_rounded;
      }
    }

    final dimColor = Color(
      int.parse(progress.colorHex.replaceFirst('#', '0xFF')),
    );
    final comparisonLabel =
        period == Period.week ? 'vs last week' : 'vs last month';

    return CleanCard(
      onTap: () {
        ref.read(selectedDimensionIdProvider.notifier).state =
            progress.dimensionId;
        showAnchorModal(
          context: context,
          builder: (_) => LogTodaySheet(progress: progress),
        );
      },
      borderColor:
          isSelected ? dimColor.withValues(alpha: 0.55) : AnchorTheme.cardBorder,
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: dimColor,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  progress.dimensionName,
                  style: GoogleFonts.inter(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: AnchorTheme.textPrimary,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (delta != null) ...[
                if (trendIcon != null)
                  Icon(trendIcon, size: 12, color: dimColor),
                const SizedBox(width: 2),
                Text(
                  '$delta% $comparisonLabel',
                  style: GoogleFonts.inter(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: AnchorTheme.textMuted,
                  ),
                ),
              ] else
                Text(
                  'Tap to log',
                  style: GoogleFonts.inter(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: AnchorTheme.accent,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              TweenAnimationBuilder<double>(
                tween: Tween(begin: 0.0, end: progress.currentWeekTotal),
                duration: const Duration(milliseconds: 550),
                curve: Curves.easeOutCubic,
                builder: (context, value, _) {
                  final valStr = value % 1 == 0
                      ? value.toInt().toString()
                      : value.toStringAsFixed(1);
                  return Text(
                    valStr,
                    style: AnchorTheme.display(36, weight: FontWeight.w800, height: 1.0),
                  );
                },
              ),
              const SizedBox(width: 6),
              Padding(
                padding: const EdgeInsets.only(bottom: 4.0),
                child: Text(
                  '/ ${progress.weeklyTarget % 1 == 0 ? progress.weeklyTarget.toInt() : progress.weeklyTarget} ${progress.unit}',
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    color: AnchorTheme.textMuted,
                  ),
                ),
              ),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: AnchorTheme.cardInset,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: AnchorTheme.cardBorder),
                ),
                child: Text(
                  '${(progress.progressPercent * 100).round()}%',
                  style: AnchorTheme.display(12, color: dimColor),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SegmentedProgressBar(
            progress: progress.progressPercent,
            segments: 10,
            height: 6,
            spacing: 4,
            activeColor: dimColor,
            backgroundColor: AnchorTheme.trackBg,
            borderRadius: BorderRadius.circular(4),
          ),
        ],
      ),
    );
  }

  Widget _buildWeeklyChartCard(
    BuildContext context,
    WidgetRef ref,
    List<WeeklyProgress> progresses,
    String? effectiveSelectedId,
  ) {
    final weekOffset = ref.watch(weekOffsetProvider);
    final selectedProgress = progresses.firstWhere(
      (p) => p.dimensionId == effectiveSelectedId,
      orElse: () => progresses.first,
    );
    final barAccent = Color(
      int.parse(selectedProgress.colorHex.replaceFirst('#', '0xFF')),
    );

    final chartDataAsync = ref.watch(weeklyChartDataForOffsetProvider);
    final chartValues = chartDataAsync.valueOrNull ?? {};
    final todayWeekday = DateTime.now().weekday;

    double peak = 0;
    for (final v in chartValues.values) {
      if (v > peak) peak = v;
    }
    final suggestedMax = math.max(
      4.0,
      math.max(peak * 1.25, (selectedProgress.weeklyTarget / 3.0).ceilToDouble()),
    );
    final maxY = suggestedMax.ceilToDouble();
    final gridInterval = math.max(1.0, (maxY / 3).roundToDouble());

    final String weekLabel = weekOffset == 0
        ? 'This Week'
        : (weekOffset == 1 ? 'Last Week' : '$weekOffset wks ago');

    return CleanCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const SectionHeader(label: 'Daily Breakdown'),
              const Spacer(),
              MouseRegion(
                cursor: SystemMouseCursors.click,
                child: GestureDetector(
                  onTap: () =>
                      ref.read(weekOffsetProvider.notifier).state = weekOffset + 1,
                  child: const Icon(Icons.chevron_left_rounded,
                      size: 20, color: AnchorTheme.textSecondary),
                ),
              ),
              const SizedBox(width: 6),
              Text(
                weekLabel,
                style: GoogleFonts.inter(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: AnchorTheme.textSecondary,
                ),
              ),
              const SizedBox(width: 6),
              MouseRegion(
                cursor: weekOffset > 0
                    ? SystemMouseCursors.click
                    : SystemMouseCursors.basic,
                child: GestureDetector(
                  onTap: weekOffset > 0
                      ? () => ref.read(weekOffsetProvider.notifier).state =
                          weekOffset - 1
                      : null,
                  child: Icon(
                    Icons.chevron_right_rounded,
                    size: 20,
                    color: weekOffset > 0
                        ? AnchorTheme.textSecondary
                        : AnchorTheme.textMuted.withValues(alpha: 0.35),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: progresses.map((p) {
                final isSelected = p.dimensionId == selectedProgress.dimensionId;
                return MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: GestureDetector(
                    onTap: () => ref
                        .read(selectedDimensionIdProvider.notifier)
                        .state = p.dimensionId,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 160),
                      margin: const EdgeInsets.only(right: 8),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(
                        color: isSelected
                            ? AnchorTheme.accent
                            : AnchorTheme.cardInset,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: isSelected
                              ? AnchorTheme.accent
                              : AnchorTheme.cardBorder,
                        ),
                      ),
                      child: Text(
                        p.dimensionName,
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          fontWeight:
                              isSelected ? FontWeight.w700 : FontWeight.w500,
                          color: isSelected
                              ? AnchorTheme.onAccent
                              : AnchorTheme.textSecondary,
                        ),
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 18),
          SizedBox(
            height: 170,
            child: BarChart(
              BarChartData(
                alignment: BarChartAlignment.spaceAround,
                maxY: maxY,
                barTouchData: BarTouchData(
                  enabled: true,
                  touchTooltipData: BarTouchTooltipData(
                    getTooltipColor: (_) => AnchorTheme.cardBgHigh,
                    tooltipRoundedRadius: 10,
                    getTooltipItem: (group, groupIndex, rod, rodIndex) {
                      const days = [
                        'Mon',
                        'Tue',
                        'Wed',
                        'Thu',
                        'Fri',
                        'Sat',
                        'Sun'
                      ];
                      final val = chartValues[groupIndex + 1] ?? 0.0;
                      return BarTooltipItem(
                        '${days[groupIndex]}: ${val % 1 == 0 ? val.toInt() : val.toStringAsFixed(1)} ${selectedProgress.unit}',
                        GoogleFonts.inter(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: AnchorTheme.textPrimary,
                        ),
                      );
                    },
                  ),
                ),
                gridData: FlGridData(
                  show: true,
                  drawVerticalLine: false,
                  horizontalInterval: gridInterval,
                  getDrawingHorizontalLine: (_) => FlLine(
                    color: Colors.white.withValues(alpha: 0.05),
                    strokeWidth: 1,
                    dashArray: [4, 4],
                  ),
                ),
                titlesData: FlTitlesData(
                  show: true,
                  leftTitles:
                      const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                  topTitles:
                      const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                  bottomTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      getTitlesWidget: (value, meta) {
                        const days = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];
                        final idx = value.toInt();
                        if (idx >= 0 && idx < 7) {
                          final isToday =
                              weekOffset == 0 && idx + 1 == todayWeekday;
                          return Padding(
                            padding: const EdgeInsets.only(top: 6.0),
                            child: Text(
                              days[idx],
                              style: GoogleFonts.inter(
                                fontSize: 11,
                                fontWeight: isToday
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: isToday
                                    ? barAccent
                                    : AnchorTheme.textMuted,
                              ),
                            ),
                          );
                        }
                        return const SizedBox.shrink();
                      },
                    ),
                  ),
                  rightTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 28,
                      interval: gridInterval,
                      getTitlesWidget: (value, meta) {
                        return Padding(
                          padding: const EdgeInsets.only(left: 6),
                          child: Text(
                            value.toInt().toString(),
                            style: GoogleFonts.inter(
                              fontSize: 10,
                              color: AnchorTheme.textMuted,
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
                borderData: FlBorderData(show: false),
                barGroups: List.generate(7, (i) {
                  final dayIndex = i + 1;
                  final isToday = weekOffset == 0 && dayIndex == todayWeekday;
                  final val = chartValues[dayIndex] ?? 0.0;

                  final barColor = isToday
                      ? barAccent
                      : (val > 0
                          ? barAccent.withValues(alpha: 0.45)
                          : AnchorTheme.trackBg);

                  return BarChartGroupData(
                    x: i,
                    barRods: [
                      BarChartRodData(
                        toY: val,
                        color: barColor,
                        width: 22,
                        backDrawRodData: BackgroundBarChartRodData(
                          show: true,
                          toY: maxY,
                          color: Colors.white.withValues(alpha: 0.025),
                        ),
                        borderRadius: const BorderRadius.vertical(
                            top: Radius.circular(6)),
                      ),
                    ],
                  );
                }),
              ),
              duration: const Duration(milliseconds: 500),
              curve: Curves.easeOutCubic,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStreaksCardFromDB(List<StreakData> streaks) {
    if (streaks.isEmpty) return const SizedBox.shrink();

    return CleanCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.local_fire_department_rounded,
                  size: 18, color: AnchorTheme.statusOrange),
              const SizedBox(width: 8),
              const SectionHeader(label: 'Dimension Streaks'),
            ],
          ),
          const SizedBox(height: 12),
          Column(
            children: List.generate(streaks.length, (index) {
              final item = streaks[index];
              final ringColor =
                  Color(int.parse(item.colorHex.replaceFirst('#', '0xFF')));
              final progress = item.targetStreak > 0
                  ? item.currentStreak / item.targetStreak
                  : 0.0;
              return Column(
                children: [
                  if (index > 0) const Divider(height: 1),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12.0),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            item.dimensionName,
                            style: GoogleFonts.inter(
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                              color: AnchorTheme.textPrimary,
                            ),
                          ),
                        ),
                        Text(
                          '${item.currentStreak}/${item.targetStreak}d',
                          style: GoogleFonts.inter(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                            color: AnchorTheme.textMuted,
                          ),
                        ),
                        const SizedBox(width: 12),
                        TweenAnimationBuilder<double>(
                          tween:
                              Tween(begin: 0.0, end: progress.clamp(0.0, 1.0)),
                          duration: const Duration(milliseconds: 700),
                          curve: Curves.easeOutCubic,
                          builder: (ctx, val, _) => CustomPaint(
                            painter: StreakRingPainter(
                              progress: val,
                              trackColor: AnchorTheme.trackBg,
                              arcColor: ringColor,
                              strokeWidth: 3,
                            ),
                            child: SizedBox(
                              width: 42,
                              height: 42,
                              child: Center(
                                child: Text(
                                  '${item.currentStreak}',
                                  style: AnchorTheme.display(14),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              );
            }),
          ),
        ],
      ),
    );
  }

  Widget _buildRealInsightsSection(BuildContext context, WidgetRef ref) {
    final insightAsync = ref.watch(realInsightProvider);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeader(label: 'Weekly Insights'),
        const SizedBox(height: 12),
        insightAsync.when(
          data: (data) => Column(
            children: [
              Row(
                children: [
                  Expanded(child: _buildMiniInsightCard1Real(data)),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _buildMiniInsightCard2Real(context, data),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _buildWideInsightCardReal(context, data),
            ],
          ),
          loading: () => _buildShimmerInsights(),
          error: (_, _) => const SizedBox.shrink(),
        ),
      ],
    );
  }

  Widget _buildMiniInsightCard1Real(RealInsightData data) {
    final trendIcon = data.studyTrendDirection == 'up'
        ? Icons.trending_up_rounded
        : data.studyTrendDirection == 'down'
            ? Icons.trending_down_rounded
            : Icons.trending_flat_rounded;
    final trendColor = data.studyTrendDirection == 'up'
        ? AnchorTheme.accent
        : data.studyTrendDirection == 'down'
            ? AnchorTheme.statusRed
            : AnchorTheme.textMuted;

    return CleanCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            data.studyTrend,
            style: GoogleFonts.inter(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: AnchorTheme.textMuted,
            ),
          ),
          const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(data.studyTrendPercent, style: AnchorTheme.display(22)),
              const SizedBox(width: 5),
              Text(
                data.studyTrendDirection,
                style: GoogleFonts.inter(
                  fontSize: 12,
                  color: AnchorTheme.textMuted,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Icon(trendIcon, size: 13, color: trendColor),
              const SizedBox(width: 4),
              Text(
                'vs last week',
                style: GoogleFonts.inter(fontSize: 11, color: trendColor),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildMiniInsightCard2Real(
      BuildContext context, RealInsightData data) {
    return CleanCard(
      onTap: () {
        showAnchorModal(
          context: context,
          builder: (_) => const WorkoutLogSheet(),
        );
      },
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Gym Focus',
                style: GoogleFonts.inter(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: AnchorTheme.textMuted,
                ),
              ),
              const Icon(Icons.arrow_outward_rounded,
                  size: 14, color: AnchorTheme.textMuted),
            ],
          ),
          const SizedBox(height: 14),
          Text(data.gymFocusStatus, style: AnchorTheme.display(22)),
          const SizedBox(height: 4),
          Text(
            data.gymFocusSub,
            style: GoogleFonts.inter(
              fontSize: 11,
              color: AnchorTheme.textSecondary,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }

  Widget _buildWideInsightCardReal(
      BuildContext context, RealInsightData data) {
    return CleanCard(
      onTap: () => context.go(
          data.aiSummary != null ? Routes.aiCoach : Routes.taskCenter),
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                data.aiSummary != null ? 'AI Coach Reflection' : 'Task Backlog',
                style: GoogleFonts.inter(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: AnchorTheme.textMuted,
                ),
              ),
              const Spacer(),
              Icon(
                data.aiSummary != null
                    ? Icons.auto_awesome_rounded
                    : (data.overdueTasksCount > 0
                        ? Icons.warning_amber_rounded
                        : Icons.check_circle_outline_rounded),
                size: 16,
                color: data.aiSummary != null
                    ? AnchorTheme.accent
                    : (data.overdueTasksCount > 0
                        ? AnchorTheme.statusOrange
                        : AnchorTheme.statusGreen),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (data.aiSummary != null)
            Text(
              data.aiSummary!,
              style: GoogleFonts.inter(
                fontSize: 13.5,
                height: 1.5,
                color: AnchorTheme.textPrimary,
              ),
            )
          else ...[
            Text(
              data.overdueTasksCount > 0
                  ? '${data.overdueTasksCount} overdue'
                  : 'All clear',
              style: AnchorTheme.display(20),
            ),
            const SizedBox(height: 4),
            Text(
              data.overdueTasksCount > 0
                  ? 'Tap to open Task Center and clear overdue items.'
                  : 'No overdue tasks — keep your rhythm.',
              style: GoogleFonts.inter(
                fontSize: 12,
                color: AnchorTheme.textSecondary,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildShimmerInsights() {
    return Shimmer.fromColors(
      baseColor: AnchorTheme.cardBg,
      highlightColor: AnchorTheme.cardBgHigh,
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: Container(
                  height: 112,
                  decoration: BoxDecoration(
                    color: AnchorTheme.cardBg,
                    borderRadius: BorderRadius.circular(20),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Container(
                  height: 112,
                  decoration: BoxDecoration(
                    color: AnchorTheme.cardBg,
                    borderRadius: BorderRadius.circular(20),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            height: 92,
            decoration: BoxDecoration(
              color: AnchorTheme.cardBg,
              borderRadius: BorderRadius.circular(20),
            ),
          ),
        ],
      ),
    );
  }

  void _showAddDimensionBottomSheet(BuildContext context) {
    showAnchorModal(
      context: context,
      builder: (_) => const AddDimensionBottomSheet(),
    );
  }
}

class AddDimensionBottomSheet extends ConsumerStatefulWidget {
  const AddDimensionBottomSheet({super.key});

  @override
  ConsumerState<AddDimensionBottomSheet> createState() =>
      _AddDimensionBottomSheetState();
}

class _AddDimensionBottomSheetState
    extends ConsumerState<AddDimensionBottomSheet> {
  final _nameController = TextEditingController();
  final _targetController = TextEditingController();
  final _unitController = TextEditingController();
  String _selectedColorHex = '#C6F52C';

  @override
  void dispose() {
    _nameController.dispose();
    _targetController.dispose();
    _unitController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: AnchorTheme.cardFloat,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(top: BorderSide(color: AnchorTheme.cardBorderHover)),
      ),
      padding: EdgeInsets.fromLTRB(
          24, 18, 24, 24 + MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 20),
            Text('Add Progress Dimension', style: AnchorTheme.display(20)),
            const SizedBox(height: 20),
            TextField(
              controller: _nameController,
              textInputAction: TextInputAction.next,
              style: GoogleFonts.inter(
                  fontSize: 14, color: AnchorTheme.textPrimary),
              decoration:
                  const InputDecoration(hintText: 'Name (e.g. Deep Study)'),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _targetController,
              keyboardType: TextInputType.number,
              textInputAction: TextInputAction.next,
              style: GoogleFonts.inter(
                  fontSize: 14, color: AnchorTheme.textPrimary),
              decoration:
                  const InputDecoration(hintText: 'Weekly Target (e.g. 20)'),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _unitController,
              style: GoogleFonts.inter(
                  fontSize: 14, color: AnchorTheme.textPrimary),
              decoration: const InputDecoration(
                  hintText: 'Unit (hrs, sessions, probs)'),
            ),
            const SizedBox(height: 18),
            const SectionHeader(label: 'Color Theme'),
            const SizedBox(height: 10),
            Row(
              children:
                  ['#C6F52C', '#38BDF8', '#FF5252', '#F59E0B', '#A78BFA']
                      .map((colorHex) {
                final color =
                    Color(int.parse(colorHex.replaceFirst('#', '0xFF')));
                final isSelected = _selectedColorHex == colorHex;
                return GestureDetector(
                  onTap: () => setState(() => _selectedColorHex = colorHex),
                  child: Container(
                    width: 32,
                    height: 32,
                    margin: const EdgeInsets.only(right: 12),
                    decoration: BoxDecoration(
                      color: color,
                      shape: BoxShape.circle,
                      border: isSelected
                          ? Border.all(color: Colors.white, width: 2.5)
                          : null,
                    ),
                  ),
                );
              }).toList(),
            ),
            const SizedBox(height: 24),
            Row(
              children: [
                Expanded(
                  child: TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Cancel'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: ElevatedButton(
                    onPressed: () async {
                      final name = _nameController.text.trim();
                      final targetVal =
                          double.tryParse(_targetController.text) ?? 10.0;
                      final unit = _unitController.text.trim();
                      if (name.isEmpty) return;

                      final dao = ref.read(progressDaoProvider);
                      await dao.upsertDimension(ProgressDimensionsCompanion(
                        id: Value(
                            'dim_${DateTime.now().millisecondsSinceEpoch}'),
                        name: Value(name),
                        weeklyTarget: Value(targetVal > 0 ? targetVal : 1.0),
                        unit: Value(unit.isEmpty ? 'count' : unit),
                        colorHex: Value(_selectedColorHex),
                        sortOrder: const Value(0),
                      ));
                      ref.invalidate(progressDataProvider);
                      ref.invalidate(weeklyProgressProvider);
                      ref.invalidate(streakDataProvider);
                      if (context.mounted) Navigator.pop(context);
                    },
                    child: const Text('Add Dimension'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class StreakRingPainter extends CustomPainter {
  final double progress;
  final Color trackColor;
  final Color arcColor;
  final double strokeWidth;

  StreakRingPainter({
    required this.progress,
    required this.trackColor,
    required this.arcColor,
    required this.strokeWidth,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (size.width - strokeWidth) / 2;

    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;

    final arcPaint = Paint()
      ..color = arcColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;

    canvas.drawCircle(center, radius, trackPaint);

    final sweepAngle = 2 * math.pi * progress.clamp(0.0, 1.0);
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      sweepAngle,
      false,
      arcPaint,
    );
  }

  @override
  bool shouldRepaint(covariant StreakRingPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.trackColor != trackColor ||
        oldDelegate.arcColor != arcColor ||
        oldDelegate.strokeWidth != strokeWidth;
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 48),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.show_chart, size: 48, color: AnchorTheme.textMuted),
            const SizedBox(height: 16),
            Text('No dimensions yet', style: AnchorTheme.display(18)),
            const SizedBox(height: 8),
            Text(
              'Add dimensions to track what matters to you.\nStudy hours, exercise, coding practice — you decide.',
              textAlign: TextAlign.center,
              style: GoogleFonts.inter(
                fontSize: 13,
                color: AnchorTheme.textMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
