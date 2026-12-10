// The attendance report panel (feedback v1.1 items 13 and 4): pick one or
// more batches / tuitions (grouped by centre with 2+ centres, "select all"
// per centre), a month range or a whole year, choose Excel or CSV, then save
// or share the file. The file itself is built by
// `controllers/attendance_report.dart`.

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:attendance_alamin/app/ds/ds.dart';
import 'package:attendance_alamin/app/l10n/l10n_x.dart';
import 'package:attendance_alamin/core/time/year_month.dart';
import 'package:attendance_alamin/data/backup/backup_files.dart';
import 'package:attendance_alamin/data/backup/backup_providers.dart';
import 'package:attendance_alamin/data/repositories/people_providers.dart';
import 'package:attendance_alamin/data/repositories/place_providers.dart';
import 'package:attendance_alamin/data/repositories/structure_providers.dart';
import 'package:attendance_alamin/domain/models/batch.dart';
import 'package:attendance_alamin/domain/models/place.dart';
import 'package:attendance_alamin/features/extras/controllers/attendance_report.dart';
import 'package:attendance_alamin/features/extras/controllers/extra_providers.dart';

/// Opens the panel for [month]; [batchId] preselects that batch / tuition
/// (otherwise every batch starts selected).
Future<void> openAttendanceReportSheet(
  BuildContext context, {
  required YearMonth month,
  String? batchId,
}) {
  return showBhorPanel<void>(
    context,
    title: context.l10n.extraAttRepTitle,
    kind: BhorPanelKind.confirm,
    scroll: false,
    builder: (BuildContext ctx) => AttendanceReportSheet(initialMonth: month, initialBatchId: batchId),
  );
}

enum _ReportFormat { xlsx, csv }

class AttendanceReportSheet extends ConsumerStatefulWidget {
  const AttendanceReportSheet({super.key, required this.initialMonth, this.initialBatchId, this.files});

  final YearMonth initialMonth;
  final String? initialBatchId;

  /// Test seam; defaults to `backupFilesProvider`.
  final BackupFiles? files;

  @override
  ConsumerState<AttendanceReportSheet> createState() => _AttendanceReportSheetState();
}

class _AttendanceReportSheetState extends ConsumerState<AttendanceReportSheet> {
  late YearMonth _from = widget.initialMonth;
  late YearMonth _to = widget.initialMonth;

  /// The picked batch ids; null = every batch (until the teacher touches the list).
  late Set<String>? _picked = widget.initialBatchId == null ? null : <String>{widget.initialBatchId!};
  _ReportFormat _format = _ReportFormat.xlsx;
  bool _busy = false;

  List<YearMonth> get _months {
    final List<YearMonth> out = <YearMonth>[];
    for (YearMonth m = _from; !m.isAfter(_to); m = m.addMonths(1)) {
      out.add(m);
    }
    return out;
  }

  /// The picked ids that still exist in [all] (a copy, safe to change).
  Set<String> _effective(List<Batch> all) {
    final Set<String> ids = <String>{for (final Batch b in all) b.id};
    final Set<String>? picked = _picked;
    return picked == null ? ids : (<String>{...picked}..retainAll(ids));
  }

  void _setFrom(YearMonth m) => setState(() {
        _from = m;
        if (_to.isBefore(m)) _to = m;
      });

  void _setTo(YearMonth m) => setState(() {
        _to = m;
        if (_from.isAfter(m)) _from = m;
      });

  void _wholeYear() => setState(() {
        _from = YearMonth(_from.year, 1);
        _to = YearMonth(_from.year, 12);
      });

  void _toggle(List<Batch> all, String id) {
    final Set<String> now = _effective(all);
    if (!now.remove(id)) now.add(id);
    setState(() => _picked = now);
  }

  /// Select all / clear for the batches of one centre.
  void _toggleGroup(List<Batch> all, List<Batch> group) {
    final Set<String> now = _effective(all);
    final bool every = group.every((Batch b) => now.contains(b.id));
    for (final Batch b in group) {
      if (every) {
        now.remove(b.id);
      } else {
        now.add(b.id);
      }
    }
    setState(() => _picked = now);
  }

