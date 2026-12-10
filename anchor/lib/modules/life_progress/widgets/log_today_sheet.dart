import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';

import '../../../core/design/anchor_theme.dart';
import '../../../models/progress_model.dart';
import '../../../providers/database_provider.dart';
import '../../../providers/journey_config_provider.dart';
import '../../../providers/progress_provider.dart';
import '../life_progress_screen.dart';

/// Modal sheet to log today's value for a progress dimension.
class LogTodaySheet extends ConsumerStatefulWidget {
  final WeeklyProgress progress;

  const LogTodaySheet({super.key, required this.progress});

  @override
  ConsumerState<LogTodaySheet> createState() => _LogTodaySheetState();
}

class _LogTodaySheetState extends ConsumerState<LogTodaySheet> {
  double _value = 0.0;
  bool _isSaving = false;

  double get _maxValue {
    final unit = widget.progress.unit.toLowerCase();
    if (unit.contains('hr') || unit.contains('hour')) return 12.0;
    if (unit.contains('session')) return 5.0;
    if (unit.contains('prob') || unit.contains('count')) return 20.0;
    return 10.0;
  }

  double get _step {
    final unit = widget.progress.unit.toLowerCase();
    if (unit.contains('hr') || unit.contains('hour')) return 0.5;
    if (unit.contains('session')) return 1.0;
    if (unit.contains('prob')) return 1.0;
    return 0.5;
  }

  int get _divisions => (_maxValue / _step).round();

  @override
  void initState() {
    super.initState();
    _loadTodayValue();
  }

  Future<void> _loadTodayValue() async {
    final dao = ref.read(progressDaoProvider);
    final todayVal = await dao.getTodayValue(widget.progress.dimensionId);
    if (mounted) {
      setState(() {
        _value = todayVal.clamp(0.0, _maxValue);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final accentColor = Color(
      int.parse(widget.progress.colorHex.replaceFirst('#', '0xFF')),
    );
    final today = DateFormat('EEEE, d MMM yyyy').format(DateTime.now());

    return Container(
      decoration: const BoxDecoration(
        color: AnchorTheme.cardFloat,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(top: BorderSide(color: AnchorTheme.cardBorderHover)),
      ),
      padding: EdgeInsets.fromLTRB(
        24,
        16,
        24,
        24 + MediaQuery.of(context).viewInsets.bottom,
      ),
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
            Text(
              'Log ${widget.progress.dimensionName}',
              style: AnchorTheme.display(22),
            ),
            const SizedBox(height: 4),
            Text(
              today,
              style: GoogleFonts.inter(
                fontSize: 13,
                color: AnchorTheme.textMuted,
              ),
            ),
            const SizedBox(height: 26),
            Center(
              child: Column(
                children: [
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 180),
                    child: Text(
                      _value % 1 == 0
                          ? _value.toInt().toString()
                          : _value.toStringAsFixed(1),
                      key: ValueKey(_value),
                      style: AnchorTheme.display(
                        60,
                        weight: FontWeight.w800,
                        color: accentColor,
                        height: 1.0,
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    widget.progress.unit,
                    style: GoogleFonts.inter(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      color: AnchorTheme.textSecondary,
                    ),
                  ),
                ],
              ),
            ).animate().fadeIn(duration: 240.ms),
            const SizedBox(height: 22),
            SliderTheme(
              data: SliderThemeData(
                activeTrackColor: accentColor,
                inactiveTrackColor: AnchorTheme.trackBg,
                thumbColor: accentColor,
                overlayColor: accentColor.withValues(alpha: 0.16),
                trackHeight: 6,
                thumbShape:
                    const RoundSliderThumbShape(enabledThumbRadius: 10),
              ),
              child: Slider(
                value: _value,
                min: 0,
                max: _maxValue,
                divisions: _divisions,
                onChanged: (v) => setState(() => _value = v),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('0',
                      style: GoogleFonts.inter(
                          fontSize: 12, color: AnchorTheme.textMuted)),
                  Text(
                    '${_maxValue % 1 == 0 ? _maxValue.toInt() : _maxValue} ${widget.progress.unit}',
                    style: GoogleFonts.inter(
                        fontSize: 12, color: AnchorTheme.textMuted),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 26),
            SizedBox(
              width: double.infinity,
              height: 50,
              child: ElevatedButton(
                onPressed: _isSaving ? null : _save,
                style: ElevatedButton.styleFrom(
                  backgroundColor: accentColor,
                  foregroundColor: AnchorTheme.onAccent,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                  disabledBackgroundColor: accentColor.withValues(alpha: 0.45),
                ),
                child: _isSaving
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.black,
                        ),
                      )
                    : Text(
                        'Save Entry',
                        style: GoogleFonts.inter(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _save() async {
    setState(() => _isSaving = true);
    final dao = ref.read(progressDaoProvider);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);

    await dao.recordValue(widget.progress.dimensionId, today, _value);

    ref.invalidate(progressDataProvider);
    ref.invalidate(weeklyProgressProvider);
    ref.invalidate(weeklyChartDataProvider);
    ref.invalidate(weeklyChartDataForOffsetProvider);
    ref.invalidate(lifeTrendDataProvider);
    ref.invalidate(streakDataProvider);
    ref.invalidate(realInsightProvider);
    ref.invalidate(streakDaysProvider);

    if (mounted) {
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 2),
          content: Text(
            '${widget.progress.dimensionName} logged: ${_value % 1 == 0 ? _value.toInt() : _value.toStringAsFixed(1)} ${widget.progress.unit}',
          ),
        ),
      );
    }
  }
}
