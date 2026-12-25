import 'package:flutter_test/flutter_test.dart';

import 'package:anchor/core/utils/date_extensions.dart';
import 'package:anchor/providers/journey_config_provider.dart';

void main() {
  final lateMorning = DateTime(2026, 3, 1, 11, 30);

  test('days are counted by calendar date, not 24-hour blocks', () {
    expect(calendarDaysBetween(lateMorning, DateTime(2026, 3, 11)), 10);
    expect(calendarDaysBetween(lateMorning, DateTime(2026, 3, 1)), 0);
    expect(calendarDaysBetween(lateMorning, DateTime(2026, 2, 28)), -1);
  });

  test('a goal more than a year away still has today inside its window', () {
    final journey = computeJourney(
      goalDate: DateTime(2028, 3, 1),
      startDate: null,
      rawLabel: null,
      now: lateMorning,
    );

    expect(journey.daysRemaining, 731);
    expect(journey.totalDays, 731);
    expect(journey.elapsedDays, 0);
  });

  test('a start and goal date define the window', () {
    final journey = computeJourney(
      goalDate: DateTime(2026, 3, 11),
      startDate: DateTime(2026, 2, 19),
      rawLabel: '  Placements  ',
      now: lateMorning,
    );

    expect(journey.totalDays, 20);
    expect(journey.daysRemaining, 10);
    expect(journey.progress, 0.5);
    expect(journey.label, 'Placements');
    expect(journey.isGoalReached, isFalse);
  });

  test('a past goal is reached and never negative', () {
    final journey = computeJourney(
      goalDate: DateTime(2026, 2, 1),
      startDate: DateTime(2026, 1, 1),
      rawLabel: null,
      now: lateMorning,
    );

    expect(journey.daysRemaining, 0);
    expect(journey.progress, 1.0);
    expect(journey.isGoalReached, isTrue);
  });
}