  Future<void> _run({required bool share, required List<Batch> all}) async {
    if (_busy) return;
    final l10n = context.l10n;
    final fmt = context.fmt;
    final BackupFiles files = widget.files ?? ref.read(backupFilesProvider);
    final Set<String> ids = _effective(all);
    if (ids.isEmpty) return;
    setState(() => _busy = true);
    try {
      // Place names only; a failure here must never stop the export.
      List<Place> places = const <Place>[];
      try {
        places = await ref.read(placesRepositoryProvider).getAll(includeArchived: true);
      } on Object {
        places = const <Place>[];
      }
      final List<YearMonth> months = _months;
      final AttendanceReport report = await loadAttendanceReportFor(
        months: months,
        monthTextOf: fmt.monthYear,
        labels: AttendanceReportLabels.fromL10n(l10n, fmt),
        batches: ref.read(batchesRepositoryProvider),
        students: ref.read(studentsRepositoryProvider),
        enrollments: ref.read(enrollmentsRepositoryProvider),
        attendance: ref.read(attendanceRepositoryProvider),
        places: places,
        // Everything picked = no filter, so the file is simply "all".
        batchIds: ids.length == all.length ? const <String>{} : ids,
      );
      if (report.sheets.isEmpty) {
        if (mounted) BhorToast.show(context, message: l10n.extraAttRepEmpty, tone: BhorTone.warn);
        return;
      }
      final bool xlsx = _format == _ReportFormat.xlsx;
      final bytes = xlsx ? buildAttendanceXlsx(report.sheets) : attendanceCsvBytes(report.sheets);
      final String fileName = attendanceReportFileNameFor(
        name: report.title,
        months: months,
        ext: xlsx ? 'xlsx' : 'csv',
      );
      if (share) {
        await files.share(bytes, fileName: fileName);
      } else {
        final bool saved = await files.save(bytes, fileName: fileName);
        if (saved && mounted) BhorToast.show(context, message: l10n.extraCsvSaved, tone: BhorTone.ok);
      }
    } on Object {
      if (mounted) BhorToast.show(context, message: l10n.extraCsvFailed, tone: BhorTone.danger);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _batchList(BuildContext context, List<Batch> all, List<Place> places, bool manyPlaces) {
    final l10n = context.l10n;
    final fmt = context.fmt;
    final BhorThemeData b = context.bhor;
    final Set<String> picked = _effective(all);
    final List<({Place? place, List<Batch> batches})> groups = <({Place? place, List<Batch> batches})>[];
    if (manyPlaces) {
      final List<Place> ordered = <Place>[...places]..sort((Place a, Place c) => a.sortOrder.compareTo(c.sortOrder));
      final Set<String> known = <String>{for (final Place p in ordered) p.id};
      for (final Place p in ordered) {
        final List<Batch> mine = <Batch>[
          for (final Batch x in all)
            if (x.placeId == p.id) x,
        ];
        if (mine.isNotEmpty) groups.add((place: p, batches: mine));
      }
      final List<Batch> rest = <Batch>[
        for (final Batch x in all)
          if (!known.contains(x.placeId)) x,
      ];
      if (rest.isNotEmpty) groups.add((place: null, batches: rest));
    } else {
      groups.add((place: null, batches: all));
    }
    return Column(
      key: const ValueKey<String>('attrep-batch'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(child: Text(l10n.extraAttRepBatchLabel, style: b.type.heading)),
            const SizedBox(width: BhorSpace.s8),
            Flexible(
              child: Text(
                l10n.extraAttRepSelected(fmt.number(picked.length), fmt.number(all.length)),
                key: const ValueKey<String>('attrep-count'),
                textAlign: TextAlign.end,
                style: b.type.meta,
              ),
            ),
          ],
        ),
        for (final ({Place? place, List<Batch> batches}) g in groups) ...<Widget>[
          if (manyPlaces || g.batches.length > 1)
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    manyPlaces ? (g.place?.name ?? '') : '',
                    style: b.type.bodyStrong.copyWith(color: b.colors.text2),
                  ),
                ),
                BhorButton(
                  key: ValueKey<String>('attrep-group-${g.place?.id ?? 'all'}'),
                  label: g.batches.every((Batch x) => picked.contains(x.id))
                      ? l10n.extraAttRepClear
                      : l10n.extraAttRepSelectAll,
                  size: BhorButtonSize.sm,
                  variant: BhorButtonVariant.ghost,
                  onPressed: () => _toggleGroup(all, g.batches),
                ),
              ],
            ),
          for (final Batch x in g.batches)
            BhorCheckbox(
              key: ValueKey<String>('attrep-batch-${x.id}'),
              value: picked.contains(x.id),
              label: x.name,
              onChanged: (bool _) => _toggle(all, x.id),
            ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final fmt = context.fmt;
    final BhorThemeData b = context.bhor;
    final List<Place> places = ref.watch(placesProvider).value ?? const <Place>[];
    final bool manyPlaces = ref.watch(hasManyPlacesProvider);
    // Admission batches have no students, so they are not offered.
    final List<Batch> all = <Batch>[
      for (final Batch x in ref.watch(extraReportBatchesProvider).value ?? const <Batch>[])
        if (!x.isAdmission) x,
    ];
    final int pickedCount = _effective(all).length;
    final YearMonth anchor = widget.initialMonth;
    final List<YearMonth> choices = <YearMonth>[
      for (int i = -36; i <= 12; i++) anchor.addMonths(i),
      if (_from.isBefore(anchor.addMonths(-36))) _from,
      if (_to.isAfter(anchor.addMonths(12))) _to,
    ]..sort();
    List<BhorOption<YearMonth>> options() => <BhorOption<YearMonth>>[
          for (final YearMonth m in choices) BhorOption<YearMonth>(m, fmt.monthYear(m)),
        ];

    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          _batchList(context, all, places, manyPlaces),
          const SizedBox(height: BhorSpace.s16),
          Text(
            _from == _to
                ? l10n.extraCsvMonthLine(fmt.monthYear(_from))
                : l10n.extraAttRepPeriod(fmt.monthYear(_from), fmt.monthYear(_to)),
            key: const ValueKey<String>('attrep-month'),
            style: b.type.heading,
          ),
          const SizedBox(height: BhorSpace.s8),
          BhorSelect<YearMonth>(
            key: const ValueKey<String>('attrep-from'),
            label: l10n.extraAttRepFrom,
            value: _from,
            options: options(),
            onChanged: _setFrom,
          ),
          const SizedBox(height: BhorSpace.s12),
          BhorSelect<YearMonth>(
            key: const ValueKey<String>('attrep-to'),
            label: l10n.extraAttRepTo,
            value: _to,
            options: options(),
            onChanged: _setTo,
          ),
          const SizedBox(height: BhorSpace.s8),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: BhorChip(
              key: const ValueKey<String>('attrep-year'),
              label: l10n.extraAttRepWholeYear(fmt.digits(_from.year.toString())),
              selected: isWholeYear(_months),
              onSelected: (bool _) => _wholeYear(),
            ),
          ),
          const SizedBox(height: BhorSpace.s12),
          BhorSegmented<_ReportFormat>(
            key: const ValueKey<String>('attrep-format'),
            value: _format,
            segments: <BhorSegment<_ReportFormat>>[
              BhorSegment<_ReportFormat>(_ReportFormat.xlsx, l10n.extraAttRepExcel),
              BhorSegment<_ReportFormat>(_ReportFormat.csv, l10n.extraAttRepCsv),
            ],
            onChanged: (_ReportFormat f) => setState(() => _format = f),
          ),
          const SizedBox(height: BhorSpace.s8),
          Text(l10n.extraAttRepNote, style: b.type.meta),
          if (pickedCount == 0)
            Padding(
              padding: const EdgeInsets.only(top: BhorSpace.s8),
              child: Text(
                l10n.extraAttRepNoneSelected,
                key: const ValueKey<String>('attrep-none'),
                style: b.type.meta.copyWith(color: b.colors.danger),
              ),
            ),
          const SizedBox(height: BhorSpace.s16),
          Wrap(
            spacing: BhorSpace.s8,
            runSpacing: BhorSpace.s8,
            alignment: WrapAlignment.end,
            children: <Widget>[
              BhorButton(
                key: const ValueKey<String>('attrep-share'),
                variant: BhorButtonVariant.secondary,
                icon: BhorIcons.share,
                label: l10n.extraCsvShare,
                onPressed: (_busy || pickedCount == 0) ? null : () => _run(share: true, all: all),
              ),
              BhorButton(
                key: const ValueKey<String>('attrep-save'),
                icon: BhorIcons.backupDown,
                label: l10n.extraCsvSave,
                loading: _busy,
                onPressed: (_busy || pickedCount == 0) ? null : () => _run(share: false, all: all),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
