import 'package:attendance_alamin/domain/models/holiday.dart';

/// Stored holidays (schema v3, v1.1 feedback item 5).
///
/// A holiday cancels every regular class (and every rescheduled class whose
/// new date falls in it) of the live batches it covers ([Holiday.covers])
/// between its first and last day. Those cancels carry reason `holiday`, the
/// holiday's reason text and its id, so:
/// - [delete] restores exactly the classes it cancelled (a rescheduled class
///   goes back to its new time), never classes cancelled for another reason;
/// - [update] takes its own cancels back and applies the new range / scope
///   (a class the teacher restored by hand stays restored);
/// - classes that already have a cancel / reschedule of their own, extra
///   classes and classes with a saved roll call are left alone.
/// Batches created later inside a holiday, new weekly slots and un-archived
/// batches are covered too: the batches and schedule repositories call
/// `applyHolidaysToBatch` (data/repositories/drift/holiday_apply.dart) in the
/// same transaction. After a delete or update, the other holidays are applied
/// again, so an overlapping holiday keeps its classes cancelled.
///
/// Expected failures: `dateInvalid` (field `end`: end before start or longer
/// than [kMaxHolidayDays]), `NotFoundException` (unknown holiday or a custom
/// batch id that is not live), `ArgumentError` (custom scope without batches).
abstract interface class HolidaysRepository {
  /// Live holidays, latest first (start date desc, then created desc).
  Stream<List<Holiday>> watchAll();
  Future<List<Holiday>> getAll();
  Future<Holiday?> getById(String id);

  /// Stores the holiday and cancels its classes (one transaction). Returns
  /// the new id.
  Future<String> create(HolidayDraft draft);

  /// Replaces range, reason, scope and batches, then re-applies.
  Future<void> update(String id, HolidayDraft draft);

  /// Tombstones the holiday (and its batch list) and restores its classes.
  Future<void> delete(String id);

  /// How many classes [draft] would cancel now (the form's preview); for an
  /// edit pass [replacingId] so its own cancels count as free.
  Future<int> previewCount(HolidayDraft draft, {String? replacingId});

  /// Classes the holiday cancels right now (live cancels with its id).
  Future<int> cancelledCount(String id);
}

/// Longest holiday, in days (keeps one save bounded).
const int kMaxHolidayDays = 366;
