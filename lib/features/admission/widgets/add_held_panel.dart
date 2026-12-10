// "Add class held" (admission batches, v1.1 item 12): the date, start and
// end time and an optional note of a class that took place. When the batch
// has a class that day at that time, that class is marked held; otherwise a
// one-off class is added and marked held (batches without fixed days).

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:attendance_alamin/app/ds/ds.dart';
import 'package:attendance_alamin/app/l10n/error_text.dart';
import 'package:attendance_alamin/app/l10n/l10n_x.dart';
import 'package:attendance_alamin/app/providers/core_providers.dart';
import 'package:attendance_alamin/app/providers/schedule_providers.dart';
import 'package:attendance_alamin/core/time/date_range.dart';
import 'package:attendance_alamin/core/time/local_date.dart';
import 'package:attendance_alamin/data/repositories/admission_repository.dart';
import 'package:attendance_alamin/data/repositories/people_providers.dart';
import 'package:attendance_alamin/domain/models/batch.dart';
import 'package:attendance_alamin/domain/models/enums.dart';
import 'package:attendance_alamin/domain/schedule/schedule_engine.dart';
import 'package:attendance_alamin/domain/schedule/schedule_models.dart';
import 'package:attendance_alamin/features/batches/widgets/archive_dialogs.dart';
import 'package:attendance_alamin/features/batches/widgets/batch_format.dart';
import 'package:attendance_alamin/features/batches/widgets/panel_footer.dart';
import 'package:attendance_alamin/features/schedule/widgets/time_picker_sheet.dart';

/// Opens the "Add class held" form in the adaptive panel. True when a class
/// was counted, null when dismissed.
Future<bool?> showAddHeldClassPanel(
  BuildContext context, {
  required Batch batch,
  required LocalDate initialDate,
}) {
  final PanelFooterSlot slot = PanelFooterSlot();
  final ValueNotifier<bool> dirty = ValueNotifier<bool>(false);
  return showBhorPanel<bool>(
    context,
    title: context.l10n.batchAdmAddHeld,
    kind: BhorPanelKind.form,
    footer: slot.build,
    dirty: dirty,
    builder: (BuildContext c) => AddHeldClassForm(
      batch: batch,
      initialDate: initialDate,
      footerSlot: slot,
      dirty: dirty,
    ),
  );
}

/// The classes of [schedule]'s batch on [date] (regular, moved-in, extra).
List<Occurrence> admissionClassesOn(BatchSchedule? schedule, LocalDate date) {
  if (schedule == null) return const <Occurrence>[];
  return ScheduleEngine.expand(range: DateRange(date, date), batches: <BatchSchedule>[schedule]).occurrences;
}

class AddHeldClassForm extends ConsumerStatefulWidget {
  const AddHeldClassForm({
    super.key,
    required this.batch,
    required this.initialDate,
    this.footerSlot,
    this.dirty,
  });

  final Batch batch;
  final LocalDate initialDate;
  final PanelFooterSlot? footerSlot;
  final ValueNotifier<bool>? dirty;

  @override
  ConsumerState<AddHeldClassForm> createState() => _AddHeldClassFormState();
}

class _AddHeldClassFormState extends ConsumerState<AddHeldClassForm> {
  final TextEditingController _note = TextEditingController();
  late LocalDate _date = widget.initialDate;
  int _start = 960;
  int _end = 1020;
  bool _timeTouched = false;
  bool _seeded = false;
  bool _saving = false;
  String? _error;

  late final LocalDate _seedDate = widget.initialDate;
  int _seedStart = 960;
  int _seedEnd = 1020;

