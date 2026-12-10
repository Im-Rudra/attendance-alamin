// Per-date actions of one class (UX 2g): "Only {date}" with change time,
// "Class didn't happen" (v1.1 item 2: cancelled by students / by me / other
// reason, with the undo snackbar + guardians' notice), roll call (or "class
// held" for an admission batch), the make-up label and restore.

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
import 'package:attendance_alamin/app/services/share_service.dart';
import 'package:attendance_alamin/app/widgets/state_pill.dart' show ClassState;
import 'package:attendance_alamin/core/errors/error_codes.dart';
import 'package:attendance_alamin/core/settings/setting_keys.dart';
import 'package:attendance_alamin/data/repositories/attendance_repository.dart';
import 'package:attendance_alamin/data/repositories/people_providers.dart';
import 'package:attendance_alamin/data/repositories/schedule_repository.dart';
import 'package:attendance_alamin/data/repositories/settings_providers.dart';
import 'package:attendance_alamin/data/repositories/structure_providers.dart';
import 'package:attendance_alamin/domain/models/enums.dart';
import 'package:attendance_alamin/domain/schedule/schedule_models.dart';
import 'package:attendance_alamin/features/batches/widgets/batch_format.dart';
import 'package:attendance_alamin/features/classes/controllers/cancel_reason.dart';
import 'package:attendance_alamin/features/classes/controllers/class_controller.dart';
import 'package:attendance_alamin/features/classes/widgets/cancel_reason_menu.dart';
import 'package:attendance_alamin/features/classes/widgets/reschedule_sheet.dart';
import 'package:attendance_alamin/features/classes/widgets/sheet_frame.dart';
import 'package:attendance_alamin/l10n/generated/app_localizations.dart';

/// Opens the actions of [occ]; carries out what the sheet asks for afterwards
/// (reschedule sheet, roll call, the undo snackbar of a cancel).
Future<void> showClassActionsSheet(BuildContext context,
    {required String occ, String? returnTo, BuildContext? anchor}) async {
  final ProviderContainer container = ProviderScope.containerOf(context);
  final AppLocalizations l10n = context.l10n;
  // Start resolving the class now so the popover opens with its content (G10).
  final ProviderSubscription<AsyncValue<OccurrenceInfo?>> warm =
      container.listen<AsyncValue<OccurrenceInfo?>>(occInfoProvider(occ), (_, _) {});
  final ClassSheetResult? result = await showClassSheet<ClassSheetResult>(
    context,
    (BuildContext ctx) => ClassActionsSheet(occ: occ),
    kind: BhorPanelKind.list,
    anchor: anchor,
    width: 440,
  );
  warm.close();
  if (result == null || !context.mounted) return;
  switch (result) {
    case RescheduleRequested():
      await showRescheduleSheet(context, occ: occ);
    case RollCallRequested():
      GoRouter.maybeOf(context)?.push<void>(Routes.rollCall(occ), extra: returnTo);
    case final CancelDone done:
      if (!BhorToast.canShowIn(context)) return;
      _showCancelToast(
        context: context,
        repo: container.read(scheduleRepositoryProvider),
        l10n: l10n,
        done: done,
      );
  }
}

void _showCancelToast({
  required BuildContext context,
  required ScheduleRepository repo,
  required AppLocalizations l10n,
  required CancelDone done,
}) {
  final String? notice = done.guardianMessage;
  final String text = done.removedExtra ? l10n.clsExtraRemovedSnack : l10n.clsCancelledSnack;

  Future<void> undo() async {
    String message = l10n.clsRestoredSnack;
    try {
      await repo.restore(done.occ);
    } catch (e) {
      message = errorText(l10n, e);
    }
    if (context.mounted) BhorToast.show(context, message: message);
  }

  if (notice == null) {
    BhorToast.show(
      context,
      message: text,
      duration: const Duration(seconds: 8),
      actionLabel: l10n.commonUndo,
      onAction: () => unawaited(undo()),
    );
    return;
  }
  BhorToast.show(
    context,
    message: text,
    duration: const Duration(seconds: 8),
    actions: <BhorToastAction>[
      BhorToastAction(
        label: l10n.clsNotifyGuardians,
        onPressed: () {
          if (context.mounted) ShareService.shareText(context, notice);
        },
      ),
      BhorToastAction(label: l10n.commonUndo, onPressed: () => unawaited(undo())),
    ],
  );
}

