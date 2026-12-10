// Add / edit a student (full-screen route). A new student can be enrolled in
// one batch or private tuition at once ("Enrol in: Not yet · Batch · Private
// tuition", then a searchable picker of that kind; `initialBatchId` comes from
// the route `extra`); saving runs the duplicate guard (UX 2e).

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:attendance_alamin/app/ds/ds.dart';
import 'package:attendance_alamin/app/l10n/error_text.dart';
import 'package:attendance_alamin/app/l10n/l10n_x.dart';
import 'package:attendance_alamin/app/providers/core_providers.dart';
import 'package:attendance_alamin/app/routes.dart';
import 'package:attendance_alamin/app/shell/window_class.dart';
import 'package:attendance_alamin/core/errors/app_exception.dart';
import 'package:attendance_alamin/core/time/local_date.dart';
import 'package:attendance_alamin/data/repositories/people_providers.dart';
import 'package:attendance_alamin/domain/models/batch.dart';
import 'package:attendance_alamin/domain/models/drafts.dart';
import 'package:attendance_alamin/domain/models/student.dart';
import 'package:attendance_alamin/domain/models/subject.dart';
import 'package:attendance_alamin/features/batches/widgets/panel_footer.dart';
import 'package:attendance_alamin/features/extras/ui/bulk_add_screen.dart';
import 'package:attendance_alamin/features/students/controllers/student_actions.dart';
import 'package:attendance_alamin/features/students/controllers/student_form_model.dart';
import 'package:attendance_alamin/features/students/controllers/student_nav.dart';
import 'package:attendance_alamin/features/students/controllers/student_providers.dart';
import 'package:attendance_alamin/features/students/widgets/enroll_in_picker.dart';
import 'package:attendance_alamin/features/students/widgets/student_dialogs.dart';
import 'package:attendance_alamin/features/students/widgets/student_fields.dart';

/// Opens the student form in the adaptive panel (expanding sheet on phones,
/// floating side panel on desktop). True when saved, null when dismissed.
/// Closing with unsaved input asks first (`dirty:`). A new student's form
/// links to "Add many at once": the form closes (asking first when something
/// was typed) and bulk add opens with the batch chosen so far.
Future<bool?> showStudentFormPanel(BuildContext context, {String? studentId, String? initialBatchId}) async {
  final PanelFooterSlot slot = PanelFooterSlot();
  final ValueNotifier<bool> dirty = ValueNotifier<bool>(false);
  final l10n = context.l10n;
  final NavigatorState root = Navigator.of(context, rootNavigator: true);
  var addMany = false;
  String? addManyBatch;
  final bool? saved = await showBhorPanel<bool>(
    context,
    title: studentId == null ? l10n.shellTitleStudentNew : l10n.shellTitleStudentEdit,
    kind: BhorPanelKind.form,
    expand: true,
    footer: slot.build,
    dirty: dirty,
    builder: (BuildContext c) => StudentFormScreen(
      studentId: studentId,
      initialBatchId: initialBatchId,
      embedded: true,
      footerSlot: slot,
      dirty: dirty,
      onAddMany: studentId != null
          ? null
          : (String? batchId) {
              addMany = true;
              addManyBatch = batchId;
            },
    ),
  );
  if (addMany) {
    final BuildContext? host = context.mounted ? context : root.overlay?.context;
    if (host != null && host.mounted) unawaited(showBulkAddPanel(host, batchId: addManyBatch));
  }
  return saved;
}

class StudentFormScreen extends ConsumerStatefulWidget {
  const StudentFormScreen({
    super.key,
    this.studentId,
    this.initialBatchId,
    this.embedded = false,
    this.footerSlot,
    this.dirty,
    this.onAddMany,
  });

  /// Set for a new student in the panel: shows "Add many at once"; called
  /// with the batch chosen so far, right before the form closes.
  final void Function(String? batchId)? onAddMany;

