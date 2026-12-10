// Admission batch detail (v1.1 item 12): the teacher's own classes at a
// coaching centre. No students, roll call or fees: a header (tag, subject, how
// it is paid, days, centre) and one month card (classes held, money earned,
// the list of held classes with "Add class held" and "Not held", ‹ month ›).
// Opened by BatchDetailScreen for batches of kind admission.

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
import 'package:attendance_alamin/app/shell/window_class.dart';
import 'package:attendance_alamin/core/time/local_date.dart';
import 'package:attendance_alamin/core/time/year_month.dart';
import 'package:attendance_alamin/data/repositories/people_providers.dart';
import 'package:attendance_alamin/data/repositories/place_providers.dart';
import 'package:attendance_alamin/data/repositories/structure_providers.dart';
import 'package:attendance_alamin/domain/admission/admission_summary.dart';
import 'package:attendance_alamin/domain/models/attendance.dart';
import 'package:attendance_alamin/domain/models/batch.dart';
import 'package:attendance_alamin/domain/models/enums.dart';
import 'package:attendance_alamin/domain/models/place.dart';
import 'package:attendance_alamin/domain/models/schedule.dart';
import 'package:attendance_alamin/domain/models/subject.dart';
import 'package:attendance_alamin/domain/schedule/schedule_models.dart';
import 'package:attendance_alamin/features/admission/controllers/admission_providers.dart';
import 'package:attendance_alamin/features/admission/widgets/add_held_panel.dart';
import 'package:attendance_alamin/features/admission/widgets/admission_format.dart';
import 'package:attendance_alamin/features/batches/batches_entry.dart';
import 'package:attendance_alamin/features/batches/controllers/batch_providers.dart';
import 'package:attendance_alamin/features/batches/ui/batch_form_screen.dart';
import 'package:attendance_alamin/features/batches/widgets/batch_format.dart';
import 'package:attendance_alamin/features/batches/widgets/delete_batch.dart';

class AdmissionDetailView extends ConsumerStatefulWidget {
  const AdmissionDetailView({super.key, required this.batch, this.embedded = false});

  final Batch batch;

  /// Beside the list (master-detail): no back arrow.
  final bool embedded;

  @override
  ConsumerState<AdmissionDetailView> createState() => _AdmissionDetailViewState();
}

class _AdmissionDetailViewState extends ConsumerState<AdmissionDetailView> {
  /// The month shown; null = the current month.
  YearMonth? _month;

  Batch get _batch => widget.batch;

  Future<void> _openMenu(BuildContext anchor) async {
    final l10n = context.l10n;
    final Batch b = _batch;
    await showBhorMenu(
      context,
      anchor: anchor,
      items: <BhorMenuItem>[
        if (b.archived)
          BhorMenuItem(
            icon: BhorIcons.archive,
            label: l10n.batchMenuUnarchive,
            onTap: () => showUnarchiveBatchFlow(context, batchId: b.id),
          )
        else
          BhorMenuItem(
            key: const Key('adm-finish'),
            icon: BhorIcons.archive,
            label: l10n.batchMenuArchive,
            onTap: () => showArchiveBatchDialog(context, batchId: b.id),
          ),
        BhorMenuItem(
          key: const Key('adm-delete'),
          icon: BhorIcons.delete,
          label: l10n.batchMenuDelete,
          destructive: true,
          onTap: () async {
            final bool gone = await confirmDeleteBatch(context, batchId: b.id);
            if (gone && mounted) GoRouter.maybeOf(context)?.go(Routes.batches);
          },
        ),
      ],
    );
  }

  Future<void> _addHeld(YearMonth month) async {
    final LocalDate today = ref.read(todayProvider);
    // A past month starts on its last day; this month on today.
    final LocalDate initial = month == today.yearMonth ? today : month.lastDay;
    await showAddHeldClassPanel(context, batch: _batch, initialDate: initial);
  }

