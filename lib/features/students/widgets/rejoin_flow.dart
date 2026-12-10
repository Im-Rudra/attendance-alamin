// Rejoin (Product 3.2, item 11; v1.1 feedback 10): "Back from" (default
// today, as early as the day after leaving), which of the batches / tuitions
// they left to go back to (checkboxes, every open one by default; a finished
// batch is shown disabled with a note), or "Join a different batch instead"
// (centre, when there is more than one, then batch / tuition). When months
// between the last billable month and that day would become owed in the
// re-opened ones: "মাঝের N মাস মাফ করবেন?" (waive is the default).

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:attendance_alamin/app/ds/ds.dart';
import 'package:attendance_alamin/app/l10n/error_text.dart';
import 'package:attendance_alamin/app/l10n/l10n_x.dart';
import 'package:attendance_alamin/app/providers/core_providers.dart';
import 'package:attendance_alamin/core/errors/app_exception.dart';
import 'package:attendance_alamin/core/time/local_date.dart';
import 'package:attendance_alamin/data/repositories/people_providers.dart';
import 'package:attendance_alamin/data/repositories/place_providers.dart';
import 'package:attendance_alamin/domain/models/batch.dart';
import 'package:attendance_alamin/domain/models/enrollment.dart';
import 'package:attendance_alamin/domain/models/place.dart';
import 'package:attendance_alamin/domain/models/student.dart';
import 'package:attendance_alamin/domain/models/subject.dart';
import 'package:attendance_alamin/features/batches/widgets/batch_format.dart';
import 'package:attendance_alamin/features/students/controllers/student_actions.dart';
import 'package:attendance_alamin/features/students/controllers/student_providers.dart';
import 'package:attendance_alamin/features/students/widgets/enroll_in_picker.dart';
import 'package:attendance_alamin/features/students/widgets/student_fields.dart';

/// True when the student is active again.
Future<bool> runRejoinFlow(
    BuildContext context, WidgetRef ref, Student student) async {
  final l10n = context.l10n;
  final List<Enrollment> enrollments = await ref
      .read(enrollmentsRepositoryProvider)
      .watchForStudent(student.id)
      .first;
  if (!context.mounted) return false;
  final ValueNotifier<bool> dirty = ValueNotifier<bool>(false);
  final bool? done = await showBhorPanel<bool>(
    context,
    kind: BhorPanelKind.form,
    title: l10n.stuRejoinTitle,
    width: 460,
    dirty: dirty,
    builder: (BuildContext ctx) => RejoinPanel(student: student, enrollments: enrollments, dirty: dirty),
  );
  if (done != true) return false;
  if (context.mounted) BhorToast.show(context, message: l10n.stuRejoined(student.name));
  return true;
}

class RejoinPanel extends ConsumerStatefulWidget {
  const RejoinPanel({super.key, required this.student, required this.enrollments, this.dirty});

  final Student student;
  final List<Enrollment> enrollments;
  final ValueNotifier<bool>? dirty;

  @override
  ConsumerState<RejoinPanel> createState() => _RejoinPanelState();
}

class _RejoinPanelState extends ConsumerState<RejoinPanel> {
  LocalDate? _date;
  bool _waive = true;
  bool _busy = false;
  String? _error;

  /// The enrolments to re-open; null = the default (every one whose batch
  /// is not finished).
  Set<String>? _picked;

  /// "Join a different batch instead" is on.
  bool _different = false;
  String? _placeId;
  String? _newBatchId;

  void _syncDirty(LocalDate today) {
    widget.dirty?.value =
        (_date != null && _date != today) || !_waive || _picked != null || _different;
  }

