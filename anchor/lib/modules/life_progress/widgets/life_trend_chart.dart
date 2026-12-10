import 'dart:math' as math;
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../../core/design/anchor_theme.dart';
import '../../../core/widgets/slice_widgets.dart';
import '../../../models/life_progress_point.dart';

class LifeTrendChart extends StatefulWidget {
  const LifeTrendChart({
    super.key,
    required this.data,
    this.height,
    this.animationDuration,
    this.curve,
    this.semanticLabel,
    this.emptyStateTitle,
    this.emptyStateSubtitle,
  });

  final List<LifeProgressPoint> data;
  final double? height;
  final Duration? animationDuration;
  final Curve? curve;
  final String? semanticLabel;
  final String? emptyStateTitle;
  final String? emptyStateSubtitle;

  @override
  State<LifeTrendChart> createState() => _LifeTrendChartState();
}

class _LifeTrendChartState extends State<LifeTrendChart> {
  int _touchedBarIndex = -1;

  @override
  Widget build(BuildContext context) {
    final semanticLabelStr = widget.semanticLabel ??
        'Life Progress trends over time for Study, Coding, and Gym Workouts.';

    if (widget.data.isEmpty) {
      return _buildEmptyState();
    }

    return Semantics(
      label: semanticLabelStr,
      child: RepaintBoundary(
        child: CleanCard(
          padding: const EdgeInsets.all(20),
          borderRadius: AnchorTheme.radiusCard,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SectionHeader(label: 'Weekly Performance Trends'),
              const SizedBox(height: 12),
              _buildLegend(),
              const SizedBox(height: 22),
              SizedBox(
                height: widget.height ?? 210.0,
                child: TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0.0, end: 1.0),
                  duration: widget.animationDuration ??
                      const Duration(milliseconds: 700),
                  curve: widget.curve ?? Curves.easeOutCubic,
                  builder: (context, scale, child) {
                    return LineChart(
                      _buildChartData(scale),
                      duration: const Duration(milliseconds: 220),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLegend() {
    return Wrap(
      spacing: 16,
      runSpacing: 8,
      children: [
        _buildLegendItem('Study Hours', AnchorTheme.accent),
        _buildLegendItem('Coding', AnchorTheme.statusBlue),
        _buildLegendItem('Gym', AnchorTheme.statusOrange),
      ],
    );
  }

  Widget _buildLegendItem(String label, Color color) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: 6),
        Text(
          label,
          style: GoogleFonts.inter(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: AnchorTheme.textSecondary,
          ),
        ),
      ],
    );
  }

  LineChartData _buildChartData(double scale) {
    double maxVal = 2.0;
    for (final pt in widget.data) {
      maxVal = math.max(maxVal, pt.study);
      maxVal = math.max(maxVal, pt.coding);
      maxVal = math.max(maxVal, pt.gym);
    }
    final maxY = (maxVal * 1.15).ceilToDouble();

    final studySpots = <FlSpot>[];
    final codingSpots = <FlSpot>[];
    final gymSpots = <FlSpot>[];

    for (int i = 0; i < widget.data.length; i++) {
      final pt = widget.data[i];
      studySpots.add(FlSpot(i.toDouble(), pt.study * scale));
      codingSpots.add(FlSpot(i.toDouble(), pt.coding * scale));
      gymSpots.add(FlSpot(i.toDouble(), pt.gym * scale));
    }

    return LineChartData(
      lineTouchData: LineTouchData(
        touchCallback: (FlTouchEvent event, LineTouchResponse? response) {
          if (!event.isInterestedForInteractions ||
              response == null ||
              response.lineBarSpots == null) {
            if (_touchedBarIndex != -1) {
              setState(() => _touchedBarIndex = -1);
            }
            return;
          }
          final spots = response.lineBarSpots!;
          if (spots.isNotEmpty) {
            setState(() => _touchedBarIndex = spots.first.barIndex);
          }
        },
        handleBuiltInTouches: true,
        touchTooltipData: LineTouchTooltipData(
          getTooltipColor: (_) => AnchorTheme.cardBgHigh,
          tooltipBorder:
              const BorderSide(color: AnchorTheme.cardBorderHover, width: 1),
          tooltipRoundedRadius: 12,
          tooltipPadding:
              const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          getTooltipItems: (touchedSpots) {
            if (touchedSpots.isEmpty) return [];

            final firstSpot = touchedSpots.first;
            final index = firstSpot.x.toInt();
            if (index < 0 || index >= widget.data.length) return [];

            final point = widget.data[index];

            return touchedSpots.map((spot) {
              if (spot.barIndex != firstSpot.barIndex) return null;
              return LineTooltipItem(
                '${point.label.toUpperCase()}\n'
                'Study: ${point.study.toStringAsFixed(1)}h · '
                'Code: ${point.coding.toStringAsFixed(1)} · '
                'Gym: ${point.gym.toStringAsFixed(0)}',
                GoogleFonts.inter(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: AnchorTheme.textPrimary,
                  height: 1.4,
                ),
              );
            }).toList();
          },
        ),
        getTouchedSpotIndicator: (barData, spotIndexes) {
          return spotIndexes.map((index) {
            return TouchedSpotIndicatorData(
              FlLine(
                color: (barData.color ?? Colors.white).withValues(alpha: 0.25),
                strokeWidth: 2,
              ),
              FlDotData(
                show: true,
                getDotPainter: (spot, percent, barData, index) {
                  return FlDotCirclePainter(
                    radius: 5,
                    color: barData.color ?? Colors.white,
                    strokeWidth: 2,
                    strokeColor: AnchorTheme.background,
                  );
                },
              ),
            );
          }).toList();
        },
      ),
      gridData: FlGridData(
        show: true,
        drawVerticalLine: false,
        horizontalInterval: maxY / 4,
        getDrawingHorizontalLine: (_) => FlLine(
          color: Colors.white.withValues(alpha: 0.05),
          strokeWidth: 1,
        ),
      ),
      titlesData: FlTitlesData(
        show: true,
        leftTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
        topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
        rightTitles: AxisTitles(
          sideTitles: SideTitles(
            showTitles: true,
            reservedSize: 28,
            interval: maxY / 4 > 0 ? maxY / 4 : 1.0,
            getTitlesWidget: (value, meta) {
              if (value == 0 || value == maxY) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.only(left: 6.0),
                child: Text(
                  value.toStringAsFixed(0),
                  style: GoogleFonts.inter(
                    fontSize: 10,
                    color: AnchorTheme.textMuted,
                  ),
                ),
              );
            },
          ),
        ),
        bottomTitles: AxisTitles(
          sideTitles: SideTitles(
            showTitles: true,
            getTitlesWidget: (value, meta) {
              final index = value.toInt();
              if (index >= 0 && index < widget.data.length) {
                return Padding(
                  padding: const EdgeInsets.only(top: 8.0),
                  child: Text(
                    widget.data[index].label,
                    style: GoogleFonts.inter(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: AnchorTheme.textMuted,
                    ),
                  ),
                );
              }
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
      borderData: FlBorderData(show: false),
      minX: 0,
      maxX: (widget.data.length - 1).toDouble(),
      minY: 0,
      maxY: maxY,
      lineBarsData: [
        _buildLineData(studySpots, AnchorTheme.accent, 0),
        _buildLineData(codingSpots, AnchorTheme.statusBlue, 1),
        _buildLineData(gymSpots, AnchorTheme.statusOrange, 2),
      ],
    );
  }

  LineChartBarData _buildLineData(
      List<FlSpot> spots, Color color, int barIndex) {
    final bool isAnyLineTouched = _touchedBarIndex != -1;
    final bool isThisLineTouched = _touchedBarIndex == barIndex;

    final double opacity =
        isAnyLineTouched ? (isThisLineTouched ? 1.0 : 0.22) : 0.85;
    final double fillOpacity =
        isAnyLineTouched ? (isThisLineTouched ? 0.12 : 0.01) : 0.06;

    return LineChartBarData(
      spots: spots,
      isCurved: true,
      color: color.withValues(alpha: opacity),
      barWidth: 2.8,
      isStrokeCapRound: true,
      dotData: const FlDotData(show: false),
      belowBarData: BarAreaData(
        show: true,
        gradient: LinearGradient(
          colors: [
            color.withValues(alpha: fillOpacity),
            color.withValues(alpha: 0.0),
          ],
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
        ),
      ),
    );
  }

  Widget _buildEmptyState() {
    final title = widget.emptyStateTitle ?? 'No progress data available';
    final subtitle =
        widget.emptyStateSubtitle ?? 'Start tracking activities to see trends';

    return CleanCard(
      padding: const EdgeInsets.all(32),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.show_chart, size: 42, color: AnchorTheme.textMuted),
            const SizedBox(height: 14),
            Text(title, style: AnchorTheme.display(16)),
            const SizedBox(height: 6),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: GoogleFonts.inter(
                fontSize: 12.5,
                color: AnchorTheme.textMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