  /// Takes the held mark back; [delete] also removes the one-off class.
  Future<void> _unmark(AttendanceSession s, {required bool delete}) async {
    final l10n = context.l10n;
    try {
      await ref.read(admissionRepositoryProvider).unmarkHeld(s.occ);
      if (delete) await ref.read(scheduleRepositoryProvider).deleteExtra(s.occ);
      if (mounted) BhorToast.show(context, message: l10n.batchAdmUnmarkedToast);
    } on Object catch (e) {
      if (mounted) BhorToast.show(context, message: errorText(l10n, e));
    }
  }

  Future<void> _rowMenu(AttendanceSession s, BuildContext anchor) async {
    final l10n = context.l10n;
    await showBhorMenu(
      context,
      anchor: anchor,
      items: <BhorMenuItem>[
        BhorMenuItem(
          key: const Key('adm-unmark'),
          icon: BhorIcons.undo,
          label: l10n.batchAdmUnmark,
          onTap: () => unawaited(_unmark(s, delete: false)),
        ),
        // A one-off class (added here or as an extra class) can go entirely.
        if (s.occ.startsWith('x.'))
          BhorMenuItem(
            key: const Key('adm-remove-class'),
            icon: BhorIcons.delete,
            label: l10n.batchAdmRemoveClass,
            destructive: true,
            onTap: () => unawaited(_unmark(s, delete: true)),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final WindowClass wc = WindowClass.of(context);
    final double g = wc.gutter;
    final bool compact = !wc.usesRail;
    final Batch b = _batch;
    final YearMonth current = ref.watch(todayProvider).yearMonth;
    final YearMonth month = _month ?? current;

    final Widget addButton = BhorButton(
      key: const Key('adm-add-held'),
      icon: BhorIcons.add,
      label: l10n.batchAdmAddHeld,
      size: compact ? BhorButtonSize.md : BhorButtonSize.sm,
      onPressed: () => _addHeld(month),
    );

    return BhorScaffold(
      header: BhorHeader(
        title: b.name,
        showBack: widget.embedded ? false : null,
        actions: <Widget>[
          if (!compact && !b.archived) addButton,
          BhorIconButton(
            semanticLabel: l10n.commonEdit,
            icon: BhorIcons.edit,
            onPressed: () => showBatchFormPanel(context, batchId: b.id, kind: b.kind),
          ),
          Builder(
            builder: (BuildContext bc) => BhorIconButton(
              key: const Key('adm-more'),
              semanticLabel: l10n.commonMore,
              icon: BhorIcons.overflowVertical,
              onPressed: () => _openMenu(bc),
            ),
          ),
        ],
      ),
      floating: compact && !b.archived
          ? Padding(padding: const EdgeInsets.only(bottom: 84), child: addButton)
          : null,
      body: Padding(
        padding: EdgeInsets.fromLTRB(g, BhorSpace.s4, g, 0),
        child: ListView(
          padding: EdgeInsets.only(bottom: compact ? 168 : BhorSpace.s24),
          children: <Widget>[
            _AdmissionHeader(batch: b),
            const SizedBox(height: BhorSpace.s12),
            _MonthCard(
              batch: b,
              month: month,
              current: current,
              onMonth: (YearMonth m) => setState(() => _month = m == current ? null : m),
              onAdd: () => _addHeld(month),
              onRowMenu: _rowMenu,
            ),
          ],
        ),
      ),
    );
  }
}

/// Tag and subject, how it is paid, the weekly days (or "No fixed days"), the
/// centre (2+ places) and, when finished, the reopen strip.
class _AdmissionHeader extends ConsumerWidget {
  const _AdmissionHeader({required this.batch});

  final Batch batch;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final fmt = context.fmt;
    final BhorThemeData th = context.bhor;
    final LocalDate today = ref.watch(todayProvider);
    String subjectName = '';
    for (final Subject s in ref.watch(batchSubjectsProvider).value ?? const <Subject>[]) {
      if (s.id == batch.subjectId) subjectName = s.name;
    }
    List<Slot> slots = const <Slot>[];
    for (final BatchSchedule s in ref.watch(schedulesProvider).value ?? const <BatchSchedule>[]) {
      if (s.batch.id == batch.id) slots = activeSlots(s.slots, today);
    }
    final String schedule = scheduleSummary(fmt, slots);
    final Place? place = ref.watch(hasManyPlacesProvider) ? ref.watch(placeByIdProvider(batch.placeId)) : null;
    final LocalDate? finished = batch.archivedOn;

    Widget line(IconData icon, String text, {Key? key}) => Row(
          key: key,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Icon(icon, size: BhorIconSize.inline, color: th.colors.text2),
            ),
            const SizedBox(width: 6),
            Expanded(child: Text(text, style: th.type.body.copyWith(color: th.colors.text2))),
          ],
        );

    return BhorCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Wrap(
            spacing: BhorSpace.s8,
            runSpacing: BhorSpace.s4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              const AdmissionTag(),
              if (subjectName.trim().isNotEmpty)
                Text(subjectName, style: th.type.body.copyWith(color: th.colors.text2)),
            ],
          ),
          const SizedBox(height: BhorSpace.s8),
          AdmissionPayText(key: const Key('adm-pay'), batch: batch, style: th.type.heading),
          const SizedBox(height: BhorSpace.s8),
          line(BhorIcons.clock, schedule.isEmpty ? l10n.batchAdmNoFixedDays : schedule),
          if (place != null) ...<Widget>[
            const SizedBox(height: BhorSpace.s4),
            line(BhorIcons.explore, place.name, key: const ValueKey<String>('adm-detail-place')),
          ],
          if (batch.archived) ...<Widget>[
            const SizedBox(height: BhorSpace.s12),
            Wrap(
              spacing: BhorSpace.s12,
              runSpacing: BhorSpace.s8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                Icon(BhorIcons.archive, color: th.colors.text2),
                if (finished != null)
                  Text(
                    l10n.batchArchivedBanner(fmt.date(finished)),
                    style: th.type.body.copyWith(color: th.colors.text2),
                  ),
                BhorButton(
                  label: l10n.batchMenuUnarchive,
                  variant: BhorButtonVariant.secondary,
                  onPressed: () => showUnarchiveBatchFlow(context, batchId: batch.id),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// One month: ‹ month ›, classes held and money earned, then every held
/// class (date, time, note) with its "Not held" menu.
class _MonthCard extends ConsumerWidget {
  const _MonthCard({
    required this.batch,
    required this.month,
    required this.current,
    required this.onMonth,
    required this.onAdd,
    required this.onRowMenu,
  });

  final Batch batch;
  final YearMonth month;
  final YearMonth current;
  final ValueChanged<YearMonth> onMonth;
  final VoidCallback onAdd;
  final Future<void> Function(AttendanceSession s, BuildContext anchor) onRowMenu;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final fmt = context.fmt;
    final BhorThemeData th = context.bhor;
    YearMonth earliest = batch.createdOn.yearMonth;
    if (earliest.isAfter(current)) earliest = current;
    final AdmissionBatchMonth? summary = admissionBatchIn(
      ref.watch(admissionMonthSummaryProvider((month: month, placeId: null))).value,
      batch.id,
    );
    final AsyncValue<List<AttendanceSession>> async =
        ref.watch(admissionHeldSessionsProvider((batchId: batch.id, month: month)));
    final List<AttendanceSession> held = async.value ?? const <AttendanceSession>[];
    // A one-off class keeps its note on the class itself.
    final Map<String, String> extraNotes = <String, String>{};
    for (final BatchSchedule s in ref.watch(schedulesProvider).value ?? const <BatchSchedule>[]) {
      if (s.batch.id != batch.id) continue;
      for (final ScheduleException e in s.exceptions) {
        final String? n = e.note;
        if (n != null && n.trim().isNotEmpty) extraNotes[e.id] = n.trim();
      }
    }
    final bool monthly = (batch.payType ?? AdmissionPayType.monthly) == AdmissionPayType.monthly;
    final int count = async.hasValue ? held.length : (summary?.classesHeld ?? 0);

    String subtitle(AttendanceSession s) {
      final String? own = s.note?.trim();
      final String? exId = s.exceptionId;
      final String? note = (own != null && own.isNotEmpty) ? own : (exId == null ? null : extraNotes[exId]);
      return <String>[fmt.timeRange(s.startMin, s.endMin), ?note].join(' · ');
    }

    return BhorCard(
      key: const Key('adm-month-card'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: BhorSpace.s12,
            runSpacing: BhorSpace.s8,
            children: <Widget>[
              Semantics(header: true, child: Text(l10n.batchAdmMonthTitle, style: th.type.heading)),
              _MonthStepper(
                month: month,
                canPrev: month.isAfter(earliest),
                canNext: month.isBefore(current),
                onChanged: onMonth,
              ),
            ],
          ),
          const SizedBox(height: BhorSpace.s12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: BhorStatText(
                  key: const Key('adm-stat-held'),
                  label: l10n.batchAdmClassesHeld,
                  value: fmt.number(count),
                ),
              ),
              const SizedBox(width: BhorSpace.s8),
              Expanded(
                child: BhorStatText.money(
                  key: const Key('adm-stat-earned'),
                  label: l10n.batchAdmEarned,
                  amount: summary?.amount ?? 0,
                ),
              ),
            ],
          ),
          if (monthly) ...<Widget>[
            const SizedBox(height: BhorSpace.s4),
            Text(l10n.batchAdmMonthlyHelp, style: th.type.meta),
          ],
          const SizedBox(height: BhorSpace.s12),
          SizedBox(height: 1, child: ColoredBox(color: th.colors.line)),
          if (async.isLoading && !async.hasValue)
            const Padding(padding: EdgeInsets.all(BhorSpace.s16), child: Center(child: BhorSpinner()))
          else if (held.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: BhorSpace.s16),
              child: Text(
                l10n.batchAdmNoHeld,
                key: const Key('adm-no-held'),
                textAlign: TextAlign.center,
                style: th.type.body.copyWith(color: th.colors.text2),
              ),
            )
          else
            for (int i = 0; i < held.length; i++)
              BhorListRow(
                key: ValueKey<String>('adm-held-${held[i].occ}'),
                leading: Icon(BhorIcons.checkCircle, color: th.colors.accent),
                title: fmt.weekdayDate(held[i].date),
                subtitle: subtitle(held[i]),
                divider: i < held.length - 1,
                trailing: batch.archived
                    ? null
                    : Builder(
                        builder: (BuildContext bc) => BhorIconButton(
                          key: ValueKey<String>('adm-held-menu-${held[i].occ}'),
                          icon: BhorIcons.overflowVertical,
                          semanticLabel: l10n.batchAdmClassMenu,
                          onPressed: () => onRowMenu(held[i], bc),
                        ),
                      ),
              ),
          if (!batch.archived) ...<Widget>[
            const SizedBox(height: BhorSpace.s8),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: BhorButton(
                key: const Key('adm-add-held-inline'),
                icon: BhorIcons.add,
                label: l10n.batchAdmAddHeld,
                variant: BhorButtonVariant.secondary,
                size: BhorButtonSize.sm,
                onPressed: onAdd,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// "‹ নভেম্বর ২০২৬ ›": one month at a time, never before the batch existed or
/// after this month.
class _MonthStepper extends StatelessWidget {
  const _MonthStepper({
    required this.month,
    required this.canPrev,
    required this.canNext,
    required this.onChanged,
  });

  final YearMonth month;
  final bool canPrev;
  final bool canNext;
  final ValueChanged<YearMonth> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final BhorThemeData th = context.bhor;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: th.colors.soft,
        borderRadius: BorderRadius.circular(BhorRadius.control),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          BhorIconButton(
            key: const Key('adm-prev-month'),
            icon: BhorIcons.chevronLeft,
            semanticLabel: l10n.collPrevMonth,
            onPressed: canPrev ? () => onChanged(month.addMonths(-1)) : null,
          ),
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 112),
            child: Text(
              context.fmt.monthYear(month),
              key: const Key('adm-month-label'),
              textAlign: TextAlign.center,
              maxLines: 1,
              style: th.type.bodyStrong,
            ),
          ),
          BhorIconButton(
            key: const Key('adm-next-month'),
            icon: BhorIcons.chevronRight,
            semanticLabel: l10n.collNextMonth,
            onPressed: canNext ? () => onChanged(month.addMonths(1)) : null,
          ),
        ],
      ),
    );
  }
}
