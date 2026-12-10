// The holiday panel (v1.1 item 5): add or edit one stored holiday. Date range,
// an optional reason, "Applies to" (Everything · All batches · All private
// tuitions · Pick...) and a live line saying how many classes it cancels.
// Pick lists the batches and tuitions (grouped by centre when there are
// several, with select all per group). Opened from Settings > Holidays and
// from a batch's menu (batchId preselects that batch).

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:attendance_alamin/app/ds/ds.dart';
import 'package:attendance_alamin/app/l10n/error_text.dart';
import 'package:attendance_alamin/app/l10n/l10n_x.dart';
import 'package:attendance_alamin/app/providers/core_providers.dart';
import 'package:attendance_alamin/app/providers/schedule_providers.dart';
import 'package:attendance_alamin/app/widgets/chip_wrap.dart';
import 'package:attendance_alamin/core/time/date_range.dart';
import 'package:attendance_alamin/core/time/local_date.dart';
import 'package:attendance_alamin/data/repositories/place_providers.dart';
import 'package:attendance_alamin/data/repositories/structure_providers.dart';
import 'package:attendance_alamin/domain/models/batch.dart';
import 'package:attendance_alamin/domain/models/enums.dart';
import 'package:attendance_alamin/domain/models/holiday.dart';
import 'package:attendance_alamin/domain/models/place.dart';
import 'package:attendance_alamin/domain/models/subject.dart';
import 'package:attendance_alamin/domain/schedule/schedule_models.dart';
import 'package:attendance_alamin/features/batches/controllers/batch_providers.dart';
import 'package:attendance_alamin/features/batches/widgets/batch_format.dart';
import 'package:attendance_alamin/features/batches/widgets/panel_footer.dart';
import 'package:attendance_alamin/features/extras/controllers/holiday_logic.dart';

/// Who a holiday applies to (the chips of the form).
enum HolidayApplies { everything, batches, tuitions, pick }

/// Opens the holiday panel: a new holiday, [holiday] to edit, or a new one
/// with [batchId] preselected under Pick. Shows a toast with the result when
/// it was saved.
Future<void> showHolidayPanel(BuildContext context, {Holiday? holiday, String? batchId}) async {
  final PanelFooterSlot slot = PanelFooterSlot();
  final ValueNotifier<bool> dirty = ValueNotifier<bool>(false);
  final String title = holiday == null ? context.l10n.extraHolTitleNew : context.l10n.extraHolTitleEdit;
  final String? message = await showBhorPanel<String>(
    context,
    title: title,
    kind: BhorPanelKind.form,
    expand: true,
    footer: slot.build,
    dirty: dirty,
    builder: (BuildContext c) => HolidayForm(holiday: holiday, batchId: batchId, footerSlot: slot, dirty: dirty),
  );
  if (message != null && context.mounted) {
    BhorToast.show(context, message: message, duration: const Duration(seconds: 5));
  }
}

class HolidayForm extends ConsumerStatefulWidget {
  const HolidayForm({super.key, this.holiday, this.batchId, required this.footerSlot, required this.dirty});

  /// The holiday being edited; null = a new one.
  final Holiday? holiday;

  /// A batch or tuition to tick under Pick on a new holiday.
  final String? batchId;
  final PanelFooterSlot footerSlot;
  final ValueNotifier<bool> dirty;

  @override
  ConsumerState<HolidayForm> createState() => _HolidayFormState();
}

class _HolidayFormState extends ConsumerState<HolidayForm> {
  final TextEditingController _reason = TextEditingController();
  late LocalDate _start;
  late LocalDate _end;
  late HolidayApplies _applies;
  Set<String> _picked = <String>{};

  // What the form started from, to tell a change.
  late final LocalDate _seedStart;
  late final LocalDate _seedEnd;
  late final HolidayApplies _seedApplies;
  late final Set<String> _seedPicked;
  late final String _seedReason;

