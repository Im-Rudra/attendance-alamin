// Record several days in a row (feedback v1.1 item 3): Save keeps the roll
// call open, "Next class" / "Save & next class" jump to the batch's next class
// day, "Previous unmarked class" jumps back, Done closes, and the keys.

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:attendance_alamin/app/ds/ds.dart';
import 'package:attendance_alamin/core/format/lang.dart';
import 'package:attendance_alamin/core/time/local_date.dart';
import 'package:attendance_alamin/domain/models/schedule.dart';
import 'package:attendance_alamin/domain/schedule/schedule_models.dart';
import 'package:attendance_alamin/features/attendance/controllers/roll_next_class.dart';
import 'package:attendance_alamin/features/attendance/ui/roll_call_screen.dart';
import 'package:attendance_alamin/features/attendance/widgets/roll_editor.dart';

import '../../helpers/fixtures.dart';
import '../../helpers/pump_app.dart';

const Key _next = ValueKey<String>('roll-next');
const Key _done = ValueKey<String>('roll-done');
const Key _save = ValueKey<String>('roll-save');
const Key _prev = ValueKey<String>('roll-prev-unmarked');

Future<void> _open(
  WidgetTester tester,
  Widget screen,
  SeededFakes f, {
  TestViewport viewport = TestViewport.phone,
  Lang lang = Lang.en,
}) async {
  await pumpApp(tester, screen, lang: lang, viewport: viewport, overrides: f.overrides);
  await tester.pumpAndSettle();
}

/// The saved-snackbar sits above the bar until it times out.
Future<void> _waitToast(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 9));
  await tester.pumpAndSettle();
}

LocalDate _shown(WidgetTester tester) => tester.widget<RollEditor>(find.byType(RollEditor)).date;

BatchSchedule _physics() => BatchSchedule(
      batch: kBatches.firstWhere((b) => b.id == kBatPhysA),
      subjectName: 'Physics',
      slots: <Slot>[
        for (final Slot s in kSlots)
          if (s.batchId == kBatPhysA) s,
      ],
    );