/// The sheet body (public so the screen matrix can render it directly).
class ClassActionsSheet extends ConsumerStatefulWidget {
  const ClassActionsSheet({super.key, required this.occ});

  final String occ;

  @override
  ConsumerState<ClassActionsSheet> createState() => _ClassActionsSheetState();
}

class _ClassActionsSheetState extends ConsumerState<ClassActionsSheet> {
  bool _busy = false;
  String? _error;
  SlotCheckResult? _restoreClash;

  /// "Class didn't happen" is open: its reasons show under it.
  bool _reasonsOpen = false;

  /// "Other reason…" is open: its text field shows under it.
  bool _otherOpen = false;
  final TextEditingController _otherText = TextEditingController();

  @override
  void dispose() {
    _otherText.dispose();
    super.dispose();
  }

  Future<void> _setExtraType(ExtraType type) async {
    final AppLocalizations l10n = context.l10n;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(scheduleRepositoryProvider).setExtraType(widget.occ, type);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = errorText(l10n, e);
      });
      return;
    }
    if (mounted) setState(() => _busy = false);
  }

  /// Cancels the class with [choice] (null for an extra class, which is
  /// removed). A cancelled class records no attendance, so a saved roll call
  /// (or an admission class marked held) of it is removed first.
  Future<void> _cancel(OccurrenceInfo info, [CancelChoice? choice]) async {
    final AppLocalizations l10n = context.l10n;
    final fmt = context.fmt;
    final ScheduleRepository repo = ref.read(scheduleRepositoryProvider);
    final today = ref.read(todayProvider);
    final List<BatchSchedule> schedules = ref.read(schedulesProvider).value ?? const <BatchSchedule>[];
    final bool isExtra = info.occurrence!.kind == OccurrenceKind.extra;
    setState(() {
      _busy = true;
      _error = null;
    });
    String? message;
    if (!isExtra) {
      String center = '';
      try {
        center = await ref.read(settingsRepositoryProvider).get(SettingKeys.centerName);
      } catch (_) {
        center = '';
      }
      message = buildCancelMessage(
        l10n: l10n,
        fmt: fmt,
        info: info,
        today: today,
        schedules: schedules,
        center: center,
      );
    }
    try {
      if (!isExtra) {
        final AttendanceRepository attendance = ref.read(attendanceRepositoryProvider);
        if (await attendance.getSession(widget.occ) != null) {
          await attendance.deleteSession(widget.occ);
        }
      }
      await repo.cancel(widget.occ, reason: choice?.reason, reasonText: choice?.text);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = errorText(l10n, e);
      });
      return;
    }
    if (!mounted) return;
    Navigator.of(context).pop(CancelDone(occ: widget.occ, removedExtra: isExtra, guardianMessage: message));
  }

  Future<void> _cancelOther(OccurrenceInfo info) async {
    final String words = _otherText.text.trim();
    if (words.isEmpty || _busy) return;
    await _cancel(info, CancelChoice(CancelReason.other, words));
  }

  Future<void> _restore() async {
    final AppLocalizations l10n = context.l10n;
    final ScheduleRepository repo = ref.read(scheduleRepositoryProvider);
    setState(() {
      _busy = true;
      _error = null;
      _restoreClash = null;
    });
    try {
      await repo.restore(widget.occ);
    } on ScheduleClashException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _restoreClash = e.result;
      });
      return;
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = errorText(l10n, e);
      });
      return;
    }
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final fmt = context.fmt;
    final BhorThemeData b = context.bhor;
    final AsyncValue<OccurrenceInfo?> async = ref.watch(occInfoProvider(widget.occ));

    if (async.hasError) {
      return SheetFrame(title: l10n.clsRescheduleTitle, child: Text(errorText(l10n, async.error!)));
    }
    if (!async.hasValue) {
      return const SizedBox(height: 160, child: Center(child: BhorSpinner(size: 28)));
    }
    final OccurrenceInfo? info = async.value;
    final Occurrence? o = info?.occurrence;
    if (info == null || o == null) {
      return SheetFrame(
        title: l10n.clsRescheduleTitle,
        child: Text(errorTextForCode(l10n, ErrorCodes.notFound)),
      );
    }

    final bool cancelled = info.cancelled;
    final bool moved = o.kind == OccurrenceKind.rescheduled;
    final bool extra = o.kind == OccurrenceKind.extra;
    final bool future = o.date.isAfter(ref.watch(todayProvider));

    // How many classes of this batch fall on that date (cancelled ones too):
    // with 2+ the title names the time, so the sessions are never confused.
    final DayPlan? plan = ref.watch(dayPlanProvider(o.date)).value;
    int sameBatch = 1;
    if (plan != null) {
      sameBatch = plan.classes.where((DayClass c) => c.batch.id == info.batch.id).length;
    }
    final String dateText = fmt.weekdayDate(o.date);
    final String title = sameBatch >= 2
        ? l10n.clsSheetTitleAt(dateText, fmt.time(o.startMin))
        : l10n.clsSheetTitle(dateText);

    ClassState? state;
    if (cancelled) {
      state = ClassState.cancelled;
    } else if (moved) {
      state = ClassState.moved;
    } else if (extra) {
      state = ClassState.extra;
    }
    final bool admission = info.batch.isAdmission;
    final bool makeup = extra && o.isMakeup;
    final bool hasSession = (plan?.classes ?? const <DayClass>[])
        .any((DayClass c) => c.occ == widget.occ && c.taken);

    final List<Widget> actions = <Widget>[
      if (!cancelled)
        _ActionTile(
          icon: BhorIcons.clock,
          label: l10n.clsActionReschedule,
          onTap: _busy ? null : () => Navigator.of(context).pop(const RescheduleRequested()),
        ),
      if (!cancelled && extra)
        _ActionTile(
          key: const ValueKey<String>('class-action-extra-type'),
          icon: makeup ? BhorIcons.add : BhorIcons.refresh,
          label: makeup ? l10n.clsActionMakeExtra : l10n.clsActionMakeMakeup,
          onTap: _busy ? null : () => _setExtraType(makeup ? ExtraType.extra : ExtraType.makeup),
        ),
      if (!cancelled && extra)
        _ActionTile(
          icon: BhorIcons.delete,
          label: l10n.clsActionRemoveExtra,
          destructive: true,
          onTap: _busy ? null : () => _cancel(info),
        ),
      if (!cancelled && !extra) ...<Widget>[
        _ActionTile(
          key: const ValueKey<String>('class-action-didnt-happen'),
          icon: BhorIcons.holiday,
          label: l10n.clsDidntHappen,
          destructive: true,
          trailing: _reasonsOpen ? BhorIcons.chevronUp : BhorIcons.chevronDown,
          expanded: _reasonsOpen,
          onTap: _busy
              ? null
              : () => setState(() {
                    _reasonsOpen = !_reasonsOpen;
                    _otherOpen = false;
                  }),
        ),
        if (_reasonsOpen)
          Padding(
            padding: const EdgeInsetsDirectional.only(start: BhorSpace.s24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                if (hasSession)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(BhorSpace.s8, 0, BhorSpace.s8, BhorSpace.s4),
                    child: Text(
                      admission ? l10n.clsCancelRemovesHeld : l10n.clsCancelRemovesAttendance,
                      style: b.type.meta,
                    ),
                  ),
                _ActionTile(
                  key: const ValueKey<String>('cancel-reason-students'),
                  icon: BhorIcons.students,
                  label: l10n.clsReasonStudents,
                  compact: true,
                  onTap: _busy ? null : () => _cancel(info, const CancelChoice(CancelReason.students)),
                ),
                _ActionTile(
                  key: const ValueKey<String>('cancel-reason-teacher'),
                  icon: BhorIcons.user,
                  label: l10n.clsReasonTeacher,
                  compact: true,
                  onTap: _busy ? null : () => _cancel(info, const CancelChoice(CancelReason.teacher)),
                ),
                _ActionTile(
                  key: const ValueKey<String>('cancel-reason-other'),
                  icon: BhorIcons.edit,
                  label: l10n.clsReasonOther,
                  compact: true,
                  onTap: _busy ? null : () => setState(() => _otherOpen = !_otherOpen),
                ),
                if (_otherOpen) ...<Widget>[
                  OtherReasonField(controller: _otherText, onSubmit: () => _cancelOther(info)),
                  const SizedBox(height: BhorSpace.s8),
                  ValueListenableBuilder<TextEditingValue>(
                    valueListenable: _otherText,
                    builder: (BuildContext bc, TextEditingValue v, Widget? _) => BhorButton(
                      key: const ValueKey<String>('cancel-reason-other-save'),
                      label: l10n.clsReasonOtherSave,
                      expand: true,
                      onPressed: (_busy || v.text.trim().isEmpty) ? null : () => _cancelOther(info),
                    ),
                  ),
                  const SizedBox(height: BhorSpace.s8),
                ],
              ],
            ),
          ),
      ],
      // Product 3.6: no roll call for a future date (QA-15); the tile stays
      // visible, disabled, with the reason.
      if (!cancelled && future)
        _ActionTile(
          icon: admission ? BhorIcons.check : BhorIcons.rollCall,
          label: admission ? l10n.clsActionMarkHeld : l10n.clsActionRollCall,
          reason: errorTextForCode(l10n, ErrorCodes.rollCallFutureDate),
          onTap: null,
        ),
      if (!cancelled && !future)
        _ActionTile(
          icon: admission ? BhorIcons.check : BhorIcons.rollCall,
          label: admission ? l10n.clsActionMarkHeld : l10n.clsActionRollCall,
          onTap: _busy ? null : () => Navigator.of(context).pop(const RollCallRequested()),
        ),
      if (cancelled)
        _ActionTile(
          icon: BhorIcons.undo,
          label: l10n.clsActionRestoreCancelled,
          onTap: _busy ? null : _restore,
        ),
      if (moved && !cancelled)
        _ActionTile(
          icon: BhorIcons.clock,
          label: l10n.clsActionRestoreMoved,
          onTap: _busy ? null : _restore,
        ),
    ];

    return SheetFrame(
      title: title,
      subtitle: batchLabel(l10n, info.subjectName, info.batch.name),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Wrap(
            spacing: BhorSpace.s12,
            runSpacing: BhorSpace.s8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              Text(fmt.timeRange(o.startMin, o.endMin), style: b.type.heading),
              if (admission) BhorTag(label: l10n.clsTagAdmission, tone: BhorTone.accent),
              if (cancelled)
                BhorTag(
                  key: const ValueKey<String>('class-cancelled-tag'),
                  label: cancelledLabel(l10n, info.cancelReason, info.cancelReasonText),
                  tone: BhorTone.danger,
                  icon: BhorIcons.absent,
                )
              else if (makeup)
                BhorTag(label: l10n.clsTagMakeup, tone: BhorTone.neutral, icon: BhorIcons.add)
              else if (state != null)
                _classStateTag(context, state),
              if (admission && !cancelled && hasSession)
                BhorTag(label: l10n.clsTagHeld, tone: BhorTone.ok, icon: BhorIcons.check),
              if (moved && o.originalStartMin != null)
                Text(l10n.clsMovedFrom(fmt.time(o.originalStartMin!)), style: b.type.meta),
            ],
          ),
          const SizedBox(height: BhorSpace.s12),
          if (_restoreClash != null) ...<Widget>[
            BhorClashCard(
              lines: <String>[
                for (final ClashGroup g in _restoreClash!.groups.take(3))
                  clashLine(
                    l10n: l10n,
                    fmt: fmt,
                    group: g,
                    byBatch: <String, BatchSchedule>{
                      for (final BatchSchedule s
                          in ref.watch(schedulesProvider).value ?? const <BatchSchedule>[])
                        s.batch.id: s,
                    },
                  ),
              ],
            ),
            const SizedBox(height: BhorSpace.s12),
          ],
          if (_error != null) ...<Widget>[
            Text(_error!, style: b.type.body.copyWith(color: b.colors.danger)),
            const SizedBox(height: BhorSpace.s12),
          ],
          ...actions,
        ],
      ),
    );
  }
}

