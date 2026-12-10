// "Class held" (v1.1 feedback item 12): what the roll call of an admission
// batch shows instead of a student list. An admission batch has no students
// and no attendance; the teacher only says the class happened: the date and
// time, one big "Mark as held" (tap again to take it back), an optional
// note, and "Class didn't happen" with its reasons (item 2). A day without a
// scheduled class picks a time and adds the class when it is marked held.

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:attendance_alamin/app/ds/ds.dart';
import 'package:attendance_alamin/app/l10n/error_text.dart';
import 'package:attendance_alamin/app/l10n/l10n_x.dart';
import 'package:attendance_alamin/app/providers/core_providers.dart';
import 'package:attendance_alamin/app/providers/schedule_providers.dart';
import 'package:attendance_alamin/app/routes.dart';
import 'package:attendance_alamin/app/shell/stub_screen.dart';
import 'package:attendance_alamin/app/shell/templates/templates.dart';
import 'package:attendance_alamin/app/shell/window_class.dart';
import 'package:attendance_alamin/core/errors/error_codes.dart';
import 'package:attendance_alamin/core/time/local_date.dart';
import 'package:attendance_alamin/data/repositories/admission_repository.dart';
import 'package:attendance_alamin/data/repositories/attendance_repository.dart';
import 'package:attendance_alamin/data/repositories/people_providers.dart';
import 'package:attendance_alamin/data/repositories/schedule_repository.dart';
import 'package:attendance_alamin/data/repositories/structure_providers.dart';
import 'package:attendance_alamin/domain/models/enums.dart';
import 'package:attendance_alamin/domain/schedule/schedule_models.dart';
import 'package:attendance_alamin/features/attendance/controllers/roll_models.dart';
import 'package:attendance_alamin/features/attendance/widgets/roll_action_bar.dart';
import 'package:attendance_alamin/features/attendance/widgets/roll_header.dart';
import 'package:attendance_alamin/features/attendance/widgets/roll_skeleton.dart';
import 'package:attendance_alamin/features/classes/classes_entry.dart';

class AdmissionHeldView extends ConsumerStatefulWidget {
  const AdmissionHeldView({
    super.key,
    required this.batchId,
    required this.date,
    required this.occ,
    required this.choices,
    required this.onDate,
    required this.onPick,
    this.returnTo,
  });

  final String batchId;
  final LocalDate date;

  /// The class; null = no class that day (marking it held adds one).
  final String? occ;

  /// Every class of the batch on [date] (chips when 2+).
  final List<SessionChoice> choices;
  final ValueChanged<LocalDate> onDate;
  final ValueChanged<String> onPick;

  /// Where "Done" goes back to, if known.
  final String? returnTo;

  @override
  ConsumerState<AdmissionHeldView> createState() => _AdmissionHeldViewState();
}

class _AdmissionHeldViewState extends ConsumerState<AdmissionHeldView> {
  bool _busy = false;
  bool _leaving = false;

  /// Time of a class on a day without one (picked before marking it held).
  int? _start;
  int? _end;

  // ---- data ------------------------------------------------------------

  BatchSchedule? _schedule(List<BatchSchedule> all) {
    for (final BatchSchedule s in all) {
      if (s.batch.id == widget.batchId) return s;
    }
    return null;
  }

  /// The class as the repositories want it: from the day plan, else
  /// resolved, else rebuilt from its saved session.
  Future<Occurrence?> _occurrence(DayClass? dc, SessionSummary? held) async {
    final Occurrence? live = dc?.occurrence;
    if (live != null) return live;
    final String? occ = widget.occ;
    if (occ == null) return null;
    final OccurrenceInfo? info = await ref.read(scheduleRepositoryProvider).resolve(occ);
    if (info?.occurrence != null) return info!.occurrence;
    if (held == null) return null;
    final s = held.session;
    return Occurrence(
      occ: s.occ,
      batchId: s.batchId,
      date: s.date,
      startMin: s.startMin,
      endMin: s.endMin,
      kind: s.slotId != null ? OccurrenceKind.regular : OccurrenceKind.extra,
      slotId: s.slotId,
      exceptionId: s.exceptionId,
      originalDate: s.originalDate,
    );
  }

