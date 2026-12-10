import 'package:attendance_alamin/core/time/local_date.dart';
import 'package:attendance_alamin/domain/models/batch.dart';
import 'package:attendance_alamin/domain/models/enums.dart';
import 'package:attendance_alamin/domain/models/value_equality.dart';

/// A stored holiday (schema v3, `holidays` + `holiday_batches`): every
/// regular class of the covered batches between [start] and [end]
/// (inclusive) is cancelled with reason `holiday` and this holiday's id, so
/// deleting the holiday restores exactly those classes.
class Holiday {
  const Holiday({
    required this.id,
    required this.start,
    required this.end,
    required this.scope,
    this.reason,
    this.batchIds = const <String>{},
    this.createdAtMs = 0,
  });

  final String id;
  final LocalDate start;

  /// Inclusive; never before [start].
  final LocalDate end;

  /// The teacher's name for it ("Eid", "Exam break"); null when not given.
  final String? reason;
  final HolidayScope scope;

  /// The batches of a [HolidayScope.custom] holiday (empty otherwise).
  final Set<String> batchIds;

  /// When it was created (UTC epoch ms), for sorting.
  final int createdAtMs;

  /// Whether [date] lies in the holiday.
  bool containsDate(LocalDate date) => !date.isBefore(start) && !date.isAfter(end);

  /// Whether the holiday covers [batch] (its kind or, for a custom scope, its
  /// id). Archived batches are covered too; they have no classes anyway.
  bool covers(Batch batch) => holidayCovers(scope, batchIds, batch);

  @override
  bool operator ==(Object other) =>
      other is Holiday &&
      other.id == id &&
      other.start == start &&
      other.end == end &&
      other.reason == reason &&
      other.scope == scope &&
      setEq(other.batchIds, batchIds) &&
      other.createdAtMs == createdAtMs;

  @override
  int get hashCode => Object.hash(id, start, end, reason, scope,
      Object.hashAllUnordered(batchIds), createdAtMs);

  @override
  String toString() => 'Holiday($id, $start..$end, ${scope.code})';
}

/// What the holiday form saves (schema v3).
class HolidayDraft {
  const HolidayDraft({
    required this.start,
    required this.end,
    this.scope = HolidayScope.all,
    this.reason,
    this.batchIds = const <String>{},
  });

  final LocalDate start;
  final LocalDate end;
  final HolidayScope scope;
  final String? reason;

  /// Required (non-empty) for [HolidayScope.custom]; ignored otherwise.
  final Set<String> batchIds;

  @override
  bool operator ==(Object other) =>
      other is HolidayDraft &&
      other.start == start &&
      other.end == end &&
      other.scope == scope &&
      other.reason == reason &&
      setEq(other.batchIds, batchIds);

  @override
  int get hashCode =>
      Object.hash(start, end, scope, reason, Object.hashAllUnordered(batchIds));
}

/// Whether a holiday with [scope] (and [batchIds] for a custom scope) covers
/// [batch]: `all` = every kind, `batches` = batch and admission batches,
/// `tuitions` = private tuitions, `custom` = the listed ids.
bool holidayCovers(HolidayScope scope, Set<String> batchIds, Batch batch) =>
    switch (scope) {
      HolidayScope.all => true,
      HolidayScope.batches => batch.kind != BatchKind.tuition,
      HolidayScope.tuitions => batch.kind == BatchKind.tuition,
      HolidayScope.custom => batchIds.contains(batch.id),
    };