  int? _count;
  int _batchCount = 0;
  int _token = 0;
  bool _busy = false;
  String? _error;

  bool get _editing => widget.holiday != null;

  @override
  void initState() {
    super.initState();
    final Holiday? h = widget.holiday;
    final LocalDate today = ref.read(todayProvider);
    if (h != null) {
      _start = h.start;
      _end = h.end;
      _reason.text = h.reason ?? '';
      _applies = switch (h.scope) {
        HolidayScope.all => HolidayApplies.everything,
        HolidayScope.batches => HolidayApplies.batches,
        HolidayScope.tuitions => HolidayApplies.tuitions,
        HolidayScope.custom => HolidayApplies.pick,
      };
      _picked = Set<String>.of(h.batchIds);
    } else {
      _start = today;
      _end = today;
      final String? preset = widget.batchId;
      _applies = preset != null ? HolidayApplies.pick : HolidayApplies.everything;
      if (preset != null) _picked = <String>{preset};
    }
    _seedStart = _start;
    _seedEnd = _end;
    _seedApplies = _applies;
    _seedPicked = Set<String>.of(_picked);
    _seedReason = _reason.text;
    WidgetsBinding.instance.addPostFrameCallback((_) => _refresh());
  }

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  HolidayScope get _scope => switch (_applies) {
        HolidayApplies.everything => HolidayScope.all,
        HolidayApplies.batches => HolidayScope.batches,
        HolidayApplies.tuitions => HolidayScope.tuitions,
        HolidayApplies.pick => HolidayScope.custom,
      };

  bool get _rangeOk => !DateRange(_start, _end).isEmpty;

  /// Picked ids that still exist (a batch archived since is dropped).
  Set<String> _livePicked() {
    final List<Batch>? live = ref.read(batchLiveBatchesProvider).value;
    if (live == null) return _picked;
    final Set<String> ids = <String>{for (final Batch b in live) b.id};
    return <String>{for (final String id in _picked) if (ids.contains(id)) id};
  }

  HolidayDraft? _draft() {
    if (!_rangeOk) return null;
    final Set<String> ids = _applies == HolidayApplies.pick ? _livePicked() : const <String>{};
    if (_applies == HolidayApplies.pick && ids.isEmpty) return null;
    final String reason = _reason.text.trim();
    return HolidayDraft(
      start: _start,
      end: _end,
      scope: _scope,
      reason: reason.isEmpty ? null : reason,
      batchIds: ids,
    );
  }

  Future<void> _refresh() async {
    final HolidayDraft? draft = _draft();
    final int token = ++_token;
    if (draft == null) {
      if (mounted) setState(() => _count = null);
      return;
    }
    try {
      final int n = await ref.read(holidaysRepositoryProvider).previewCount(draft, replacingId: widget.holiday?.id);
      final List<BatchSchedule> all = await ref.read(schedulesProvider.future);
      if (!mounted || token != _token) return;
      final List<BatchSchedule> covered = <BatchSchedule>[
        for (final BatchSchedule s in all)
          if (holidayCovers(draft.scope, draft.batchIds, s.batch)) s,
      ];
      final int batches = previewCancel(covered, DateRange(draft.start, draft.end)).batches;
      setState(() {
        _count = n;
        _batchCount = n == 0 ? 0 : (batches == 0 ? 1 : batches);
      });
    } on Object {
      if (mounted && token == _token) setState(() => _count = null);
    }
  }

  void _changed(VoidCallback fn) {
    setState(() {
      _error = null;
      fn();
    });
    _refresh();
  }

  bool _isDirty() =>
      _start != _seedStart ||
      _end != _seedEnd ||
      _applies != _seedApplies ||
      _reason.text.trim() != _seedReason.trim() ||
      _picked.length != _seedPicked.length ||
      !_picked.containsAll(_seedPicked);