class _ActionTile extends StatelessWidget {
  const _ActionTile({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.destructive = false,
    this.reason,
    this.trailing,
    this.expanded,
    this.compact = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool destructive;

  /// A small glyph at the end (the chevron of a tile that opens choices).
  final IconData? trailing;

  /// Open / closed state of a tile that shows more choices under it.
  final bool? expanded;

  /// A sub-choice: a shorter row.
  final bool compact;

  /// Why the action is unavailable (shown under the label when disabled).
  final String? reason;

  @override
  Widget build(BuildContext context) {
    final BhorThemeData b = context.bhor;
    final BhorColors c = b.colors;
    final Color color = onTap == null ? c.text3 : (destructive ? c.danger : c.text);
    final Widget tile = BhorPressable(
      onTap: onTap,
      semanticLabel: reason == null ? label : '$label. $reason',
      excludeChildSemantics: true,
      radius: BhorRadius.control,
      scaleOnPress: false,
      builder: (BuildContext context, BhorStates s) => Container(
        constraints: BoxConstraints(minHeight: compact ? 44 : 56),
        padding: const EdgeInsets.all(BhorSpace.s8),
        decoration: BoxDecoration(
          color: s.hovered ? c.surface2 : null,
          borderRadius: BorderRadius.circular(BhorRadius.control),
        ),
        child: Row(
          children: <Widget>[
            Icon(icon, color: color),
            const SizedBox(width: BhorSpace.s16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(label, style: b.type.body.copyWith(color: color)),
                  if (reason != null) Text(reason!, style: b.type.meta),
                ],
              ),
            ),
            if (trailing != null) ...<Widget>[
              const SizedBox(width: BhorSpace.s8),
              Icon(trailing, size: 18, color: color),
            ],
          ],
        ),
      ),
    );
    if (expanded == null) return tile;
    return Semantics(expanded: expanded, child: tile);
  }
}

/// Class state as a Bhor tag (icon + word, never colour alone).
Widget _classStateTag(BuildContext context, ClassState state) {
  final l10n = context.l10n;
  switch (state) {
    case ClassState.now:
      return BhorTag(label: l10n.uiClassNow, tone: BhorTone.accent, icon: BhorIcons.clock);
    case ClassState.moved:
      return BhorTag(label: l10n.uiClassMoved, tone: BhorTone.late, icon: BhorIcons.refresh);
    case ClassState.cancelled:
      return BhorTag(label: l10n.uiClassCancelled, tone: BhorTone.danger, icon: BhorIcons.absent);
    case ClassState.extra:
      return BhorTag(label: l10n.uiClassExtra, tone: BhorTone.neutral, icon: BhorIcons.add);
  }
}
