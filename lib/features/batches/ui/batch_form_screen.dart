// Batch create / edit form (a side panel on desktop, a sheet on phones; the
// full-screen route stays for deep links). Subject is picked or
// created inline (never a destination of its own); billing is two radio cards
// in plain words, default = last used; a fee change asks "কোন মাস থেকে?".
// The same form makes a private tuition (item 1): a unique name / ID
// (inline error), an optional subject, weekly slots, and students picked or
// typed right here. It also makes an admission batch (v1.1 item 12): a name,
// an optional subject, how the teacher is paid (per class or monthly), weekly
// days or "No fixed days", and no students.

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:attendance_alamin/app/widgets/digits_formatter.dart';
import 'package:attendance_alamin/app/ds/ds.dart';
import 'package:attendance_alamin/app/l10n/error_text.dart';
import 'package:attendance_alamin/app/l10n/l10n_x.dart';
import 'package:attendance_alamin/app/providers/core_providers.dart';
import 'package:attendance_alamin/app/routes.dart';
import 'package:attendance_alamin/app/shell/window_class.dart';
import 'package:attendance_alamin/core/errors/app_exception.dart';
import 'package:attendance_alamin/core/time/local_date.dart';
import 'package:attendance_alamin/core/time/year_month.dart';
import 'package:attendance_alamin/core/validation/validators.dart';
import 'package:attendance_alamin/data/repositories/batches_repository.dart';
import 'package:attendance_alamin/data/repositories/local_meta_repository.dart';
import 'package:attendance_alamin/data/repositories/people_providers.dart';
import 'package:attendance_alamin/data/repositories/place_providers.dart';
import 'package:attendance_alamin/data/repositories/settings_providers.dart';
import 'package:attendance_alamin/data/repositories/structure_providers.dart';
import 'package:attendance_alamin/data/repositories/subjects_repository.dart';
import 'package:attendance_alamin/domain/dues/dues_engine.dart';
import 'package:attendance_alamin/domain/models/batch.dart';
import 'package:attendance_alamin/domain/models/batch_names.dart';
import 'package:attendance_alamin/domain/models/drafts.dart';
import 'package:attendance_alamin/domain/models/enrollment.dart';
import 'package:attendance_alamin/domain/models/enums.dart';
import 'package:attendance_alamin/domain/models/place.dart';
import 'package:attendance_alamin/domain/models/subject.dart';
import 'package:attendance_alamin/domain/schedule/schedule_models.dart';
import 'package:attendance_alamin/features/batches/controllers/batch_providers.dart';
import 'package:attendance_alamin/features/batches/widgets/batch_format.dart';
import 'package:attendance_alamin/features/batches/widgets/billing_cards.dart';
import 'package:attendance_alamin/features/batches/widgets/fee_change_sheet.dart';
import 'package:attendance_alamin/features/batches/widgets/panel_footer.dart';
import 'package:attendance_alamin/features/batches/widgets/tuition_students_field.dart';
import 'package:attendance_alamin/features/schedule/ui/slot_editor_screen.dart';
import 'package:attendance_alamin/features/settings/settings_entry.dart';
import 'package:attendance_alamin/features/students/controllers/student_actions.dart';
import 'package:attendance_alamin/features/students/controllers/student_providers.dart';
import 'package:attendance_alamin/l10n/generated/app_localizations.dart';

/// Title of the batch / tuition form.
String batchFormTitle(AppLocalizations l10n, {required bool editing, required BatchKind kind}) {
  if (kind == BatchKind.tuition) return editing ? l10n.batchEditTuitionTitle : l10n.batchNewTuition;
  if (kind == BatchKind.admission) return editing ? l10n.batchAdmEditTitle : l10n.batchAdmNew;
  return editing ? l10n.shellTitleBatchEdit : l10n.shellTitleBatchNew;
}

/// Opens the batch form in the adaptive panel (bottom sheet on phones, floating
/// side panel on desktop). Returns the new batch id (String) after a create,
/// true after an edit, null when dismissed. [kind] picks a batch or a private
/// tuition (for an edit, pass the batch's own kind for the title).
Future<Object?> showBatchFormPanel(BuildContext context, {String? batchId, BatchKind kind = BatchKind.batch}) {
  final PanelFooterSlot slot = PanelFooterSlot();
  final ValueNotifier<bool> dirty = ValueNotifier<bool>(false);
  final l10n = context.l10n;
  return showBhorPanel<Object>(
    context,
    title: batchFormTitle(l10n, editing: batchId != null, kind: kind),
    kind: BhorPanelKind.form,
    expand: true,
    footer: slot.build,
    dirty: dirty,
    builder: (BuildContext c) =>
        BatchFormScreen(batchId: batchId, kind: kind, embedded: true, footerSlot: slot, dirty: dirty),
  );
}