void main() {
  group('nextClassDay', () {
    test('the next scheduled class day (Sat -> Mon)', () {
      expect(
        nextClassDay(schedule: _physics(), date: const LocalDate(2026, 11, 14), today: kToday),
        const LocalDate(2026, 11, 16),
      );
    });

    test('capped at today', () {
      expect(
        nextClassDay(schedule: _physics(), date: const LocalDate(2026, 11, 20), today: kToday),
        kToday,
      );
    });

    test('no class until today: the next calendar day', () {
      expect(
        nextClassDay(schedule: _physics(), date: const LocalDate(2026, 11, 18), today: const LocalDate(2026, 11, 20)),
        const LocalDate(2026, 11, 19),
      );
    });

    test('none on or after today', () {
      expect(nextClassDay(schedule: _physics(), date: kToday, today: kToday), isNull);
      expect(nextClassDay(schedule: _physics(), date: const LocalDate(2026, 11, 25), today: kToday), isNull);
    });
  });

  group('previousUnmarkedDay', () {
    test('the latest earlier class without a roll call', () {
      expect(
        previousUnmarkedDay(
          schedule: _physics(),
          date: const LocalDate(2026, 11, 18),
          today: kToday,
          markedOccs: <String>{physOcc('2026-11-16'), physOcc('2026-11-14')},
        ),
        const LocalDate(2026, 11, 11),
      );
    });

    test('nothing when every earlier class in the window is marked', () {
      final Set<String> all = <String>{};
      for (LocalDate d = const LocalDate(2026, 9, 1); d.isBefore(kToday); d = d.addDays(1)) {
        if (<int>{1, 3, 6}.contains(d.isoWeekday)) all.add(physOcc(d.toIso()));
      }
      expect(
        previousUnmarkedDay(
          schedule: _physics(),
          date: const LocalDate(2026, 11, 14),
          today: kToday,
          markedOccs: all,
        ),
        isNull,
      );
    });

    test('only the last 60 days count', () {
      // 2026-09-23 is the oldest Wednesday inside the window of 2026-11-21.
      expect(
        previousUnmarkedDay(
          schedule: _physics(),
          date: const LocalDate(2026, 9, 24),
          today: kToday,
          markedOccs: const <String>{},
        ),
        const LocalDate(2026, 9, 23),
      );
      expect(
        previousUnmarkedDay(
          schedule: _physics(),
          date: const LocalDate(2026, 9, 23),
          today: kToday,
          markedOccs: const <String>{},
        ),
        isNull,
      );
    });
  });

  testWidgets('Save keeps you on the page: Saved check, Next class and Done in the bar', (WidgetTester tester) async {
    final SeededFakes f = seedFakes(withAttendance: false);
    await _open(tester, RollCallScreen(occ: physOcc('2026-11-18')), f);

    // Before saving: Save, with "Save & next class" beside it.
    expect(find.byKey(_save), findsOneWidget);
    expect(find.text('Save & next class'), findsOneWidget);
    expect(find.byKey(_done), findsNothing);

    await tester.tap(find.byKey(_save));
    await tester.pumpAndSettle();
    expect(f.attendance.sessions, hasLength(1));
    expect(find.byType(RollEditor), findsOneWidget);
    expect(_shown(tester), const LocalDate(2026, 11, 18));
    expect(find.text('Attendance saved'), findsOneWidget);
    expect(find.text('Saved'), findsOneWidget);
    await _waitToast(tester);
    expect(find.byKey(_next), findsOneWidget);
    expect(find.text('Next class'), findsOneWidget);
    expect(find.byKey(_done), findsOneWidget);
    expect(find.byKey(_save), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Next class after saving opens the batch next class day', (WidgetTester tester) async {
    final SeededFakes f = seedFakes(withAttendance: false);
    await _open(tester, RollCallScreen(occ: physOcc('2026-11-16')), f);
    await tester.tap(find.byKey(_save));
    await tester.pumpAndSettle();
    await _waitToast(tester);

    await tester.tap(find.byKey(_next));
    await tester.pumpAndSettle();
    expect(_shown(tester), const LocalDate(2026, 11, 18));
    expect(f.attendance.sessions, hasLength(1));
    // The new day is a fresh, unsaved roll call.
    expect(find.byKey(_save), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Save & next class saves, then moves on', (WidgetTester tester) async {
    final SeededFakes f = seedFakes(withAttendance: false);
    await _open(tester, RollCallScreen(occ: physOcc('2026-11-16')), f);
    await tester.tap(find.text('রহিম উদ্দিন'));
    await tester.pump();
    await tester.tap(find.byKey(_next));
    await tester.pumpAndSettle();
    expect(f.attendance.sessions, hasLength(1));
    expect(f.attendance.sessions.single.occ, physOcc('2026-11-16'));
    expect(_shown(tester), const LocalDate(2026, 11, 18));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('on today Next class is disabled and Done is the main button', (WidgetTester tester) async {
    final SeededFakes f = seedFakes(withAttendance: false);
    await _open(tester, RollCallScreen(occ: physOcc('2026-11-21')), f, viewport: TestViewport.desktop);

    BhorButton next() => tester.widget<BhorButton>(find.byKey(_next));
    expect(next().onPressed, isNull);
    expect(next().disabledReason, 'This is the latest day — no later class to take yet');

    await tester.tap(find.byKey(_save));
    await tester.pumpAndSettle();
    await _waitToast(tester);
    expect(next().onPressed, isNull);
    expect(tester.widget<BhorButton>(find.byKey(_done)).variant, BhorButtonVariant.primary);
    expect(find.text('Saved'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a link jumps to the previous class without attendance', (WidgetTester tester) async {
    final SeededFakes f = seedFakes();
    // Nov 7-18 are marked; the latest unmarked class before Nov 18 is Nov 4.
    await _open(tester, RollCallScreen(occ: physOcc('2026-11-18')), f);
    expect(find.byKey(_prev), findsOneWidget);
    expect(find.textContaining('Previous unmarked class'), findsOneWidget);
    await tester.tap(find.byKey(_prev));
    await tester.pumpAndSettle();
    expect(_shown(tester), const LocalDate(2026, 11, 4));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('no link when no earlier class falls inside the window', (WidgetTester tester) async {
    final SeededFakes f = seedFakes();
    await _open(tester, RollCallScreen(occ: physOcc('2026-09-23')), f);
    expect(find.byKey(_prev), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Done closes the roll call (back to where the teacher came from)', (WidgetTester tester) async {
    final SeededFakes f = seedFakes(withAttendance: false);
    final String occ = physOcc('2026-11-16');
    final GoRouter router = GoRouter(
      initialLocation: '/rollcall',
      routes: <RouteBase>[
        GoRoute(path: '/today', builder: (_, __) => const BhorScaffold(body: Text('TODAY-PAGE'))),
        GoRoute(path: '/rollcall', builder: (_, __) => RollCallScreen(occ: occ, returnTo: '/today')),
      ],
    );
    addTearDown(router.dispose);
    await _open(tester, Router.withConfig(config: router), f);
    await tester.tap(find.byKey(_save));
    await tester.pumpAndSettle();
    await _waitToast(tester);
    expect(find.text('TODAY-PAGE'), findsNothing);
    await tester.tap(find.byKey(_done));
    await tester.pumpAndSettle();
    expect(find.text('TODAY-PAGE'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Ctrl+S saves and stays; Ctrl+Enter saves and goes to the next class', (WidgetTester tester) async {
    final SeededFakes f = seedFakes(withAttendance: false);
    await _open(tester, RollCallScreen(occ: physOcc('2026-11-16')), f, viewport: TestViewport.desktop);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(f.attendance.sessions, hasLength(1));
    expect(_shown(tester), const LocalDate(2026, 11, 16));
    await _waitToast(tester);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(_shown(tester), const LocalDate(2026, 11, 18));
    expect(f.attendance.sessions, hasLength(1));

    // Alt+right: the plain next day (exists since the first version).
    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await tester.pumpAndSettle();
    expect(_shown(tester), const LocalDate(2026, 11, 19));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('the shortcuts popover lists Ctrl+S (stay) and Ctrl+Enter (save and next)', (WidgetTester tester) async {
    final SeededFakes f = seedFakes(withAttendance: false);
    await _open(tester, RollCallScreen(occ: physOcc('2026-11-16')), f, viewport: TestViewport.desktop);
    await tester.tap(find.byWidgetPredicate(
      (Widget w) => w is BhorIconButton && w.semanticLabel == 'Keyboard shortcuts',
    ));
    await tester.pumpAndSettle();
    expect(find.text('Ctrl+S — save (stay here), Ctrl+Z — undo'), findsOneWidget);
    expect(find.text('Ctrl+Enter — save and go to the next class'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Bangla: the bar shows both actions without errors', (WidgetTester tester) async {
    final SeededFakes f = seedFakes(withAttendance: false);
    await _open(tester, RollCallScreen(occ: physOcc('2026-11-16')), f,
        viewport: TestViewport.desktop, lang: Lang.bn);
    expect(find.text('সেভ করে পরের ক্লাসে'), findsOneWidget);
    await tester.tap(find.byKey(_save));
    await tester.pumpAndSettle();
    await _waitToast(tester);
    expect(find.text('পরের ক্লাস'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
