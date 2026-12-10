// Providers of the holiday list (Settings > Holidays).

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:attendance_alamin/app/providers/schedule_providers.dart';
import 'package:attendance_alamin/data/repositories/structure_providers.dart';
import 'package:attendance_alamin/domain/models/holiday.dart';

/// Stored holidays, latest first.
final holidaysProvider = StreamProvider<List<Holiday>>(
  (ref) => ref.watch(holidaysRepositoryProvider).watchAll(),
);

/// How many classes a holiday has cancelled right now. Recomputed when the
/// holidays or the schedules change (a new batch inside the range, an edit).
final holidayCancelledCountProvider = FutureProvider.family<int, String>((ref, id) async {
  ref.watch(holidaysProvider);
  ref.watch(schedulesProvider);
  return ref.read(holidaysRepositoryProvider).cancelledCount(id);
});