class BatchFormScreen extends ConsumerStatefulWidget {
  const BatchFormScreen({
    super.key,
    this.batchId,
    this.kind = BatchKind.batch,
    this.embedded = false,
    this.footerSlot,
    this.dirty,
  });

  /// null = create a new batch.
  final String? batchId;

  /// What a create makes (an edit follows the loaded batch's own kind).
  final BatchKind kind;

  /// Hosted inside [showBhorPanel]: no scaffold; the save bar goes to [footerSlot].
  final bool embedded;
  final PanelFooterSlot? footerSlot;

  /// Set true once the user changed something, so closing the panel asks
  /// before discarding (showBhorPanel's `dirty:`).
  final ValueNotifier<bool>? dirty;

  @override
  ConsumerState<BatchFormScreen> createState() => _BatchFormScreenState();
}

class _BatchFormScreenState extends ConsumerState<BatchFormScreen> {
  final TextEditingController _subject = TextEditingController();
  final TextEditingController _name = TextEditingController();
  final TextEditingController _fee = TextEditingController();
  final TextEditingController _notes = TextEditingController();

  final TuitionStudentsDraft _students = TuitionStudentsDraft();

  BillingType _billing = BillingType.prepaid;

  /// Admission batches: how the teacher is paid ([_fee] holds the amount:
  /// per class or per month) and whether the classes have weekly days.
  AdmissionPayType _pay = AdmissionPayType.perClass;
  AdmissionPayType _seedPay = AdmissionPayType.perClass;
  bool _noFixedDays = false;
  List<SlotDraft> _slots = const <SlotDraft>[];
  SlotCheckResult _check = const SlotCheckResult();

  Batch? _batch;
  int? _oldFee;
  bool _loaded = false;
  bool _notFound = false;
  bool _seeded = false;
  bool _saving = false;
  String? _error;

  /// Values the form started from (create: the defaults), to tell a change.
  String _seedName = '';
  String _seedNotes = '';
  String _seedFee = '';
  BillingType _seedBilling = BillingType.prepaid;

  /// Where the batch meets (only picked with 2+ places; null = the main
  /// place until the seed arrives).
  String? _placeId;
  String? _seedPlace;
  late final ValueNotifier<bool> _dirty = widget.dirty ?? ValueNotifier<bool>(false);

  bool get _editing => widget.batchId != null;

  BatchKind get _kind => _batch?.kind ?? widget.kind;
  bool get _tuition => _kind == BatchKind.tuition;
  bool get _admission => _kind == BatchKind.admission;

  /// A tuition and an admission batch are named first; their subject is
  /// optional and their name must be unique among their kind.
  bool get _namedFirst => _tuition || _admission;

  /// An admission batch without weekly days (create only).
  bool get _noDays => _admission && !_editing && _noFixedDays;

  /// True once anything differs from where the form started.
  bool get _isDirty {
    if (!_loaded) return false;
    if (_name.text != _seedName || _notes.text != _seedNotes || _fee.text != _seedFee) return true;
    if (_billing != _seedBilling) return true;
    if (_admission && _pay != _seedPay) return true;
    if (_noDays) return true;
    if (_placeId != _seedPlace) return true;
    if (!_editing && (_subject.text.trim().isNotEmpty || _slots.isNotEmpty)) return true;
    if (!_editing && !_students.isEmpty) return true;
    return false;
  }

  /// Another tuition (admission batch) already has the typed name (live
  /// list; the save checks the repository again).
  bool _nameTaken(List<Batch> every) =>
      _namedFirst && isBatchNameTaken(every, _name.text, kind: _kind, excludeId: widget.batchId);

