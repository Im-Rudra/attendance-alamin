// Holiday closure (F28): the preview numbers and cancelRange / undoCancelRange
// counts. The holiday list and panel are in holiday_screen_test.dart.

import 'package:flutter_test/flutter_test.dart';

import 'package:attendance_alamin/core/time/date_range.dart';
import 'package:attendance_alamin/core/time/local_date.dart';
import 'package:attendance_alamin/domain/models/enums.dart';
import 'package:attendance_alamin/domain/schedule/schedule_models.dart';
import 'package:attendance_alamin/features/extras/controllers/holiday_logic.dart';

import '../../helpers/fixtures.dart';

// Sat 21 Nov (Physics) .. Wed 25 Nov: Sat, Sun (Chem), Mon, Tue (Chem), Wed.
const DateRange _week = DateRange(LocalDate(2026, 11, 21), LocalDate(2026, 11, 25));

void main() {
  group('holiday logic', () {
    test('preview counts classes and batches; restore mirrors cancel', () async {
      final SeededFakes f = seedFakes();
      List<BatchSchedule> schedules = await f.schedule.watchAllSchedules().first;

      final HolidayPreview cancel = previewCancel(schedules, _week);
      expect(cancel.classes, 5);
      expect(cancel.batches, 2);
      expect(previewRestore(schedules, _week).classes, 0);

      final int cancelled = await f.schedule.cancelRange(_week, note: 'ঈদের ছুটি');
      expect(cancelled, cancel.classes, reason: 'the preview is the number the action returns');
      expect(f.store.exceptions.where((e) => e.kind == ExceptionKind.cancel), hasLength(5));

      schedules = await f.schedule.watchAllSchedules().first;
      expect(previewCancel(schedules, _week).classes, 0, reason: 'already cancelled');
      expect(previewRestore(schedules, _week).classes, 5);
      expect(previewRestore(schedules, _week).batches, 2);

      final int restored = await f.schedule.undoCancelRange(_week);
      expect(restored, 5);
      expect(f.store.exceptions.where((e) => e.kind == ExceptionKind.cancel), isEmpty);
      schedules = await f.schedule.watchAllSchedules().first;
      expect(previewCancel(schedules, _week).classes, 5);
    });

    test('an empty or inverted range previews nothing', () async {
      final SeededFakes f = seedFakes();
      final List<BatchSchedule> schedules = await f.schedule.watchAllSchedules().first;
      const DateRange inverted = DateRange(LocalDate(2026, 11, 25), LocalDate(2026, 11, 21));
      expect(previewCancel(schedules, inverted).isEmpty, isTrue);
      expect(previewRestore(schedules, inverted).isEmpty, isTrue);
    });
  });
}