  @override
  void initState() {
    super.initState();
    _note.addListener(_changed);
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() => _error = null);
  }

  BatchSchedule? _schedule() {
    for (final BatchSchedule s in ref.read(schedulesProvider).value ?? const <BatchSchedule>[]) {
      if (s.batch.id == widget.batch.id) return s;
    }
    return null;
  }

  /// The day's class time (or the batch's first weekly time) until the
  /// teacher picks a time by hand.
  void _prefill() {
    if (_timeTouched) return;
    final BatchSchedule? s = _schedule();
    final List<Occurrence> day = admissionClassesOn(s, _date);
    if (day.isNotEmpty) {
      _start = day.first.startMin;
      _end = day.first.endMin;
    } else if (s != null && s.slots.isNotEmpty) {
      _start = s.slots.first.startMin;
      _end = s.slots.first.endMin;
    }
  }

  bool get _isDirty =>
      _date != _seedDate || _start != _seedStart || _end != _seedEnd || _note.text.trim().isNotEmpty;

  void _syncDirty() {
    final ValueNotifier<bool>? dirty = widget.dirty;
    if (dirty == null) return;
    final bool d = _isDirty && !_saving;
    if (dirty.value == d) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && dirty.value != d) dirty.value = d;
    });
  }

  String? _reason() {
    if (_end <= _start || _end > 1440) return context.l10n.batchAdmBadTime;
    return null;
  }

  Future<void> _pickTime(BuildContext anchor, {required bool start}) async {
    final l10n = context.l10n;
    final int? v = await openTimePicker(
      context,
      initialMin: start ? _start : _end,
      anchor: anchor,
      title: start ? l10n.batchAdmStartLabel : l10n.batchAdmEndLabel,
    );
    if (v == null || !mounted) return;
    setState(() {
      _timeTouched = true;
      _error = null;
      if (start) {
        final int length = _end - _start;
        _start = v;
        // Keep the class length when the start moves.
        if (length > 0 && v + length <= 1440) _end = v + length;
      } else {
        _end = v;
      }
    });
  }

  /// Counts [o] held (with the teacher's note when there is one).
  Future<void> _hold(Occurrence o, String? note) async {
    if (note == null) {
      await ref.read(admissionRepositoryProvider).markHeld(o);
      return;
    }
    await ref.read(attendanceRepositoryProvider).saveRollCall(
          occurrence: o,
          statuses: const <String, AttendanceStatus>{},
          note: note,
          removeCancel: true,
        );
  }

  Future<void> _save() async {
    if (_saving || _reason() != null) return;
    final l10n = context.l10n;
    final String trimmed = _note.text.trim();
    final String? note = trimmed.isEmpty ? null : trimmed;
    final AdmissionRepository admission = ref.read(admissionRepositoryProvider);
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      // The batch's own class that day at that time, if it has one.
      Occurrence? match;
      for (final Occurrence o in admissionClassesOn(_schedule(), _date)) {
        if (o.startMin < _end && _start < o.endMin) {
          match = o;
          break;
        }
      }
      if (match != null) {
        if (await admission.isHeld(match.occ)) {
          if (mounted) setState(() => _error = l10n.batchAdmAlreadyHeld);
          return;
        }
        await _hold(match, note);
      } else {
        final String occ = await admission.markHeldAdHoc(
          batchId: widget.batch.id,
          date: _date,
          startMin: _start,
          endMin: _end,
        );
        if (note != null) {
          await _hold(
            Occurrence(
              occ: occ,
              batchId: widget.batch.id,
              date: _date,
              startMin: _start,
              endMin: _end,
              kind: OccurrenceKind.extra,
              exceptionId: occ.startsWith('x.') ? occ.substring(2) : null,
            ),
            note,
          );
        }
      }
      if (!mounted) return;
      await showBhorSuccess<bool>(context, result: true, toast: l10n.batchAdmHeldToast);
    } on Object catch (e) {
      if (mounted) setState(() => _error = errorText(l10n, e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final fmt = context.fmt;
    final BhorThemeData th = context.bhor;
    final LocalDate today = ref.watch(todayProvider);
    ref.watch(schedulesProvider);
    if (!_seeded && ref.read(schedulesProvider).hasValue) {
      _seeded = true;
      _prefill();
      _seedStart = _start;
      _seedEnd = _end;
    }
    LocalDate first = widget.batch.createdOn;
    if (first.isAfter(today)) first = today;
    if (_date.isBefore(first)) first = _date;
    final String? reason = _reason();
    _syncDirty();

    final Widget saveBar = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        BhorButton(
          key: const Key('adm-held-save'),
          label: l10n.commonSave,
          expand: true,
          loading: _saving,
          onPressed: reason == null && !_saving ? _save : null,
          disabledReason: reason,
        ),
        if (reason != null)
          Padding(
            padding: const EdgeInsets.only(top: BhorSpace.s8),
            child: Text(reason, textAlign: TextAlign.center, style: th.type.meta),
          ),
      ],
    );
    widget.footerSlot?.publish(saveBar, alive: () => mounted);

    return Padding(
      padding: const EdgeInsets.fromLTRB(BhorSpace.s16, BhorSpace.s4, BhorSpace.s16, BhorSpace.s16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          BatchDateField(
            key: const Key('adm-held-date'),
            label: l10n.batchAdmDateLabel,
            date: _date,
            first: first,
            last: today,
            weekStart: ref.watch(weekStartProvider).value ?? DateTime.saturday,
            onChanged: (LocalDate d) => setState(() {
              _date = d;
              _error = null;
              _prefill();
            }),
          ),
          const SizedBox(height: BhorSpace.s16),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: BhorPickerField(
                  key: const Key('adm-held-start'),
                  label: l10n.batchAdmStartLabel,
                  value: fmt.time(_start),
                  icon: BhorIcons.clock,
                  onTap: (BuildContext anchor) => _pickTime(anchor, start: true),
                ),
              ),
              const SizedBox(width: BhorSpace.s12),
              Expanded(
                child: BhorPickerField(
                  key: const Key('adm-held-end'),
                  label: l10n.batchAdmEndLabel,
                  value: fmt.time(_end % 1440),
                  icon: BhorIcons.clock,
                  error: reason,
                  onTap: (BuildContext anchor) => _pickTime(anchor, start: false),
                ),
              ),
            ],
          ),
          const SizedBox(height: BhorSpace.s16),
          BhorTextField(
            key: const Key('adm-held-note'),
            controller: _note,
            minLines: 1,
            maxLines: 3,
            label: l10n.batchAdmNoteLabel,
          ),
          if (_error != null) ...<Widget>[
            const SizedBox(height: BhorSpace.s16),
            BatchNotice(text: _error!),
          ],
        ],
      ),
    );
  }
}