  void _syncDirty() {
    final bool d = _isDirty;
    if (_dirty.value == d) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _dirty.value != d) _dirty.value = d;
    });
  }

  @override
  void initState() {
    super.initState();
    for (final TextEditingController c in <TextEditingController>[_subject, _name, _fee, _notes]) {
      c.addListener(_changed);
    }
    _students.addListener(_changed);
  }

  @override
  void dispose() {
    _subject.dispose();
    _name.dispose();
    _fee.dispose();
    _notes.dispose();
    _students.dispose();
    if (widget.dirty == null) _dirty.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() => _error = null);
  }

  /// A callback from the slot editor may arrive while it builds.
  void _defer(VoidCallback f) {
    if (!mounted) return;
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(f);
      });
    } else {
      setState(f);
    }
  }

  /// Copies the seed into the fields once, after the frame that first saw it.
  void _applySeed(BatchFormSeed seed) {
    if (!mounted) return;
    final Batch? b = seed.batch;
    if (b == null) {
      // A tuition or an admission batch has no default name: the teacher
      // gives it its own.
      if (!seed.notFound && widget.kind == BatchKind.batch) {
        _name.text = context.l10n.batchDefaultName(context.fmt.number(seed.batchCount + 1));
      }
    } else {
      _name.text = b.name;
      _notes.text = b.notes ?? '';
      final int? fee = seed.fee;
      _fee.text = fee == null ? '' : context.fmt.digits(fee.toString());
      _subject.text = seed.subjectName;
      if (b.isAdmission) {
        _pay = b.payType ?? AdmissionPayType.monthly;
        _seedPay = _pay;
        if (_pay == AdmissionPayType.perClass) {
          final int? rate = b.perClassRate;
          _fee.text = rate == null ? '' : context.fmt.digits(rate.toString());
        }
      }
    }
    final String place = b?.placeId ?? _newBatchPlace();
    setState(() {
      _batch = b;
      _placeId = place;
      _seedPlace = place;
      _notFound = seed.notFound;
      _billing = seed.billing;
      _oldFee = seed.fee;
      _seedName = _name.text;
      _seedNotes = _notes.text;
      _seedFee = _fee.text;
      _seedBilling = seed.billing;
      _loaded = true;
    });
  }

  /// Where a new batch starts: the place the lists are filtered to, else the
  /// place used last on this device, else the main place (only active
  /// places count).
  String _newBatchPlace() {
    final List<Place> active = ref.read(placesProvider).value ?? const <Place>[];
    bool ok(String? id) => id != null && active.any((Place p) => p.id == id);
    final String? filtered = ref.read(placeFilterProvider);
    if (ok(filtered)) return filtered!;
    final String? last = ref.read(batchLastPlaceProvider).value;
    if (ok(last)) return last!;
    return kDefaultPlaceId;
  }

  /// Blank means "no fee yet" = 0; null when the text is not an amount.
  int? _parsedFee() {
    if (_fee.text.trim().isEmpty) return 0;
    try {
      return Validators.amount(_fee.text);
    } on ValidationException {
      return null;
    }
  }

  /// The admission pay amount (per class or per month); null when blank, 0
  /// or not an amount.
  int? _admAmount() {
    if (_fee.text.trim().isEmpty) return null;
    try {
      final int v = Validators.amount(_fee.text);
      return v > 0 ? v : null;
    } on ValidationException {
      return null;
    }
  }

  String? _feeError() {
    if (_fee.text.trim().isEmpty) return null;
    try {
      Validators.amount(_fee.text);
      return null;
    } on ValidationException catch (e) {
      return errorText(context.l10n, e);
    }
  }

  /// Why save is disabled, or null when it is allowed.
  String? _reason(List<Batch> every) {
    final l10n = context.l10n;
    // Editing: Save stays off until something changed (review B9).
    if (_editing && !_isDirty) return l10n.schedReasonNoChange;
    // A tuition's subject is optional.
    if (!_editing && !_namedFirst && _subject.text.trim().isEmpty) return l10n.batchReasonSubject;
    if (_name.text.trim().isEmpty) return _tuition ? l10n.batchReasonTuitionName : l10n.batchReasonName;
    if (_nameTaken(every)) return l10n.batchReasonNameTaken;
    if (_admission) {
      if (_admAmount() == null) return l10n.batchAdmReasonAmount;
    } else if (_parsedFee() == null) {
      return l10n.batchReasonFee;
    }
    if (!_editing && !_noDays && _slots.isEmpty) {
      return _admission ? l10n.batchAdmReasonSlots : l10n.batchReasonSlots;
    }
    if (!_editing && !_noDays && !_check.ok) return l10n.batchReasonClash;
    if (!_editing && _tuition) return _students.reason(l10n);
    return null;
  }

  List<Batch> get _every => ref.read(batchEveryBatchProvider).value ?? const <Batch>[];

  void _close() {
    if (widget.embedded) {
      Navigator.of(context).maybePop();
      return;
    }
    final GoRouter? router = GoRouter.maybeOf(context);
    if (router == null) {
      Navigator.of(context).maybePop();
    } else if (router.canPop()) {
      router.pop();
    } else {
      router.go(Routes.batches);
    }
  }

  Future<void> _save() async {
    if (_saving || _reason(_every) != null) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    final l10n = context.l10n;
    final GoRouter? router = GoRouter.maybeOf(context);
    try {
      // The live list can lag a moment: ask the repository before writing.
      if (_namedFirst &&
          await ref
              .read(batchesRepositoryProvider)
              .isNameTaken(_name.text, kind: _kind, excludeId: widget.batchId)) {
        if (mounted) {
          setState(() => _error = _admission ? l10n.batchAdmNameTaken : l10n.batchTuitionNameTaken);
        }
        return;
      }
      if (!mounted) return;
      if (_editing) {
        final bool done = await _saveEdit();
        if (!done) {
          if (mounted) setState(() => _saving = false);
          return;
        }
        if (mounted) {
          final String saved = _tuition ? l10n.batchTuitionSavedToast : l10n.batchSavedToast;
          if (widget.embedded) {
            await showBhorSuccess<Object>(context, result: true, toast: saved);
            return;
          }
          BhorToast.show(context, message: saved);
          _close();
        }
      } else {
        final String id = await _saveCreate();
        final String? place = _placeId;
        if (place != null) {
          await ref.read(localMetaRepositoryProvider).setRaw(LocalMetaKeys.lastPlace, place);
        }
        // The tuition exists now; a student that fails to save is reported,
        // never a reason to keep the form open (a second save would make a
        // second tuition).
        String created = _tuition ? l10n.batchTuitionCreatedToast : l10n.batchCreatedToast;
        if (_tuition && !_students.isEmpty) {
          try {
            await _enrollStudents(id);
          } on Object catch (e) {
            created = errorText(l10n, e);
          }
        }
        if (!mounted) return;
        if (widget.embedded) {
          await showBhorSuccess<Object>(context, result: id, toast: created);
          return;
        }
        BhorToast.show(context, message: created);
        if (router != null) {
          router.go(Routes.batch(id));
        } else {
          Navigator.of(context).maybePop();
        }
      }
    } on Object catch (e) {
      if (mounted) setState(() => _error = errorText(l10n, e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<String> _saveCreate() async {
    final SubjectsRepository subjects = ref.read(subjectsRepositoryProvider);
    final String subjectId;
    if (_namedFirst && _subject.text.trim().isEmpty) {
      // A tuition / admission batch without a subject uses the hidden "no
      // subject" row.
      subjectId = kNoSubjectId;
    } else {
      final String subjectText = Validators.name(_subject.text);
      final Subject? existing = await subjects.findByName(subjectText);
      subjectId = existing?.id ?? await subjects.create(name: subjectText);
    }
    final LocalDate today = ref.read(todayProvider);
    final String notes = _notes.text.trim();
    final bool admission = _admission;
    final int amount = admission ? (_admAmount() ?? 0) : (_parsedFee() ?? 0);
    final bool perClass = admission && _pay == AdmissionPayType.perClass;
    return ref.read(batchesRepositoryProvider).create(BatchDraft(
          subjectId: subjectId,
          name: Validators.name(_name.text),
          billingType: _billing,
          // Admission: the monthly amount is the fee row; per class has none.
          monthlyFee: perClass ? 0 : amount,
          feeFrom: today.yearMonth,
          slots: _noDays ? const <SlotDraft>[] : _slots,
          slotsFrom: today,
          notes: notes.isEmpty ? null : notes,
          kind: _kind,
          placeId: _placeId,
          payType: admission ? _pay : null,
          perClassRate: perClass ? amount : null,
        ));
  }

  /// Enrols the picked students and creates + enrols the typed ones, all
  /// joining today (billing from the cutoff default).
  Future<void> _enrollStudents(String batchId) async {
    final LocalDate today = ref.read(todayProvider);
    final int cutoff = await ref.read(stuCutoffProvider.future);
    final YearMonth start = DuesEngine.defaultFirstBillableMonth(today, cutoff);
    final enrollments = ref.read(enrollmentsRepositoryProvider);
    final students = ref.read(studentsRepositoryProvider);
    for (final String id in List<String>.of(_students.picked)) {
      await enrollments.enroll(studentId: id, batchId: batchId, joinDate: today, startMonth: start);
    }
    for (final NewTuitionStudent row in List<NewTuitionStudent>.of(_students.added)) {
      final String phone = row.phone.text.trim();
      await createStudentAndEnroll(
        students: students,
        enrollments: enrollments,
        draft: StudentDraft(
          name: Validators.name(row.name.text),
          admissionDate: today,
          roll: await students.nextRoll(),
          guardianPhone: phone.isEmpty ? null : Validators.phone(phone),
        ),
        batchId: batchId,
        startMonth: start,
        joinDate: today,
      );
    }
  }

  /// Name, notes and place: the same for every kind.
  Future<void> _saveCommon(Batch batch, BatchesRepository repo) async {
    final String name = Validators.name(_name.text);
    if (name != batch.name) await repo.rename(batch.id, name);
    final String notes = _notes.text.trim();
    final String? newNotes = notes.isEmpty ? null : notes;
    if (newNotes != batch.notes) await repo.setNotes(batch.id, newNotes);
    final String? place = _placeId;
    if (place != null && place != batch.placeId) await repo.setPlace(batch.id, place);
  }

  /// An admission batch: the pay type / rate, and a new monthly amount from
  /// this month on (it has no students, so no "from which month" question).
  Future<void> _saveAdmissionEdit(Batch batch, BatchesRepository repo) async {
    final int amount = _admAmount() ?? 0;
    final LocalDate today = ref.read(todayProvider);
    await _saveCommon(batch, repo);
    final AdmissionPayType oldPay = batch.payType ?? AdmissionPayType.monthly;
    final bool perClass = _pay == AdmissionPayType.perClass;
    if (_pay != oldPay || (perClass && amount != batch.perClassRate)) {
      await repo.setAdmissionPay(batch.id, payType: _pay, perClassRate: perClass ? amount : null);
    }
    if (!perClass && amount != _oldFee) await repo.setFee(batch.id, amount, today.yearMonth);
  }

  /// False when the teacher backed out of the fee-month sheet.
  Future<bool> _saveEdit() async {
    final Batch batch = _batch!;
    final BatchesRepository repo = ref.read(batchesRepositoryProvider);
    if (batch.isAdmission) {
      await _saveAdmissionEdit(batch, repo);
      return true;
    }
    final int newFee = _parsedFee() ?? 0;
    final int? oldFee = _oldFee;
    final LocalDate today = ref.read(todayProvider);
    YearMonth? from;
    if (oldFee != null && newFee != oldFee) {
      // QA-01: a migrated student's past months may carry the fee, so offer
      // months back to the earliest first billable month (at least 24 back).
      final List<Enrollment> enrolled = await ref.read(enrollmentsRepositoryProvider).watchForBatch(batch.id).first;
      if (!mounted) return false;
      YearMonth earliest = today.yearMonth.addMonths(-24);
      for (final Enrollment e in enrolled) {
        if (e.startMonth.isBefore(earliest)) earliest = e.startMonth;
      }
      from = await showFeeChangeSheet(
        context,
        oldFee: oldFee,
        newFee: newFee,
        current: today.yearMonth,
        earliest: earliest,
        previewPartial: (YearMonth m) => repo.previewPartialMonths(batch.id, newFee, m),
      );
      if (from == null) return false;
    } else if (oldFee == null) {
      from = today.yearMonth;
    }
    await _saveCommon(batch, repo);
    if (_billing != batch.billingType) await repo.setBillingType(batch.id, _billing);
    if (from != null) await repo.setFee(batch.id, newFee, from);
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    if (widget.embedded) return _body(context);
    return BhorDirtyScope(
      dirty: _dirty,
      closeOnEscape: true,
      child: BhorScaffold(
        header: BhorHeader(
          title: batchFormTitle(l10n, editing: _editing, kind: _kind),
          onBack: _close,
        ),
        body: _body(context),
      ),
    );
  }

  Widget _body(BuildContext context) {
    final l10n = context.l10n;
    final AsyncValue<BatchFormSeed> seed = ref.watch(batchFormSeedProvider(widget.batchId));
    // A new batch starts at the filtered / last used place: wait for both.
    ref.watch(placeFilterProvider);
    final bool placesReady = !ref.watch(placesProvider).isLoading &&
        !ref.watch(batchLastPlaceProvider).isLoading &&
        !ref.watch(placeFilterStoredProvider).isLoading;
    if (!_seeded && seed.hasValue && placesReady) {
      _seeded = true;
      final BatchFormSeed value = seed.requireValue;
      WidgetsBinding.instance.addPostFrameCallback((_) => _applySeed(value));
    }
    if (_loaded) {
      return _notFound
          ? BhorEmptyState(icon: BhorIcons.search, title: l10n.errNotFound)
          : _form(context);
    }
    if (seed.hasError) {
      return BhorEmptyState(
        icon: BhorIcons.warning,
        title: l10n.commonLoadingFailed,
        action: BhorButton(
          label: l10n.commonRetry,
          variant: BhorButtonVariant.secondary,
          onPressed: () => ref.invalidate(batchFormSeedProvider(widget.batchId)),
        ),
      );
    }
    return const Padding(padding: EdgeInsets.all(BhorSpace.s32), child: Center(child: BhorSpinner()));
  }

  /// The place picker: active places, plus the batch's own place if it was
  /// archived since (so the field still shows it).
  Widget _placeSelect(BuildContext context) {
    final l10n = context.l10n;
    final BhorThemeData th = context.bhor;
    final List<Place> active = ref.watch(placesProvider).value ?? const <Place>[];
    final String? value = _placeId;
    final Place? own = value == null ? null : ref.watch(placeByIdProvider(value));
    final List<Place> options = <Place>[
      ...active,
      if (own != null && !active.any((Place p) => p.id == own.id)) own,
    ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        BhorSelect<String>(
          key: const Key('batch-form-place'),
          label: l10n.placeField,
          value: value,
          searchable: true,
          options: <BhorOption<String>>[
            for (final Place p in options) BhorOption<String>(p.id, p.name, icon: BhorIcons.explore),
          ],
          onChanged: (String id) => setState(() => _placeId = id),
        ),
        const SizedBox(height: 6),
        Padding(
          padding: const EdgeInsets.only(left: 4),
          child: Text(l10n.placeFieldHelp, style: th.type.meta),
        ),
      ],
    );
  }

  /// "No fixed days" switch of a new admission batch.
  Widget _noFixedDaysRow(BuildContext context) {
    final l10n = context.l10n;
    final BhorThemeData th = context.bhor;
    return Row(
      key: const Key('batch-form-no-days'),
      children: <Widget>[
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(l10n.batchAdmNoFixedDays, style: th.type.bodyStrong),
              const SizedBox(height: 2),
              Text(l10n.batchAdmNoFixedDaysHelp, style: th.type.meta),
            ],
          ),
        ),
        const SizedBox(width: BhorSpace.s12),
        BhorSwitch(
          key: const Key('batch-form-no-days-switch'),
          value: _noFixedDays,
          semanticLabel: l10n.batchAdmNoFixedDays,
          onChanged: (bool v) => setState(() => _noFixedDays = v),
        ),
      ],
    );
  }

  /// Admission pay: per class (rate) or monthly (amount), then the amount.
  Widget _paySection(BuildContext context) {
    final l10n = context.l10n;
    final BhorThemeData th = context.bhor;
    final bool perClass = _pay == AdmissionPayType.perClass;
    final String? error = _feeError();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Semantics(
          header: true,
          child: Text(l10n.batchAdmPayTitle, style: th.type.heading),
        ),
        const SizedBox(height: 8),
        BhorSegmented<AdmissionPayType>(
          key: const Key('batch-form-pay'),
          segments: <BhorSegment<AdmissionPayType>>[
            BhorSegment<AdmissionPayType>(AdmissionPayType.perClass, l10n.batchAdmPayPerClass),
            BhorSegment<AdmissionPayType>(AdmissionPayType.monthly, l10n.batchAdmPayMonthly),
          ],
          value: _pay,
          onChanged: (AdmissionPayType p) => setState(() => _pay = p),
        ),
        const SizedBox(height: 12),
        BhorTextField(
          key: const Key('batch-form-fee'),
          controller: _fee,
          keyboardType: TextInputType.number,
          inputFormatters: <TextInputFormatter>[DigitsFormatter(context.fmt)],
          textInputAction: TextInputAction.next,
          label: perClass ? l10n.batchAdmRateLabel : l10n.batchAdmMonthlyLabel,
          prefix: Text('৳ ', style: th.type.body.copyWith(color: th.colors.text2)),
          error: error,
          helper: error == null ? (perClass ? l10n.batchAdmRateHelp : l10n.batchAdmMonthlyHelp) : null,
          tabular: true,
        ),
      ],
    );
  }

  Widget _form(BuildContext context) {
    final l10n = context.l10n;
    final BhorThemeData th = context.bhor;
    final double g = WindowClass.of(context).gutter;
    final List<Batch> every = ref.watch(batchEveryBatchProvider).value ?? const <Batch>[];
    final String? reason = _reason(every);
    final bool taken = _nameTaken(every);
    final bool tuition = _tuition;
    final bool admission = _admission;
    final bool namedFirst = _namedFirst;
    // A tuition / admission batch without a subject shows no subject field
    // when edited.
    final bool showSubject = !_editing || !namedFirst || (_batch?.hasSubject ?? true);
    final List<Subject> subjects = ref.watch(batchSubjectsProvider).value ?? const <Subject>[];
    final String typed = _subject.text.trim();
    final bool isNewSubject = !_editing &&
        typed.isNotEmpty &&
        !subjects.any((Subject s) => s.name.trim().toLowerCase() == typed.toLowerCase());
    final SlotEditorBuilder buildSlots = ref.watch(batchSlotEditorBuilderProvider);
    final bool manyPlaces = ref.watch(hasManyPlacesProvider);
    _syncDirty();

    final List<String> suggestions = <String>[
      l10n.batchSuggestMath,
      l10n.batchSuggestEnglish,
      l10n.batchSuggestPhysics,
      l10n.batchSuggestChemistry,
      l10n.batchSuggestBiology,
      l10n.batchSuggestIct,
    ];

    Widget chips(List<String> names) => Wrap(
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            for (final String n in names)
              BhorChip(
                label: n,
                selected: typed.toLowerCase() == n.toLowerCase(),
                onSelected: (_) => _subject.text = n,
              ),
          ],
        );

    final Widget nameField = BhorTextField(
      key: const Key('batch-form-name'),
      controller: _name,
      textInputAction: TextInputAction.next,
      autofocus: namedFirst && !_editing,
      label: tuition ? l10n.batchTuitionNameLabel : l10n.batchNameLabel,
      hint: tuition ? l10n.batchTuitionNameHint : (admission ? l10n.batchAdmNameHint : null),
      error: taken ? (admission ? l10n.batchAdmNameTaken : l10n.batchTuitionNameTaken) : null,
      helper: tuition && !taken ? l10n.batchTuitionNameHelp : null,
    );

    final List<Widget> items = <Widget>[
                  // A tuition is named first: its name is what the teacher
                  // knows it by; the subject is optional.
                  if (namedFirst) ...<Widget>[nameField, const SizedBox(height: 16)],
                  if (showSubject)
                  BhorTextField(
                    key: const Key('batch-form-subject'),
                    controller: _subject,
                    readOnly: _editing,
                    textInputAction: TextInputAction.next,
                    label: namedFirst ? l10n.batchSubjectOptional : l10n.batchSubjectLabel,
                    hint: namedFirst ? l10n.batchSubjectOptionalHint : l10n.batchSubjectHint,
                    helper: _editing ? l10n.batchSubjectLocked : null,
                  ),
                  if (!_editing) ...<Widget>[
                    if (isNewSubject)
                      Padding(
                        padding: const EdgeInsets.only(top: BhorSpace.s8),
                        child: Row(
                          children: <Widget>[
                            Icon(BhorIcons.addCircle, size: 18, color: th.colors.accent),
                            const SizedBox(width: BhorSpace.s8),
                            Expanded(
                              child: Text(
                                l10n.batchSubjectNew(typed),
                                style: th.type.body.copyWith(color: th.colors.text2),
                              ),
                            ),
                          ],
                        ),
                      ),
                    const SizedBox(height: 8),
                    if (subjects.isNotEmpty) ...<Widget>[
                      Text(l10n.batchSubjectPick, style: th.type.label.copyWith(color: th.colors.text2)),
                      const SizedBox(height: 4),
                      chips(<String>[for (final Subject s in subjects) s.name]),
                    ] else ...<Widget>[
                      Text(l10n.batchSubjectSuggest, style: th.type.label.copyWith(color: th.colors.text2)),
                      const SizedBox(height: 4),
                      chips(suggestions),
                    ],
                  ],
                  if (showSubject) const SizedBox(height: 16),
                  if (!namedFirst) ...<Widget>[nameField, const SizedBox(height: 16)],
                  // Several places: where it meets (slips and reminders use
                  // that place's name, phone and address).
                  if (manyPlaces) ...<Widget>[
                    _placeSelect(context),
                    const SizedBox(height: 16),
                  ],
                  if (_editing)
                    BhorCard(
                      padding: EdgeInsets.zero,
                      child: BhorListRow(
                        leading: const Icon(BhorIcons.clock),
                        title: l10n.batchEditSchedule,
                        trailing: const Icon(BhorIcons.chevronRight),
                        divider: false,
                        onTap: () => widget.embedded
                            ? showSlotEditorPanel(context, batchId: widget.batchId!)
                            : context.push(Routes.batchSlots(widget.batchId!)),
                      ),
                    )
                  else ...<Widget>[
                    Semantics(
                      header: true,
                      child: Text(l10n.batchScheduleLabel, style: th.type.heading),
                    ),
                    const SizedBox(height: 8),
                    // Admission: weekly days are optional.
                    if (admission) ...<Widget>[
                      _noFixedDaysRow(context),
                      if (!_noFixedDays) const SizedBox(height: 8),
                    ],
                    if (!_noDays)
                    buildSlots(
                      context,
                      initial: _slots,
                      onChanged: (List<SlotDraft> s) => _defer(() => _slots = s),
                      batchId: null,
                      onCheck: (SlotCheckResult r) => _defer(() => _check = r),
                    ),
                  ],
                  const SizedBox(height: 16),
                  if (admission) ...<Widget>[
                    _paySection(context),
                    const SizedBox(height: 16),
                  ] else ...<Widget>[
                  BhorTextField(
                    key: const Key('batch-form-fee'),
                    controller: _fee,
                    keyboardType: TextInputType.number,
                    inputFormatters: <TextInputFormatter>[DigitsFormatter(context.fmt)],
                    textInputAction: TextInputAction.next,
                    label: l10n.batchFeeLabel,
                    prefix: Text('৳ ', style: th.type.body.copyWith(color: th.colors.text2)),
                    error: _feeError(),
                    helper: _feeError() == null ? l10n.batchFeeBlankHelp : null,
                    tabular: true,
                  ),
                  const SizedBox(height: 16),
                  Semantics(
                    header: true,
                    child: Text(l10n.batchBillingTitle, style: th.type.heading),
                  ),
                  const SizedBox(height: 8),
                  BillingCards(value: _billing, onChanged: (BillingType t) => setState(() => _billing = t)),
                  const SizedBox(height: 16),
                  ],
                  if (tuition && !_editing) ...<Widget>[
                    TuitionStudentsField(draft: _students),
                    const SizedBox(height: 16),
                  ],
                  BhorTextField(
                    controller: _notes,
                    minLines: 1,
                    maxLines: 3,
                    label: l10n.commonNotes,
                  ),
                  if (_error != null) ...<Widget>[
                    const SizedBox(height: BhorSpace.s16),
                    BatchNotice(text: _error!),
                  ],
    ];
                final Widget saveBar = Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    BhorButton(
                      label: l10n.commonSave,
                      expand: true,
                      loading: _saving,
                      onPressed: reason == null && !_saving ? _save : null,
                      disabledReason: reason,
                    ),
                    if (reason != null)
                      Padding(
                        padding: const EdgeInsets.only(top: BhorSpace.s8),
                        child: Text(
                          reason,
                          textAlign: TextAlign.center,
                          style: th.type.meta,
                        ),
                      ),
                  ],
                );

    if (widget.embedded) {
      widget.footerSlot?.publish(saveBar, alive: () => mounted);
      return Padding(
        padding: const EdgeInsets.fromLTRB(BhorSpace.s16, BhorSpace.s4, BhorSpace.s16, BhorSpace.s16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: items,
        ),
      );
    }

    return Column(
      children: <Widget>[
        Expanded(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: ListView(
                padding: EdgeInsets.fromLTRB(g, 8, g, 24),
                children: items,
              ),
            ),
          ),
        ),
        DecoratedBox(
          decoration: BoxDecoration(
            color: th.colors.surface,
            border: Border(top: BorderSide(color: th.colors.line)),
          ),
          child: Padding(
            padding: EdgeInsets.fromLTRB(g, BhorSpace.s12, g, BhorSpace.s12),
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: saveBar,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
