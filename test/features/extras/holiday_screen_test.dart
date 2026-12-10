// Holidays (v1.1 item 5): the list (upcoming first, then past), the add / edit
// panel with each "Applies to" choice and the batch picker, edit re-applying,
// delete restoring only that holiday's classes (with undo) and the batch
// menu's "Holiday for this batch".

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import 'package:attendance_alamin/app/ds/ds.dart';
import 'package:attendance_alamin/core/ids/ids.dart';
import 'package:attendance_alamin/core/time/local_date.dart';
import 'package:attendance_alamin/data/repositories/place_providers.dart';
import 'package:attendance_alamin/domain/models/batch.dart';
import 'package:attendance_alamin/domain/models/enums.dart';
import 'package:attendance_alamin/domain/models/holiday.dart';
import 'package:attendance_alamin/domain/models/place.dart';
import 'package:attendance_alamin/domain/models/schedule.dart';
import 'package:attendance_alamin/domain/models/subject.dart';
import 'package:attendance_alamin/domain/schedule/occ_id.dart';
import 'package:attendance_alamin/features/batches/ui/batch_detail_screen.dart';
import 'package:attendance_alamin/features/extras/ui/holiday_screen.dart';
import 'package:attendance_alamin/l10n/generated/app_localizations.dart';

import '../../helpers/fakes/fake_places_repo.dart';
import '../../helpers/fixtures.dart';
import '../../helpers/pump_app.dart';

const String _tuition = 'bat-tuition-rahat';
const String _place2 = 'place-2';

/// Today is Sat 21 Nov 2026. Physics A meets Sat / Mon / Wed, Chem B Sun /
/// Tue, and the private tuition Saturdays.
SeededFakes _world({bool secondPlace = false}) {
  final SeededFakes f = seedFakes();
  f.store.batches.add(Batch(
    id: _tuition,
    subjectId: kNoSubjectId,
    name: 'রাহাতের টিউশন',
    billingType: BillingType.prepaid,
    createdOn: const LocalDate(2026, 1, 1),
    sortOrder: 2,
    kind: BatchKind.tuition,
    placeId: secondPlace ? _place2 : kDefaultPlaceId,
  ));
  f.store.slots.add(const Slot(id: 'slot-tui-sat', batchId: _tuition, weekday: 6, startMin: 1080, endMin: 1140));
  return f;
}

