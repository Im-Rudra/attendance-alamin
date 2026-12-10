// Which day "Next class" and "Previous unmarked class" jump to (roll call).
// Pure date logic on one batch's schedule; the editor wires the results to
// its date switcher.

import 'package:attendance_alamin/core/time/date_range.dart';
import 'package:attendance_alamin/core/time/local_date.dart';
import 'package:attendance_alamin/domain/schedule/schedule_engine.dart';
import 'package:attendance_alamin/domain/schedule/schedule_models.dart';

/// How far back "Previous unmarked class" looks (from today).
const int kUnmarkedLookbackDays = 60;

/// The batch's next scheduled class day after [date], never past [today].
/// When no class is scheduled until today, the next calendar day (still
/// capped at today). Null on or after [today]: nothing further to take.
LocalDate? nextClassDay({
  required BatchSchedule schedule,
  required LocalDate date,
  required LocalDate today,
}) {
  final LocalDate first = date.addDays(1);
  if (first.isAfter(today)) return null;
  final List<Occurrence> found = ScheduleEngine.expand(
    range: DateRange(first, today),
    batches: <BatchSchedule>[schedule],
  ).occurrences;
  LocalDate? best;
  for (final Occurrence o in found) {
    if (o.batchId != schedule.batch.id) continue;
    if (best == null || o.date.isBefore(best)) best = o.date;
  }
  return best ?? first;
}

/// The latest scheduled class before [date], within the last
/// [kUnmarkedLookbackDays] days of [today], that has no roll call
/// ([markedOccs] holds the occurrence ids that do). Null when none.
LocalDate? previousUnmarkedDay({
  required BatchSchedule schedule,
  required LocalDate date,
  required LocalDate today,
  required Set<String> markedOccs,
}) {
  final LocalDate from = today.addDays(-kUnmarkedLookbackDays);
  final LocalDate to = date.addDays(-1);
  if (to.isBefore(from)) return null;
  final List<Occurrence> found = ScheduleEngine.expand(
    range: DateRange(from, to),
    batches: <BatchSchedule>[schedule],
  ).occurrences;
  Occurrence? best;
  for (final Occurrence o in found) {
    if (o.batchId != schedule.batch.id || markedOccs.contains(o.occ)) continue;
    if (best == null ||
        o.date.isAfter(best.date) ||
        (o.date == best.date && o.startMin > best.startMin)) {
      best = o;
    }
  }
  return best?.date;
}
