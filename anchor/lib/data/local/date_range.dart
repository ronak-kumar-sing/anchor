import 'package:drift/drift.dart';

/// Half-open date range: `start <= column < end`.
///
/// SQL `BETWEEN` includes both ends, so "today" as `today..tomorrow` also
/// matched rows stamped exactly at tomorrow's midnight (which is how date-only
/// values are stored). Use this whenever `end` is the first instant that does
/// NOT belong to the range.
extension HalfOpenDateRange on Expression<DateTime> {
  Expression<bool> isWithin(DateTime start, DateTime end) =>
      isBiggerOrEqualValue(start) & isSmallerThanValue(end);
}