  // ---- actions ---------------------------------------------------------

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } on Object catch (e) {
      if (mounted) BhorToast.show(context, message: errorText(context.l10n, e), tone: BhorTone.danger);
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _markHeld(DayClass? dc, SessionSummary? held, int start, int end) => _run(() async {
        final l10n = context.l10n;
        final AdmissionRepository repo = ref.read(admissionRepositoryProvider);
        final String occ;
        if (widget.occ == null) {
          occ = await repo.markHeldAdHoc(batchId: widget.batchId, date: widget.date, startMin: start, endMin: end);
        } else {
          final Occurrence? o = await _occurrence(dc, held);
          if (o == null) throw StateError('class not found');
          await repo.markHeld(o);
          occ = o.occ;
        }
        if (!mounted) return;
        BhorToast.show(
          context,
          message: l10n.rollHeldSavedSnack,
          duration: const Duration(seconds: 8),
          actionLabel: l10n.commonUndo,
          onAction: () => unawaited(repo.unmarkHeld(occ).catchError((Object _) {})),
        );
        if (widget.occ == null) widget.onPick(occ);
      });

  Future<void> _unmark() => _run(() async {
        final String? occ = widget.occ;
        if (occ == null) return;
        await ref.read(admissionRepositoryProvider).unmarkHeld(occ);
        if (mounted) BhorToast.show(context, message: context.l10n.rollHeldUnmarkedSnack);
      });

  Future<void> _didntHappen(BuildContext anchor, bool held) async {
    final String? occ = widget.occ;
    if (occ == null || _busy) return;
    final CancelChoice? choice = await showCancelReasonMenu(context, anchor: anchor.mounted ? anchor : null);
    if (choice == null || !mounted) return;
    final ScheduleRepository scheduleRepo = ref.read(scheduleRepositoryProvider);
    final AttendanceRepository attendance = ref.read(attendanceRepositoryProvider);
    await _run(() async {
      final l10n = context.l10n;
      // A class that did not happen was not held either.
      if (held) await attendance.deleteSession(occ);
      await scheduleRepo.cancel(occ, reason: choice.reason, reasonText: choice.text);
      if (!mounted) return;
      BhorToast.show(
        context,
        message: l10n.clsCancelledSnack,
        duration: const Duration(seconds: 8),
        actionLabel: l10n.commonUndo,
        onAction: () => unawaited(scheduleRepo.restore(occ).catchError((Object _) {})),
      );
    });
  }

  Future<void> _undoCancel() => _run(() async {
        final String? occ = widget.occ;
        if (occ != null) await ref.read(scheduleRepositoryProvider).restore(occ);
      });

  Future<void> _pickTime({required bool start, required int startMin, required int endMin, BuildContext? anchor}) async {
    final int? m = await showBhorTimePicker(
      context,
      anchor: anchor,
      initial: start ? startMin : endMin,
      title: start ? context.l10n.rollAdHocStart : context.l10n.rollAdHocEnd,
    );
    if (m == null || !mounted) return;
    setState(() {
      if (start) {
        final int keep = endMin > startMin ? endMin - startMin : 60;
        _start = m;
        _end = (m + keep).clamp(m + 5, 1440).toInt();
      } else {
        _start = startMin;
        _end = m;
      }
    });
  }

  /// The note of a held class: a small form anchored to its button.
  Future<void> _editNote(BuildContext anchor, DayClass? dc, SessionSummary held) async {
    final String initial = held.session.note ?? '';
    final TextEditingController text = TextEditingController(text: initial);
    final ValueNotifier<bool> dirty = ValueNotifier<bool>(false);
    void sync() => dirty.value = text.text.trim() != initial.trim();
    text.addListener(sync);
    final String? value = await showBhorPanel<String>(
      context,
      kind: BhorPanelKind.picker,
      anchor: anchor.mounted ? anchor : null,
      title: context.l10n.rollNoteTitle,
      width: 380,
      dirty: dirty,
      builder: (BuildContext ctx) => RollNoteField(controller: text),
      footer: (BuildContext ctx) => ValueListenableBuilder<bool>(
        valueListenable: dirty,
        builder: (BuildContext bc, bool changed, Widget? _) => BhorButton(
          key: const ValueKey<String>('held-note-save'),
          label: ctx.l10n.commonSave,
          expand: true,
          onPressed: changed ? () => Navigator.of(ctx).pop(text.text) : null,
        ),
      ),
    );
    text.removeListener(sync);
    if (value == null || !mounted) return;
    await _run(() async {
      final Occurrence? o = await _occurrence(dc, held);
      if (o == null) return;
      final String trimmed = value.trim();
      await ref.read(attendanceRepositoryProvider).saveRollCall(
            occurrence: o,
            statuses: const <String, AttendanceStatus>{},
            note: trimmed.isEmpty ? null : trimmed,
          );
    });
  }

  // ---- leaving ---------------------------------------------------------

  void _close() {
    if (_leaving) return;
    _leaving = true;
    final GoRouter? router = GoRouter.maybeOf(context);
    if (router == null) {
      Navigator.of(context).maybePop();
    } else if (widget.returnTo != null) {
      router.go(widget.returnTo!);
    } else if (router.canPop()) {
      router.pop();
    } else {
      router.go(Routes.today);
    }
  }

  // ---- build -----------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final fmt = context.fmt;
    final BhorThemeData b = context.bhor;
    final List<BatchSchedule>? schedules = ref.watch(schedulesProvider).value;
    final DayPlan? plan = ref.watch(dayPlanProvider(widget.date)).value;
    final List<SessionSummary>? summaries =
        ref.watch(sessionSummariesProvider((from: widget.date, to: widget.date))).value;
    final BatchSchedule? bs = schedules == null ? null : _schedule(schedules);
    if (schedules != null && bs == null) {
      return StubScreen(
        name: l10n.shellTitleRollCall,
        icon: BhorIcons.rollCall,
        fullScreen: true,
        message: l10n.rollNotFound,
      );
    }
    if (bs == null || plan == null || summaries == null) {
      return StubScreen(
        name: l10n.shellTitleRollCall,
        icon: BhorIcons.rollCall,
        fullScreen: true,
        body: const RollSkeleton(),
      );
    }

    final String? occ = widget.occ;
    DayClass? dc;
    SessionSummary? held;
    if (occ != null) {
      for (final DayClass c in plan.classes) {
        if (c.occ == occ) dc = c;
      }
      for (final SessionSummary s in summaries) {
        if (s.session.occ == occ) held = s;
      }
    }
    final ({int start, int end}) common = commonSlotTimes(bs.slots);
    final int startMin = dc?.startMin ?? held?.session.startMin ?? _start ?? common.start;
    final int endMin = dc?.endMin ?? held?.session.endMin ?? _end ?? common.end;

    final LocalDate today = ref.watch(todayProvider);
    final bool future = widget.date.isAfter(today);
    final bool past = widget.date.isBefore(today);
    final bool archived = bs.batch.archived;
    final bool cancelled = dc?.cancelled ?? false;
    final SessionSummary? heldSession = cancelled ? null : held;
    final bool isHeld = heldSession != null;
    final bool adHoc = occ == null;
    final bool canAct = !archived && !future && !_busy && !(adHoc && endMin <= startMin);
    final bool canCancel =
        !archived && !cancelled && occ != null && (dc?.occurrence?.kind ?? OccurrenceKind.extra) != OccurrenceKind.extra;

    final WindowClass wc = WindowClass.of(context);
    final bool wide = wc.isWide;
    final String title =
        bs.subjectName.trim().isEmpty ? bs.batch.name : l10n.rollTitle(bs.subjectName, bs.batch.name);
    final Widget titleText = Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Flexible(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: b.type.title)),
        const SizedBox(width: BhorSpace.s8),
        BhorTag(
          key: const ValueKey<String>('held-admission-tag'),
          label: l10n.clsTagAdmission,
          tone: BhorTone.accent,
        ),
      ],
    );

    final Widget dateHeader = RollDateHeader(
      date: widget.date,
      startMin: startMin,
      endMin: endMin,
      canGoNext: past,
      onPrev: () => widget.onDate(widget.date.addDays(-1)),
      onNext: () => widget.onDate(widget.date.addDays(1)),
      choices: widget.choices,
      selectedOcc: occ,
      onPick: widget.onPick,
      start: wide,
      showChips: !wide,
    );

    final String cancelText = cancelledLabel(l10n, dc?.cancelReason, dc?.cancelReasonText);
    final Widget statusTag = cancelled
        ? BhorTag(label: cancelText, tone: BhorTone.danger, icon: BhorIcons.absent)
        : isHeld
            ? BhorTag(label: l10n.clsTagHeld, tone: BhorTone.ok, icon: BhorIcons.check)
            : BhorTag(label: l10n.rollHeldNotYet, tone: BhorTone.neutral, icon: BhorIcons.clock);

    final List<String> info = <String>[
      if (archived) l10n.rollBannerArchived,
      if (!future && past) l10n.rollBannerPast,
      if (adHoc && !archived && !future) l10n.rollHeldAdHocNote,
    ];

    Widget gap(Widget child) => Padding(padding: const EdgeInsets.only(top: BhorSpace.s12), child: child);

    final Widget toggle = BhorButton(
      key: const ValueKey<String>('held-toggle'),
      label: isHeld ? l10n.rollHeldUnmark : l10n.rollHeldMark,
      icon: isHeld ? BhorIcons.undo : BhorIcons.check,
      variant: isHeld ? BhorButtonVariant.secondary : BhorButtonVariant.primary,
      size: BhorButtonSize.lg,
      expand: true,
      loading: _busy,
      disabledReason: future
          ? errorTextForCode(l10n, ErrorCodes.rollCallFutureDate)
          : (adHoc && endMin <= startMin)
              ? l10n.rollReasonTime
              : null,
      onPressed: canAct ? () => unawaited(isHeld ? _unmark() : _markHeld(dc, held, startMin, endMin)) : null,
    );

    final Widget heldCard = BhorCard(
      key: const ValueKey<String>('held-card'),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              ExcludeSemantics(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: isHeld ? b.colors.okBg : b.colors.surface2,
                    shape: BoxShape.circle,
                  ),
                  child: SizedBox(
                    width: 44,
                    height: 44,
                    child: Icon(
                      isHeld ? BhorIcons.check : BhorIcons.clock,
                      color: isHeld ? b.colors.ok : b.colors.text2,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: BhorSpace.s12),
              Expanded(
                child: Semantics(
                  liveRegion: true,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(isHeld ? l10n.rollHeldDone : l10n.rollHeldNotYet, style: b.type.heading),
                      const SizedBox(height: BhorSpace.s4),
                      Text(l10n.rollHeldHint, style: b.type.meta),
                    ],
                  ),
                ),
              ),
            ],
          ),
          if (adHoc && !archived && !future) ...<Widget>[
            const SizedBox(height: BhorSpace.s12),
            AdHocTimeCard(
              startMin: startMin,
              endMin: endMin,
              enabled: !_busy,
              onStart: (BuildContext a) =>
                  unawaited(_pickTime(start: true, startMin: startMin, endMin: endMin, anchor: a)),
              onEnd: (BuildContext a) =>
                  unawaited(_pickTime(start: false, startMin: startMin, endMin: endMin, anchor: a)),
            ),
          ],
          const SizedBox(height: BhorSpace.s16),
          toggle,
          if (heldSession != null) ...<Widget>[
            const SizedBox(height: BhorSpace.s12),
            if ((heldSession.session.note ?? '').isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: BhorSpace.s4),
                child: Text(l10n.rollNoteLabel(heldSession.session.note ?? ''), style: b.type.body),
              ),
            if (!archived)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: Builder(
                  builder: (BuildContext nc) => BhorButton(
                    key: const ValueKey<String>('held-note'),
                    label: (heldSession.session.note ?? '').isEmpty ? l10n.rollHeldAddNote : l10n.rollHeldEditNote,
                    icon: BhorIcons.notes,
                    variant: BhorButtonVariant.ghost,
                    size: BhorButtonSize.sm,
                    onPressed: _busy ? null : () => unawaited(_editNote(nc, dc, heldSession)),
                  ),
                ),
              ),
          ],
          if (canCancel) ...<Widget>[
            const SizedBox(height: BhorSpace.s4),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Builder(
                builder: (BuildContext ac) => BhorButton(
                  key: const ValueKey<String>('held-didnt-happen'),
                  label: l10n.clsDidntHappen,
                  icon: BhorIcons.holiday,
                  trailingIcon: BhorIcons.chevronDown,
                  variant: BhorButtonVariant.ghost,
                  size: BhorButtonSize.sm,
                  onPressed: _busy ? null : () => unawaited(_didntHappen(ac, isHeld)),
                ),
              ),
            ),
          ],
        ],
      ),
    );

    final List<Widget> body = <Widget>[
      if (!wide) dateHeader else if (widget.choices.length > 1)
        RollSessionChips(choices: widget.choices, selectedOcc: occ, onPick: widget.onPick, start: true),
      if (future)
        gap(RollBanner(icon: BhorIcons.holiday, text: l10n.rollBannerFuture, tone: RollBannerTone.warning)),
      if (info.isNotEmpty) gap(RollNotice(lines: info)),
      if (cancelled)
        gap(RollCancelledCard(
          label: cancelText,
          note: l10n.rollHeldCancelledNote,
          onUndo: (archived || _busy) ? null : () => unawaited(_undoCancel()),
        ))
      else
        gap(heldCard),
    ];

    final Widget done = BhorButton(
      key: const ValueKey<String>('held-done'),
      label: l10n.rollDone,
      onPressed: _close,
      size: wide ? BhorButtonSize.md : BhorButtonSize.lg,
      expand: !wide,
    );

    if (wide) {
      return BhorFocusPage(
        title: title,
        titleWidget: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Semantics(header: true, child: titleText),
            dateHeader,
          ],
        ),
        onBack: _close,
        summary: statusTag,
        primary: done,
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: body,
        ),
      );
    }
    return BhorScaffold(
      header: BhorHeader(
        divider: true,
        leading: BhorIconButton(
          semanticLabel: l10n.commonClose,
          icon: BhorIcons.back,
          variant: BhorButtonVariant.secondary,
          size: BhorButtonSize.sm,
          color: b.colors.text,
          onPressed: _close,
        ),
        titleWidget: Semantics(
          header: true,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[titleText, Text(fmt.timeRange(startMin, endMin), style: b.type.caption)],
          ),
        ),
      ),
      body: Column(
        children: <Widget>[
          Expanded(
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(wc.gutter, BhorSpace.s4, wc.gutter, wc.gutter),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: body),
            ),
          ),
          RollPhoneBar(primary: done),
        ],
      ),
    );
  }
}