  Future<void> _confirm(LocalDate back, int gap, Set<String> picked, String? newBatchId) async {
    final l10n = context.l10n;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(studentsRepositoryProvider).rejoin(
            widget.student.id,
            waiveGap: gap > 0 && _waive,
            on: back,
            enrollmentIds: picked,
            newBatchId: newBatchId,
          );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on AppException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = errorText(l10n, e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final fmt = context.fmt;
    final BhorThemeData b = context.bhor;
    final LocalDate today = ref.watch(todayProvider);
    final List<Batch> allBatches = ref.watch(stuBatchesProvider).value ?? const <Batch>[];
    final List<Subject> subjects = ref.watch(stuSubjectsProvider).value ?? const <Subject>[];
    final List<Place> places = ref.watch(placesProvider).value ?? const <Place>[];
    final bool manyPlaces = ref.watch(hasManyPlacesProvider);

    Batch? batchOf(String id) {
      for (final Batch bt in allBatches) {
        if (bt.id == id) return bt;
      }
      return null;
    }

    String labelOf(Batch bt) {
      for (final Subject s in subjects) {
        if (s.id == bt.subjectId) return batchLabel(l10n, s.name, bt.name);
      }
      return bt.name;
    }

    bool finished(Enrollment e) {
      final Batch? bt = batchOf(e.batchId);
      return bt == null || bt.archived;
    }

    final LocalDate first = rejoinFirstDay(widget.student, today);
    LocalDate back = _date ?? today;
    if (back.isBefore(first)) back = first;
    if (back.isAfter(today)) back = today;
    final List<Enrollment> leftWith = enrollmentsLeftWith(widget.student, widget.enrollments);
    final Set<String> openable = <String>{
      for (final Enrollment e in leftWith)
        if (!finished(e)) e.id,
    };
    final Set<String> picked = _different ? <String>{} : (_picked ?? openable).intersection(openable);
    final int gap = rejoinGapMonths(widget.student, widget.enrollments, back, only: picked);
    final LocalDate? left = widget.student.leftDate;

    // "Join a different batch instead": the centre (default: where they
    // were), then the open batches / tuitions there.
    String? placeId = _placeId;
    if (placeId == null || !places.any((Place p) => p.id == placeId)) {
      placeId = null;
      for (final Enrollment e in leftWith) {
        final Batch? bt = batchOf(e.batchId);
        if (bt != null && places.any((Place p) => p.id == bt.placeId)) {
          placeId = bt.placeId;
          break;
        }
      }
      placeId ??= places.isEmpty ? null : places.first.id;
    }
    final List<Batch> joinable = <Batch>[
      for (final Batch bt in allBatches)
        if (!bt.archived && !bt.isAdmission && (!manyPlaces || bt.placeId == placeId)) bt,
    ]..sort((Batch x, Batch y) => x.sortOrder.compareTo(y.sortOrder));
    final String? newBatchId =
        _different && joinable.any((Batch bt) => bt.id == _newBatchId) ? _newBatchId : null;

    void setDifferent(bool on) {
      setState(() {
        _different = on;
        _error = null;
      });
      _syncDirty(today);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text(widget.student.name, style: b.type.heading),
        if (left != null)
          Text(l10n.stuRejoinLeftOn(fmt.date(left)), style: b.type.body.copyWith(color: b.colors.text2)),
        const SizedBox(height: BhorSpace.s12),
        DateField(
          key: const ValueKey<String>('stu-rejoin-date'),
          label: l10n.stuRejoinBackFrom,
          value: back,
          firstDate: first,
          lastDate: today,
          onChanged: (LocalDate d) {
            setState(() => _date = d);
            _syncDirty(today);
          },
        ),
        const SizedBox(height: BhorSpace.s16),
        if (!_different) ...<Widget>[
          if (leftWith.isNotEmpty) ...<Widget>[
            Text(l10n.stuRejoinBackTo, style: b.type.heading),
            const SizedBox(height: BhorSpace.s4),
            for (final Enrollment e in leftWith)
              _LeftEnrollmentRow(
                key: ValueKey<String>('stu-rejoin-enr-${e.id}'),
                label: batchOf(e.batchId) == null ? l10n.stuRejoinBatchGone : labelOf(batchOf(e.batchId)!),
                checked: picked.contains(e.id),
                finished: finished(e),
                onChanged: (bool v) {
                  setState(() {
                    final Set<String> next = <String>{...picked};
                    if (v) {
                      next.add(e.id);
                    } else {
                      next.remove(e.id);
                    }
                    _picked = next;
                  });
                  _syncDirty(today);
                },
              ),
            const SizedBox(height: BhorSpace.s4),
          ],
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: BhorButton(
              key: const ValueKey<String>('stu-rejoin-different'),
              label: l10n.stuRejoinDifferent,
              icon: BhorIcons.arrowRight,
              size: BhorButtonSize.sm,
              variant: BhorButtonVariant.ghost,
              onPressed: _busy ? null : () => setDifferent(true),
            ),
          ),
        ] else ...<Widget>[
          Text(l10n.stuRejoinDifferentTitle, style: b.type.heading),
          const SizedBox(height: BhorSpace.s8),
          if (manyPlaces) ...<Widget>[
            BhorSelect<String>(
              key: const ValueKey<String>('stu-rejoin-place'),
              label: l10n.placeField,
              value: placeId,
              options: <BhorOption<String>>[
                for (final Place p in places) BhorOption<String>(p.id, p.name, icon: BhorIcons.explore),
              ],
              onChanged: (String id) => setState(() => _placeId = id),
            ),
            const SizedBox(height: BhorSpace.s12),
          ],
          EnrollInPicker(
            // A new centre starts the batch choice afresh.
            key: ValueKey<String>('stu-rejoin-pick-$placeId'),
            keyPrefix: 'stu-rejoin',
            allowNone: false,
            batches: joinable,
            labelOf: labelOf,
            value: newBatchId,
            onChanged: (String? id) => setState(() => _newBatchId = id),
          ),
          if (leftWith.isNotEmpty) ...<Widget>[
            const SizedBox(height: BhorSpace.s8),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: BhorButton(
                key: const ValueKey<String>('stu-rejoin-same'),
                label: l10n.stuRejoinSame,
                icon: BhorIcons.back,
                size: BhorButtonSize.sm,
                variant: BhorButtonVariant.ghost,
                onPressed: _busy ? null : () => setDifferent(false),
              ),
            ),
          ],
        ],
        if (gap > 0) ...<Widget>[
          const SizedBox(height: BhorSpace.s16),
          Semantics(
            liveRegion: true,
            child: Text(
              gap == 1 ? l10n.stuRejoinGapBodyOne(fmt.number(gap)) : l10n.stuRejoinGapBody(fmt.number(gap)),
              style: b.type.heading,
            ),
          ),
          const SizedBox(height: BhorSpace.s8),
          BhorRadioCard<bool>(
            key: const ValueKey<String>('stu-rejoin-waive'),
            value: true,
            groupValue: _waive,
            onChanged: (bool v) {
              setState(() => _waive = v);
              _syncDirty(today);
            },
            title: l10n.stuRejoinWaive,
          ),
          const SizedBox(height: BhorSpace.s8),
          BhorRadioCard<bool>(
            key: const ValueKey<String>('stu-rejoin-keep'),
            value: false,
            groupValue: _waive,
            onChanged: (bool v) {
              setState(() => _waive = v);
              _syncDirty(today);
            },
            title: l10n.stuRejoinKeepDues,
          ),
        ],
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: BhorSpace.s8),
            child: Semantics(
              liveRegion: true,
              child: Text(_error!, style: b.type.body.copyWith(color: b.colors.danger)),
            ),
          ),
        const SizedBox(height: BhorSpace.s16),
        BhorButton(
          key: const ValueKey<String>('stu-rejoin-confirm'),
          label: l10n.stuRejoin,
          expand: true,
          disabledReason: _different && newBatchId == null ? l10n.stuPickBatchFirst : null,
          onPressed: (_busy || (_different && newBatchId == null))
              ? null
              : () => _confirm(back, gap, picked, _different ? newBatchId : null),
        ),
      ],
    );
  }
}

/// One batch / tuition they left: a checkbox, or (finished) a disabled one
/// with "This batch is finished".
class _LeftEnrollmentRow extends StatelessWidget {
  const _LeftEnrollmentRow({
    super.key,
    required this.label,
    required this.checked,
    required this.finished,
    required this.onChanged,
  });

  final String label;
  final bool checked;
  final bool finished;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final BhorThemeData b = context.bhor;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        BhorCheckbox(
          value: checked && !finished,
          label: label,
          onChanged: finished ? null : onChanged,
        ),
        if (finished)
          Padding(
            padding: const EdgeInsetsDirectional.only(start: BhorSize.minTap, bottom: BhorSpace.s4),
            child: Text(
              context.l10n.stuRejoinFinished,
              style: b.type.meta.copyWith(color: b.colors.text2),
            ),
          ),
      ],
    );
  }
}