  /// Set by the hosting panel: written true while the form has unsaved input
  /// (the panel then asks before closing). Standalone pages guard themselves.
  final ValueNotifier<bool>? dirty;

  /// Hosted inside [showBhorPanel]: no scaffold; the save button goes to [footerSlot].
  final bool embedded;
  final PanelFooterSlot? footerSlot;

  /// null = add a new student.
  final String? studentId;

  /// Batch to enrol the new student in (passed as route `extra`).
  final String? initialBatchId;

  @override
  ConsumerState<StudentFormScreen> createState() => _StudentFormScreenState();
}

class _StudentFormScreenState extends ConsumerState<StudentFormScreen> {
  StudentFormModel? _model;
  EnrollChoice? _choice;
  bool _missing = false;
  bool _busy = false;
  String? _error;

  late final ValueNotifier<bool> _dirty = widget.dirty ?? ValueNotifier<bool>(false);
  Listenable? _modelChanges;
  Listenable? _choiceChanges;
  bool _redirected = false;

  bool get _isNew => widget.studentId == null;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Desktop route entry (`/students/new`, `/students/:id/edit`): the form is
    // a side panel over the Students page, never a page of its own.
    if (!widget.embedded && !_redirected && GoRouter.maybeOf(context) != null && context.bhorIsWide) {
      _redirected = true;
      _redirectToPanel();
    }
  }

  void _redirectToPanel() {
    final String? id = widget.studentId;
    final String? batchId = widget.initialBatchId;
    final NavigatorState root = Navigator.of(context, rootNavigator: true);
    final GoRouter router = GoRouter.of(context);
    // Never navigate during a build: leave this page for the Students page
    // (or the student's profile), then open the panel over it.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      router.go(id == null ? Routes.students : Routes.student(id));
      WidgetsBinding.instance.endOfFrame.then((_) => WidgetsBinding.instance.endOfFrame).then((_) {
        final BuildContext? host = root.overlay?.context;
        if (host == null || !host.mounted) return;
        showStudentFormPanel(host, studentId: id, initialBatchId: batchId);
      });
    });
  }

  void _attach(StudentFormModel m, EnrollChoice? c) {
    final Listenable mc = m.changes;
    mc.addListener(_syncDirty);
    _modelChanges = mc;
    final Listenable? cc = c?.changes;
    cc?.addListener(_syncDirty);
    _choiceChanges = cc;
  }

  void _syncDirty() {
    final bool d = (_model?.isDirty ?? false) || (_isNew && (_choice?.isDirty ?? false));
    if (_dirty.value != d) _dirty.value = d;
  }

  @override
  void dispose() {
    _modelChanges?.removeListener(_syncDirty);
    _choiceChanges?.removeListener(_syncDirty);
    _model?.dispose();
    _choice?.dispose();
    if (widget.dirty == null) _dirty.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final repo = ref.read(studentsRepositoryProvider);
    final LocalDate today = ref.read(todayProvider);
    final String? id = widget.studentId;
    if (id == null) {
      final String roll = await repo.nextRoll();
      if (!mounted) return;
      setState(() {
        _model = StudentFormModel(admissionDate: today, roll: roll);
        _choice = EnrollChoice(batchId: widget.initialBatchId);
        _attach(_model!, _choice);
      });
      return;
    }
    final Student? s = await repo.getById(id);
    if (!mounted) return;
    if (s == null) {
      setState(() => _missing = true);
      return;
    }
    final StudentFormModel m = StudentFormModel.from(s);
    if (s.hasPhoto) m.photo = await repo.getPhoto(id);
    if (!mounted) {
      m.dispose();
      return;
    }
    setState(() => _model = m);
    _attach(m, null);
  }

  /// Success: the panel's circle-check moment when embedded, else toast + close.
  Future<void> _done(String message, {String fallback = Routes.students}) async {
    _dirty.value = false;
    if (widget.embedded) {
      await showBhorSuccess<bool>(context, result: true, toast: message);
      return;
    }
    BhorToast.show(context, message: message);
    stuClose(context, fallback: fallback);
  }

  /// Closes this form for bulk add (asks first when something was typed).
  Future<void> _addMany() async {
    final void Function(String? batchId)? open = widget.onAddMany;
    if (open == null || _busy) return;
    if (_dirty.value) {
      final bool discard = await showBhorDiscardConfirm(context);
      if (!discard || !mounted) return;
      _dirty.value = false;
    }
    open(_choice?.batchId);
    Navigator.of(context).pop();
  }

  Future<void> _save() async {
    final l10n = context.l10n;
    final StudentFormModel model = _model!;
    final StudentDraft? draft = model.validate(l10n);
    final EnrollChoice? choice = _choice;
    final ({bool ok, int? amount}) fee = (choice != null && choice.batchId != null)
        ? choice.parseFee(l10n)
        : (ok: true, amount: null);
    if (draft == null || !fee.ok) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final students = ref.read(studentsRepositoryProvider);
      final String? editId = widget.studentId;
      if (editId != null) {
        await students.update(editId, draft);
        if (model.photoChanged) {
          await students.setPhoto(editId, model.photo);
          if (mounted) ref.invalidate(stuPhotoProvider((id: editId, has: true)));
        }
        if (!mounted) return;
        await _done(l10n.stuSaved(draft.name), fallback: Routes.student(editId));
        return;
      }
      final String? batchId = choice?.batchId;
      final List<Student> dups = await findPhoneDuplicates(students, draft);
      if (!mounted) return;
      if (dups.isNotEmpty) {
        final DuplicateChoice? c = await showDuplicateDialog(context,
            existing: dups.first, hasBatch: batchId != null);
        if (!mounted) return;
        if (c == null) {
          setState(() => _busy = false);
          return;
        }
        if (c == DuplicateChoice.useExisting) {
          final Student existing = dups.first;
          if (batchId != null && choice != null) {
            final int cutoffDay = await ref.read(stuCutoffProvider.future);
            final LocalDate join = choice.joinFor(draft.admissionDate);
            await ref.read(enrollmentsRepositoryProvider).enroll(
                  studentId: existing.id,
                  batchId: batchId,
                  joinDate: join,
                  startMonth: choice.startFor(join, cutoffDay),
                  feeOverride: fee.amount,
                );
            if (!mounted) return;
            await _done(l10n.stuAddedToBatch(existing.name));
          } else {
            if (!mounted) return;
            stuGo(context, Routes.student(existing.id));
            if (widget.embedded) Navigator.of(context).maybePop();
          }
          return;
        }
      }
      final int startCutoff = await ref.read(stuCutoffProvider.future);
      final LocalDate? join = choice?.joinFor(draft.admissionDate);
      await createStudentAndEnroll(
        students: students,
        enrollments: ref.read(enrollmentsRepositoryProvider),
        draft: draft,
        photo: model.photo,
        batchId: batchId,
        startMonth: (choice == null || join == null) ? null : choice.startFor(join, startCutoff),
        feeOverride: fee.amount,
        joinDate: join,
      );
      if (!mounted) return;
      await _done(l10n.stuSaved(draft.name));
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
    // The panel opens over the Students page (see didChangeDependencies).
    if (_redirected) return const SizedBox.shrink();
    final l10n = context.l10n;
    final BhorThemeData th = context.bhor;
    final double gutter = WindowClass.of(context).gutter;
    final LocalDate today = ref.watch(todayProvider);
    final int cutoff = ref.watch(stuCutoffProvider).value ?? 15;
    final StudentFormModel? model = _model;
    final EnrollChoice? choice = _choice;
    final List<Batch> batches = <Batch>[
      for (final Batch b in ref.watch(stuBatchesProvider).value ?? const <Batch>[])
        if (!b.archived) b,
    ];
    final List<Subject> subjects =
        ref.watch(stuSubjectsProvider).value ?? const <Subject>[];
    String subjectOf(Batch b) {
      for (final Subject s in subjects) {
        if (s.id == b.subjectId) return s.name;
      }
      return '';
    }

    String labelOf(Batch b) {
      final String subject = subjectOf(b);
      return subject.isEmpty ? b.name : '$subject · ${b.name}';
    }

    final Widget form = model == null ? const SizedBox.shrink() : Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (_isNew && widget.onAddMany != null)
          Padding(
            padding: const EdgeInsets.only(bottom: BhorSpace.s8),
            child: Align(
              alignment: AlignmentDirectional.centerEnd,
              child: BhorButton(
                key: const ValueKey<String>('stu-form-add-many'),
                label: l10n.stuAddMany,
                icon: BhorIcons.students,
                size: BhorButtonSize.sm,
                variant: BhorButtonVariant.ghost,
                onPressed: _busy ? null : _addMany,
              ),
            ),
          ),
        StudentFieldsView(
          model: model,
          today: today,
          autofocusName: _isNew,
          moreExpanded: !_isNew,
        ),
        if (_isNew && choice != null) ...<Widget>[
          const SizedBox(height: BhorSpace.s16),
          Text(l10n.stuEnrollIn, style: th.type.heading),
          const SizedBox(height: BhorSpace.s8),
          ListenableBuilder(
            listenable: choice,
            builder: (BuildContext context, Widget? _) {
              final String? chosen = batches.any((Batch b) => b.id == choice.batchId) ? choice.batchId : null;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  EnrollInPicker(
                    batches: batches,
                    labelOf: labelOf,
                    value: choice.batchId,
                    onChanged: choice.setBatch,
                  ),
                  if (chosen != null) ...<Widget>[
                    const SizedBox(height: BhorSpace.s12),
                    ListenableBuilder(
                      listenable: model,
                      builder: (BuildContext context, Widget? _) => StartMonthFeeFields(
                        choice: choice,
                        join: model.admissionDate,
                        cutoff: cutoff,
                      ),
                    ),
                  ],
                ],
              );
            },
          ),
        ],
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: BhorSpace.s12),
            child: Semantics(
              liveRegion: true,
              child: Text(_error!, style: th.type.body.copyWith(color: th.colors.danger)),
            ),
          ),
      ],
    );
    final Widget saveButton = BhorButton(
      label: l10n.stuSave,
      expand: true,
      onPressed: _busy ? null : _save,
    );

    if (widget.embedded) {
      if (_missing || model == null) {
        return Padding(
          padding: const EdgeInsets.all(BhorSpace.s32),
          child: _missing
              ? BhorEmptyState(icon: BhorIcons.leftStudents, title: l10n.stuNotFound)
              : const Center(child: BhorSpinner()),
        );
      }
      widget.footerSlot?.publish(saveButton, alive: () => mounted);
      return Padding(
        padding: const EdgeInsets.fromLTRB(BhorSpace.s16, BhorSpace.s4, BhorSpace.s16, BhorSpace.s16),
        child: form,
      );
    }

    return BhorDirtyScope(
      dirty: _dirty,
      child: BhorScaffold(
      header: BhorHeader(
        title: _isNew ? l10n.shellTitleStudentNew : l10n.shellTitleStudentEdit,
        onBack: () => stuClose(context),
      ),
      bottomNav: model == null
          ? null
          : DecoratedBox(
              decoration: BoxDecoration(
                color: th.colors.surface,
                border: Border(top: BorderSide(color: th.colors.line)),
              ),
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(gutter, BhorSpace.s12, gutter, BhorSpace.s12),
                  child: saveButton,
                ),
              ),
            ),
      body: _missing
          ? BhorEmptyState(icon: BhorIcons.leftStudents, title: l10n.stuNotFound)
          : model == null
              ? const Center(child: BhorSpinner())
              : SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(gutter, BhorSpace.s8, gutter, gutter),
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 640),
                      child: BhorCard(
                        padding: const EdgeInsets.all(BhorSpace.s16),
                        child: form,
                      ),
                    ),
                  ),
                ),
      ),
    );
  }
}