  void _syncDirty() {
    final bool now = _isDirty();
    if (widget.dirty.value == now) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.dirty.value != now) widget.dirty.value = now;
    });
  }

  DateTime _dt(LocalDate d) => DateTime(d.year, d.month, d.day);

  Future<void> _pickDate({required bool start, required BuildContext anchor}) async {
    final LocalDate today = ref.read(todayProvider);
    final DateTime first = _dt(today.addDays(-800));
    final DateTime last = _dt(today.addDays(800));
    DateTime initial = _dt(start ? _start : _end);
    if (initial.isBefore(first)) initial = first;
    if (initial.isAfter(last)) initial = last;
    final DateTime? picked = await showBhorDatePicker(
      context,
      anchor: anchor,
      initialDate: initial,
      firstDate: first,
      lastDate: last,
      weekStart: ref.read(weekStartProvider).value ?? DateTime.saturday,
      today: _dt(today),
    );
    if (picked == null || !mounted) return;
    final LocalDate d = LocalDate(picked.year, picked.month, picked.day);
    _changed(() {
      if (start) {
        _start = d;
        // Keep the range valid while the start moves forward.
        if (_end.isBefore(d)) _end = d;
      } else {
        _end = d;
      }
    });
  }

  Future<void> _save() async {
    final HolidayDraft? draft = _draft();
    if (draft == null || _busy) return;
    final l10n = context.l10n;
    final fmt = context.fmt;
    final repo = ref.read(holidaysRepositoryProvider);
    final NavigatorState nav = Navigator.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final String id;
      if (_editing) {
        id = widget.holiday!.id;
        await repo.update(id, draft);
      } else {
        id = await repo.create(draft);
      }
      final int n = await repo.cancelledCount(id);
      if (!mounted) return;
      widget.dirty.value = false;
      nav.pop<String>(l10n.extraHolSaved(fmt.digits(n.toString())));
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = errorText(l10n, e);
      });
    }
  }

  String _batchTitle(Batch b, Map<String, String> subjects) {
    final String label = batchLabel(context.l10n, subjects[b.subjectId] ?? '', b.name);
    return b.isTuition ? '$label · ${context.l10n.batchPrivateTag}' : label;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final fmt = context.fmt;
    final BhorThemeData th = context.bhor;
    // Keep the schedules listened: _refresh reads schedulesProvider.future, which
    // only completes while something watches it (same as the roll call screen).
    ref.watch(schedulesProvider);
    _syncDirty();

    final bool rangeOk = _rangeOk;
    final bool pickEmpty = _applies == HolidayApplies.pick && _livePicked().isEmpty;
    final String? problem = !rangeOk
        ? l10n.extraHolidayRangeInvalid
        : (pickEmpty ? l10n.extraHolPickNone : null);

    final int? count = _count;
    final String previewText = problem ?? (count == null
        ? ''
        : (count == 0
            ? l10n.extraHolidayPreviewNone
            : l10n.extraHolidayPreview(fmt.digits(count.toString()), fmt.digits(_batchCount.toString()))));

    widget.footerSlot.publish(
      BhorButton(
        key: const ValueKey<String>('holiday-save'),
        label: _editing ? l10n.commonSave : l10n.extraHolSave,
        expand: true,
        loading: _busy,
        onPressed: problem == null && !_busy ? _save : null,
        disabledReason: problem,
      ),
      alive: () => mounted,
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(BhorSpace.s16, BhorSpace.s4, BhorSpace.s16, BhorSpace.s16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          LayoutBuilder(builder: (BuildContext context, BoxConstraints c) {
            final Widget a = Builder(
              builder: (BuildContext bc) => _DateTile(
                key: const ValueKey<String>('holiday-from'),
                label: l10n.extraHolidayFrom,
                value: fmt.date(_start),
                onTap: () => _pickDate(start: true, anchor: bc),
              ),
            );
            final Widget b = Builder(
              builder: (BuildContext bc) => _DateTile(
                key: const ValueKey<String>('holiday-to'),
                label: l10n.extraHolidayTo,
                value: fmt.date(_end),
                onTap: () => _pickDate(start: false, anchor: bc),
              ),
            );
            if (c.maxWidth >= 380) {
              return Row(children: <Widget>[
                Expanded(child: a),
                const SizedBox(width: BhorSpace.s12),
                Expanded(child: b),
              ]);
            }
            return Column(children: <Widget>[a, const SizedBox(height: BhorSpace.s12), b]);
          }),
          if (rangeOk) ...<Widget>[
            const SizedBox(height: BhorSpace.s8),
            Text(l10n.extraHolidayDays(fmt.digits(DateRange(_start, _end).length.toString())), style: th.type.meta),
          ],
          const SizedBox(height: BhorSpace.s16),
          BhorTextField(
            key: const ValueKey<String>('holiday-reason'),
            controller: _reason,
            maxLength: 60,
            label: l10n.extraHolidayReason,
            onChanged: (_) => _changed(() {}),
          ),
          const SizedBox(height: BhorSpace.s4),
          ChipWrap(
            spacing: BhorSpace.s8,
            runSpacing: BhorSpace.s4,
            children: <Widget>[
              for (final String r in <String>[
                l10n.extraHolidayReasonEid,
                l10n.extraHolidayReasonExam,
                l10n.extraHolidayReasonHartal,
              ])
                BhorChip(
                  label: r,
                  selected: _reason.text == r,
                  onSelected: (bool _) => _changed(() => _reason.text = r),
                ),
            ],
          ),
          const SizedBox(height: BhorSpace.s20),
          Text(l10n.extraHolAppliesTo, style: th.type.heading),
          const SizedBox(height: BhorSpace.s8),
          Wrap(
            key: const ValueKey<String>('holiday-applies'),
            spacing: BhorSpace.s8,
            runSpacing: BhorSpace.s8,
            children: <Widget>[
              for (final (HolidayApplies a, String label) in <(HolidayApplies, String)>[
                (HolidayApplies.everything, l10n.extraHolScopeAll),
                (HolidayApplies.batches, l10n.extraHolScopeBatches),
                (HolidayApplies.tuitions, l10n.extraHolScopeTuitions),
                (HolidayApplies.pick, l10n.extraHolScopePick),
              ])
                BhorChip(
                  key: ValueKey<String>('holiday-applies-${a.name}'),
                  label: label,
                  selected: _applies == a,
                  onSelected: (bool _) => _changed(() => _applies = a),
                ),
            ],
          ),
          if (_applies == HolidayApplies.pick) ...<Widget>[
            const SizedBox(height: BhorSpace.s12),
            _pickList(context),
          ],
          const SizedBox(height: BhorSpace.s16),
          BhorCard(
            child: Semantics(
              liveRegion: true,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Icon(
                    problem != null ? BhorIcons.warning : BhorIcons.holiday,
                    color: problem != null ? th.colors.warn : th.colors.accent,
                  ),
                  const SizedBox(width: BhorSpace.s12),
                  Expanded(
                    child: Text(
                      previewText,
                      key: const ValueKey<String>('holiday-preview'),
                      style: th.type.bodyStrong,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (_error != null) ...<Widget>[
            const SizedBox(height: BhorSpace.s8),
            Text(_error!, style: th.type.body.copyWith(color: th.colors.danger)),
          ],
        ],
      ),
    );
  }

  // ---- Pick ----

  Widget _pickList(BuildContext context) {
    final l10n = context.l10n;
    final fmt = context.fmt;
    final BhorThemeData th = context.bhor;
    final List<Batch> batches = ref.watch(batchLiveBatchesProvider).value ?? const <Batch>[];
    final Map<String, String> subjects = <String, String>{
      for (final Subject s in ref.watch(batchSubjectsProvider).value ?? const <Subject>[]) s.id: s.name,
    };
    if (batches.isEmpty) {
      return Text(l10n.extraHolNoBatches, style: th.type.body.copyWith(color: th.colors.text2));
    }
    final bool many = ref.watch(hasManyPlacesProvider);
    final List<Place> places = ref.watch(allPlacesProvider).value ?? const <Place>[];

    // (title or null, batches) per group.
    final List<(String?, List<Batch>)> groups = <(String?, List<Batch>)>[];
    if (!many) {
      groups.add((null, batches));
    } else {
      final Set<String> used = <String>{};
      final List<Place> ordered = <Place>[
        ...places.where((Place p) => !p.archived),
        ...places.where((Place p) => p.archived),
      ];
      for (final Place p in ordered) {
        final List<Batch> inPlace = <Batch>[for (final Batch b in batches) if (b.placeId == p.id) b];
        if (inPlace.isEmpty) continue;
        used.add(p.id);
        groups.add((p.name, inPlace));
      }
      final List<Batch> rest = <Batch>[for (final Batch b in batches) if (!used.contains(b.placeId)) b];
      if (rest.isNotEmpty) groups.add((places.isNotEmpty ? places.first.name : '', rest));
    }

    return Column(
      key: const ValueKey<String>('holiday-pick'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        for (int g = 0; g < groups.length; g++) ...<Widget>[
          if (g > 0) const SizedBox(height: BhorSpace.s12),
          _group(
            context,
            index: g,
            title: groups[g].$1 ?? l10n.extraHolPickedCount(fmt.digits(_picked.length.toString())),
            items: groups[g].$2,
            subjects: subjects,
          ),
        ],
      ],
    );
  }

  Widget _group(
    BuildContext context, {
    required int index,
    required String title,
    required List<Batch> items,
    required Map<String, String> subjects,
  }) {
    final l10n = context.l10n;
    final BhorThemeData th = context.bhor;
    final bool all = items.every((Batch b) => _picked.contains(b.id));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(child: Text(title, style: th.type.bodyStrong)),
            const SizedBox(width: BhorSpace.s8),
            BhorButton(
              key: ValueKey<String>('holiday-group-all-$index'),
              label: all ? l10n.extraHolSelectNone : l10n.extraHolSelectAll,
              variant: BhorButtonVariant.ghost,
              size: BhorButtonSize.sm,
              onPressed: () => _changed(() {
                for (final Batch b in items) {
                  if (all) {
                    _picked.remove(b.id);
                  } else {
                    _picked.add(b.id);
                  }
                }
              }),
            ),
          ],
        ),
        for (final Batch b in items)
          BhorCheckbox(
            key: ValueKey<String>('holiday-pick-${b.id}'),
            value: _picked.contains(b.id),
            label: _batchTitle(b, subjects),
            onChanged: (bool on) => _changed(() {
              if (on) {
                _picked.add(b.id);
              } else {
                _picked.remove(b.id);
              }
            }),
          ),
      ],
    );
  }
}

class _DateTile extends StatelessWidget {
  const _DateTile({super.key, required this.label, required this.value, required this.onTap});

  final String label;
  final String value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final BhorThemeData b = context.bhor;
    return BhorPressable(
      onTap: onTap,
      semanticLabel: '$label, $value',
      excludeChildSemantics: true,
      builder: (BuildContext context, BhorStates s) => AnimatedContainer(
        duration: BhorMotion.of(context, BhorMotion.fast),
        curve: BhorMotion.ease,
        constraints: const BoxConstraints(minHeight: BhorSize.field),
        padding: const EdgeInsets.symmetric(horizontal: BhorSpace.s16, vertical: BhorSpace.s8),
        decoration: BoxDecoration(
          color: s.hovered || s.pressed ? b.colors.soft2 : b.colors.soft,
          borderRadius: BorderRadius.circular(BhorRadius.control),
        ),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(label, style: b.type.caption),
                  Text(value, style: b.type.body),
                ],
              ),
            ),
            Icon(BhorIcons.calendar, size: 18, color: b.colors.accent),
          ],
        ),
      ),
    );
  }
}
