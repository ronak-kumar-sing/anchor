import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/design/anchor_theme.dart';
import '../../../core/widgets/slice_widgets.dart';
import '../../../providers/database_provider.dart';
import '../../../providers/journey_config_provider.dart';
import '../../../providers/progress_provider.dart';
import '../life_progress_screen.dart';

class _WorkoutType {
  final String name;
  final IconData icon;
  final Color color;
  final List<String> muscleGroups;

  const _WorkoutType({
    required this.name,
    required this.icon,
    required this.color,
    required this.muscleGroups,
  });
}

const _workoutTypes = [
  _WorkoutType(
    name: 'Upper Body',
    icon: Icons.fitness_center,
    color: AnchorTheme.accent,
    muscleGroups: ['Chest', 'Back', 'Shoulders', 'Biceps', 'Triceps'],
  ),
  _WorkoutType(
    name: 'Lower Body',
    icon: Icons.directions_run,
    color: AnchorTheme.statusBlue,
    muscleGroups: ['Quads', 'Hamstrings', 'Glutes', 'Calves'],
  ),
  _WorkoutType(
    name: 'Cardio',
    icon: Icons.monitor_heart,
    color: AnchorTheme.statusRed,
    muscleGroups: ['Heart', 'Endurance'],
  ),
  _WorkoutType(
    name: 'Rest Day',
    icon: Icons.self_improvement,
    color: AnchorTheme.textMuted,
    muscleGroups: ['Recovery', 'Stretching'],
  ),
];

/// Interactive workout logger bottom sheet.
class WorkoutLogSheet extends ConsumerStatefulWidget {
  const WorkoutLogSheet({super.key});

  @override
  ConsumerState<WorkoutLogSheet> createState() => _WorkoutLogSheetState();
}

class _WorkoutLogSheetState extends ConsumerState<WorkoutLogSheet> {
  int? _selectedIndex;
  bool _isSaving = false;
  double _todayGymValue = 0.0;
  final Map<String, int> _weeklyMuscleHits = {};

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    final dao = ref.read(progressDaoProvider);
    final todayVal = await dao.getTodayValue('dim_gym_workouts');

    final now = DateTime.now();
    final monday = DateTime(now.year, now.month, now.day)
        .subtract(Duration(days: now.weekday - 1));
    final sunday = monday.add(const Duration(days: 6));
    final weekValues =
        await dao.getValuesForRange('dim_gym_workouts', monday, sunday);

    if (mounted) {
      setState(() {
        _todayGymValue = todayVal;
        for (int i = 0; i < weekValues.length; i++) {
          final typeIdx = i % _workoutTypes.length;
          for (final muscle in _workoutTypes[typeIdx].muscleGroups) {
            _weeklyMuscleHits[muscle] = (_weeklyMuscleHits[muscle] ?? 0) + 1;
          }
        }
      });
    }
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
            Row(
              children: [
                const Icon(Icons.fitness_center,
                    color: AnchorTheme.accent, size: 22),
                const SizedBox(width: 10),
                Text('Log Workout', style: AnchorTheme.display(22)),
                const Spacer(),
                StatusPill(
                  label: _todayGymValue > 0 ? 'LOGGED' : 'NOT YET',
                  color: _todayGymValue > 0
                      ? AnchorTheme.accent
                      : AnchorTheme.textMuted,
                ),
              ],
            ),
            const SizedBox(height: 22),
            const SectionHeader(label: 'Select Workout Type'),
            const SizedBox(height: 12),
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                crossAxisSpacing: 10,
                mainAxisSpacing: 10,
                childAspectRatio: 2.3,
              ),
              itemCount: _workoutTypes.length,
              itemBuilder: (context, index) {
                final type = _workoutTypes[index];
                final isSelected = _selectedIndex == index;

                return MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: GestureDetector(
                    onTap: () => setState(() => _selectedIndex = index),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      decoration: BoxDecoration(
                        color: isSelected
                            ? type.color.withValues(alpha: 0.15)
                            : AnchorTheme.cardBg,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: isSelected
                              ? type.color.withValues(alpha: 0.55)
                              : AnchorTheme.cardBorder,
                          width: isSelected ? 1.8 : 1,
                        ),
                      ),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 10),
                      child: Row(
                        children: [
                          Icon(type.icon, color: type.color, size: 19),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              type.name,
                              style: GoogleFonts.inter(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: isSelected
                                    ? type.color
                                    : AnchorTheme.textSecondary,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (isSelected)
                            Icon(Icons.check_circle,
                                color: type.color, size: 17),
                        ],
                      ),
                    ),
                  ),
                ).animate(delay: (index * 50).ms).fadeIn(duration: 200.ms);
              },
            ),
            const SizedBox(height: 20),
            const SectionHeader(label: "This Week's Focus"),
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: _buildMuscleChips(),
            ),
            const SizedBox(height: 24),
            SizedBox(
              width: double.infinity,
              height: 50,
              child: ElevatedButton(
                onPressed: _selectedIndex == null || _isSaving ? null : _save,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AnchorTheme.accent,
                  foregroundColor: AnchorTheme.onAccent,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                  disabledBackgroundColor:
                      AnchorTheme.accent.withValues(alpha: 0.3),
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
                        _selectedIndex != null
                            ? 'Log ${_workoutTypes[_selectedIndex!].name}'
                            : 'Select a Workout',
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

  List<Widget> _buildMuscleChips() {
    final allMuscles = <String>{};
    for (final type in _workoutTypes) {
      allMuscles.addAll(type.muscleGroups);
    }

    final selectedMuscles = _selectedIndex != null
        ? _workoutTypes[_selectedIndex!].muscleGroups.toSet()
        : <String>{};

    return allMuscles.map((muscle) {
      final hits = _weeklyMuscleHits[muscle] ?? 0;
      final isFromSelected = selectedMuscles.contains(muscle);
      final intensity = (hits / 3.0).clamp(0.0, 1.0);

      Color chipColor;
      if (isFromSelected) {
        chipColor = AnchorTheme.accent.withValues(alpha: 0.25 + intensity * 0.3);
      } else if (hits > 0) {
        chipColor = AnchorTheme.accent.withValues(alpha: 0.10 + intensity * 0.15);
      } else {
        chipColor = AnchorTheme.cardBg;
      }

      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: chipColor,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: isFromSelected
                ? AnchorTheme.accent.withValues(alpha: 0.5)
                : AnchorTheme.cardBorder,
          ),
        ),
        child: Text(
          muscle,
          style: GoogleFonts.inter(
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: isFromSelected || hits > 0
                ? AnchorTheme.textPrimary
                : AnchorTheme.textMuted,
          ),
        ),
      );
    }).toList();
  }

  Future<void> _save() async {
    if (_selectedIndex == null) return;
    setState(() => _isSaving = true);

    final dao = ref.read(progressDaoProvider);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final isRestDay = _selectedIndex == 3;

    await dao.recordValue('dim_gym_workouts', today, isRestDay ? 0.0 : 1.0);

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
      final type = _workoutTypes[_selectedIndex!];
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 2),
          content: Row(
            children: [
              Icon(type.icon, color: type.color, size: 16),
              const SizedBox(width: 8),
              Text(
                isRestDay
                    ? 'Rest day logged. Recovery matters.'
                    : '${type.name} workout logged ✓',
              ),
            ],
          ),
        ),
      );
    }
  }
}