Future<void> _settle(WidgetTester tester, [int n = 8]) async {
  for (int i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Future<void> _tall(WidgetTester tester) async {
  tester.view.physicalSize = const Size(360, 1600);
  await tester.pump();
}

Future<void> _tap(WidgetTester tester, String key) async {
  final Finder f = find.byKey(ValueKey<String>(key));
  await tester.ensureVisible(f);
  await tester.pump();
  await tester.tap(f);
  await _settle(tester);
}

Text _preview(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(const ValueKey<String>('holiday-preview')));

bool _saveEnabled(WidgetTester tester) =>
    tester.widget<BhorButton>(find.byKey(const ValueKey<String>('holiday-save'))).onPressed != null;

HolidayDraft _draft(LocalDate from, LocalDate to,
        {HolidayScope scope = HolidayScope.all, String? reason, Set<String> ids = const <String>{}}) =>
    HolidayDraft(start: from, end: to, scope: scope, reason: reason, batchIds: ids);

const LocalDate _today = LocalDate(2026, 11, 21);

void main() {
  final AppLocalizations bn = lookupAppLocalizations(const Locale('bn'));

  testScreenMatrix(
    'holidays: empty list',
    () => const HolidayScreen(),
    overrides: () => seedFakes().overrides,
    verify: (WidgetTester tester) async {
      expect(find.byKey(const ValueKey<String>('holiday-add')), findsOneWidget);
    },
  );

  testScreenMatrix(
    'holidays: list with a long reason and a picked scope',
    () => const HolidayScreen(),
    overrides: () {
      final SeededFakes f = _world();
      f.store.holidays.addAll(const <Holiday>[
        Holiday(
          id: 'h-long',
          start: LocalDate(2026, 12, 20),
          end: LocalDate(2027, 1, 3),
          scope: HolidayScope.custom,
          reason: 'শীতকালীন ছুটি এবং বার্ষিক পরীক্ষার প্রস্তুতির জন্য সব ক্লাস বন্ধ',
          batchIds: <String>{kBatPhysA, kBatChemB, _tuition},
        ),
        Holiday(
          id: 'h-past',
          start: LocalDate(2026, 10, 1),
          end: LocalDate(2026, 10, 1),
          scope: HolidayScope.all,
        ),
      ]);
      return f.overrides;
    },
    verify: (WidgetTester tester) async {
      expect(find.byKey(const ValueKey<String>('holiday-h-long')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('holiday-h-past')), findsOneWidget);
    },
  );

  group('list', () {
    testWidgets('upcoming first, then past, with scope and cancelled count', (WidgetTester tester) async {
      final SeededFakes f = _world();
      // Past: Sat 7 Nov, tuitions only (one class). Upcoming: Sun 22 .. Mon 23 Nov.
      final String past = await f.holidays.create(_draft(const LocalDate(2026, 11, 7), const LocalDate(2026, 11, 7),
          scope: HolidayScope.tuitions, reason: 'পরীক্ষা'));
      final String up = await f.holidays.create(_draft(const LocalDate(2026, 11, 22), const LocalDate(2026, 11, 23),
          scope: HolidayScope.batches, reason: 'ঈদের ছুটি'));
      await pumpApp(tester, const HolidayScreen(), overrides: f.overrides);
      await _tall(tester);
      await _settle(tester);

      expect(find.text(bn.extraHolUpcoming), findsOneWidget);
      expect(find.text(bn.extraHolPast), findsOneWidget);
      expect(find.text('ঈদের ছুটি'), findsOneWidget);
      expect(find.text('পরীক্ষা'), findsOneWidget);
      final double upY = tester.getTopLeft(find.byKey(ValueKey<String>('holiday-$up'))).dy;
      final double pastY = tester.getTopLeft(find.byKey(ValueKey<String>('holiday-$past'))).dy;
      expect(upY, lessThan(pastY));
      // Sun Chem + Mon Physics.
      expect(find.textContaining(bn.extraHolCancelledCount('২')), findsOneWidget);
      expect(find.textContaining(bn.extraHolScopeBatches), findsOneWidget);
      expect(find.textContaining(bn.extraHolCancelledCount('১')), findsOneWidget);
      expect(find.textContaining(bn.extraHolScopeTuitions), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  group('add', () {
    Future<SeededFakes> open(WidgetTester tester, {List<Override> extra = const <Override>[], bool two = false}) async {
      final SeededFakes f = _world(secondPlace: two);
      await pumpApp(tester, const HolidayScreen(), overrides: <Override>[...f.overrides, ...extra]);
      await _tall(tester);
      await _tap(tester, 'holiday-add');
      return f;
    }

    testWidgets('Everything cancels every batch and tuition that meets', (WidgetTester tester) async {
      final SeededFakes f = await open(tester);
      // Today: Physics A and the tuition meet.
      expect(_preview(tester).data, bn.extraHolidayPreview('২', '২'));
      await tester.enterText(find.byKey(const ValueKey<String>('holiday-reason')), 'ঈদের ছুটি');
      await tester.pump();
      await _tap(tester, 'holiday-save');
      final List<Holiday> all = await f.holidays.getAll();
      expect(all, hasLength(1));
      expect(all.single.scope, HolidayScope.all);
      expect(all.single.reason, 'ঈদের ছুটি');
      expect(f.store.exceptions.where((ScheduleException e) => e.holidayId == all.single.id), hasLength(2));
      expect(find.text(bn.extraHolSaved('২')), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('All batches leaves private tuitions alone', (WidgetTester tester) async {
      final SeededFakes f = await open(tester);
      await _tap(tester, 'holiday-applies-batches');
      expect(_preview(tester).data, bn.extraHolidayPreview('১', '১'));
      await _tap(tester, 'holiday-save');
      final Holiday h = (await f.holidays.getAll()).single;
      expect(h.scope, HolidayScope.batches);
      final Iterable<ScheduleException> cancels = f.store.exceptions.where((ScheduleException e) => e.holidayId == h.id);
      expect(cancels.map((ScheduleException e) => e.batchId), <String>[kBatPhysA]);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('All private tuitions cancels only the tuition', (WidgetTester tester) async {
      final SeededFakes f = await open(tester);
      await _tap(tester, 'holiday-applies-tuitions');
      expect(_preview(tester).data, bn.extraHolidayPreview('১', '১'));
      await _tap(tester, 'holiday-save');
      final Holiday h = (await f.holidays.getAll()).single;
      expect(h.scope, HolidayScope.tuitions);
      expect(
        f.store.exceptions.where((ScheduleException e) => e.holidayId == h.id).map((ScheduleException e) => e.batchId),
        <String>[_tuition],
      );
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('Pick needs a choice, then saves exactly the ticked batches', (WidgetTester tester) async {
      final SeededFakes f = await open(tester);
      await _tap(tester, 'holiday-applies-pick');
      expect(find.byKey(const ValueKey<String>('holiday-pick')), findsOneWidget);
      expect(_saveEnabled(tester), isFalse);
      expect(_preview(tester).data, bn.extraHolPickNone);

      await _tap(tester, 'holiday-pick-$kBatChemB');
      // Chem does not meet today.
      expect(_preview(tester).data, bn.extraHolidayPreviewNone);
      await _tap(tester, 'holiday-pick-$kBatPhysA');
      expect(_preview(tester).data, bn.extraHolidayPreview('১', '১'));
      expect(_saveEnabled(tester), isTrue);

      await _tap(tester, 'holiday-save');
      final Holiday h = (await f.holidays.getAll()).single;
      expect(h.scope, HolidayScope.custom);
      expect(h.batchIds, <String>{kBatChemB, kBatPhysA});
      expect(
        f.store.exceptions.where((ScheduleException e) => e.holidayId == h.id).map((ScheduleException e) => e.batchId),
        <String>[kBatPhysA],
      );
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('Select all ticks the whole list', (WidgetTester tester) async {
      final SeededFakes f = await open(tester);
      await _tap(tester, 'holiday-applies-pick');
      await _tap(tester, 'holiday-group-all-0');
      expect(find.text(bn.extraHolSelectNone), findsOneWidget);
      await _tap(tester, 'holiday-save');
      expect((await f.holidays.getAll()).single.batchIds, <String>{kBatPhysA, kBatChemB, _tuition});
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('with two centres the list is grouped by centre, select all per group', (WidgetTester tester) async {
      final FakePlacesRepository places = FakePlacesRepository(places: <Place>[
        const Place(id: kDefaultPlaceId, name: 'আলামিন কোচিং', sortOrder: 0),
        const Place(id: _place2, name: 'নতুন সেন্টার', sortOrder: 1),
      ]);
      final SeededFakes f = await open(tester, two: true, extra: <Override>[placesRepositoryProvider.overrideWithValue(places)]);
      await _tap(tester, 'holiday-applies-pick');
      expect(find.text('আলামিন কোচিং'), findsOneWidget);
      expect(find.text('নতুন সেন্টার'), findsOneWidget);
      // Group 1 is the second centre: only the tuition.
      await _tap(tester, 'holiday-group-all-1');
      expect(tester.widget<BhorCheckbox>(find.byKey(const ValueKey<String>('holiday-pick-$_tuition'))).value, isTrue);
      expect(tester.widget<BhorCheckbox>(find.byKey(const ValueKey<String>('holiday-pick-$kBatPhysA'))).value, isFalse);
      await _tap(tester, 'holiday-save');
      expect((await f.holidays.getAll()).single.batchIds, <String>{_tuition});
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  group('edit and delete', () {
    testWidgets('editing the scope re-applies the holiday', (WidgetTester tester) async {
      final SeededFakes f = _world();
      final String id = await f.holidays.create(_draft(_today, _today, reason: 'ঈদ'));
      expect(f.store.exceptions.where((ScheduleException e) => e.holidayId == id), hasLength(2));
      await pumpApp(tester, const HolidayScreen(), overrides: f.overrides);
      await _tall(tester);
      await _settle(tester);

      await _tap(tester, 'holiday-$id');
      expect(find.text(bn.extraHolTitleEdit), findsWidgets);
      expect(tester.widget<BhorChip>(find.byKey(const ValueKey<String>('holiday-applies-everything'))).selected, isTrue);
      await _tap(tester, 'holiday-applies-tuitions');
      await _tap(tester, 'holiday-save');

      final Holiday h = (await f.holidays.getAll()).single;
      expect(h.id, id);
      expect(h.scope, HolidayScope.tuitions);
      expect(
        f.store.exceptions.where((ScheduleException e) => e.holidayId == id).map((ScheduleException e) => e.batchId),
        <String>[_tuition],
      );
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('delete restores only that holiday\'s classes, and Undo brings it back', (WidgetTester tester) async {
      final SeededFakes f = _world();
      // A class cancelled by hand (Tue 24 Nov, Chem) is not the holiday's.
      f.store.exceptions.add(ScheduleException(
        id: Ids.exceptionForOcc(OccId.regular(kSlotChemTue, const LocalDate(2026, 11, 24))),
        batchId: kBatChemB,
        kind: ExceptionKind.cancel,
        slotId: kSlotChemTue,
        originalDate: const LocalDate(2026, 11, 24),
        reason: CancelReason.teacher,
      ));
      final String id = await f.holidays.create(_draft(_today, const LocalDate(2026, 11, 23)));
      // Sat Physics + tuition, Sun Chem, Mon Physics, plus the hand cancel.
      expect(f.store.exceptions, hasLength(5));
      await pumpApp(tester, const HolidayScreen(), overrides: f.overrides);
      await _tall(tester);
      await _settle(tester);

      await _tap(tester, 'holiday-menu-$id');
      await _tap(tester, 'holiday-delete-$id');
      expect(find.text(bn.extraHolDeleteTitle), findsOneWidget);
      await tester.tap(find.descendant(
        of: find.byType(BhorDialog),
        matching: find.byWidgetPredicate((Widget w) => w is BhorButton && w.variant != BhorButtonVariant.secondary),
      ));
      await _settle(tester, 12);

      expect(await f.holidays.getAll(), isEmpty);
      expect(f.store.exceptions, hasLength(1));
      expect(f.store.exceptions.single.reason, CancelReason.teacher);
      expect(find.text(bn.extraHolDeleted('৪')), findsOneWidget);

      await tester.tap(find.text(bn.commonUndo));
      await _settle(tester, 12);
      final List<Holiday> back = await f.holidays.getAll();
      expect(back, hasLength(1));
      expect(back.single.start, _today);
      expect(back.single.end, const LocalDate(2026, 11, 23));
      expect(f.store.exceptions.where((ScheduleException e) => e.holidayId == back.single.id), hasLength(4));
      expect(f.store.exceptions.where((ScheduleException e) => e.reason == CancelReason.teacher), hasLength(1));
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  group('batch menu', () {
    testWidgets('Holiday for this batch opens the panel with that batch ticked', (WidgetTester tester) async {
      final SeededFakes f = _world();
      await pumpApp(tester, const BatchDetailScreen(batchId: kBatPhysA), overrides: f.overrides);
      await _tall(tester);
      await _settle(tester);

      await tester.tap(find.byWidgetPredicate(
        (Widget w) => w is BhorIconButton && w.semanticLabel == bn.commonMore,
      ));
      await _settle(tester);
      await tester.tap(find.text(bn.extraHolForBatch));
      await _settle(tester, 12);

      expect(tester.widget<BhorChip>(find.byKey(const ValueKey<String>('holiday-applies-pick'))).selected, isTrue);
      expect(tester.widget<BhorCheckbox>(find.byKey(const ValueKey<String>('holiday-pick-$kBatPhysA'))).value, isTrue);
      expect(tester.widget<BhorCheckbox>(find.byKey(const ValueKey<String>('holiday-pick-$kBatChemB'))).value, isFalse);

      await _tap(tester, 'holiday-save');
      final Holiday h = (await f.holidays.getAll()).single;
      expect(h.scope, HolidayScope.custom);
      expect(h.batchIds, <String>{kBatPhysA});
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });
}
