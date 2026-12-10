// The attendance report panel (feedback v1.1 item 13): pick a month, a place
// (only with 2+ places) and one batch / tuition or "all", choose Excel or CSV,
// then save or share the file. The file itself is built by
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

/// Opens the panel for [month]; [batchId] preselects that batch / tuition.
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
  late YearMonth _month = widget.initialMonth;
  late String _batchId = widget.initialBatchId ?? '';
  String _placeId = '';
  _ReportFormat _format = _ReportFormat.xlsx;
  bool _busy = false;

  Future<void> _run({required bool share}) async {
    if (_busy) return;
    final l10n = context.l10n;
    final fmt = context.fmt;
    final BackupFiles files = widget.files ?? ref.read(backupFilesProvider);
    setState(() => _busy = true);
    try {
      // Place names only; a failure here must never stop the export.
      List<Place> places = const <Place>[];
      try {
        places = await ref.read(placesRepositoryProvider).getAll(includeArchived: true);
      } on Object {
        places = const <Place>[];
      }
      final AttendanceReport report = await loadAttendanceReport(
        month: _month,
        monthText: fmt.monthYear(_month),
        labels: AttendanceReportLabels.fromL10n(l10n, fmt),
        batches: ref.read(batchesRepositoryProvider),
        students: ref.read(studentsRepositoryProvider),
        enrollments: ref.read(enrollmentsRepositoryProvider),
        attendance: ref.read(attendanceRepositoryProvider),
        places: places,
        placeId: _placeId.isEmpty ? null : _placeId,
        batchId: _batchId.isEmpty ? null : _batchId,
      );
      if (report.sheets.isEmpty) {
        if (mounted) BhorToast.show(context, message: l10n.extraAttRepEmpty, tone: BhorTone.warn);
        return;
      }
      final bool xlsx = _format == _ReportFormat.xlsx;
      final bytes = xlsx ? buildAttendanceXlsx(report.sheets) : attendanceCsvBytes(report.sheets);
      final String fileName = attendanceReportFileName(
        name: report.title,
        month: _month,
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

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final fmt = context.fmt;
    final BhorThemeData b = context.bhor;
    final List<Place> places = ref.watch(placesProvider).value ?? const <Place>[];
    final bool manyPlaces = ref.watch(hasManyPlacesProvider);
    final List<Batch> everyBatch = ref.watch(extraReportBatchesProvider).value ?? const <Batch>[];
    final List<Batch> batches = <Batch>[
      for (final Batch x in everyBatch)
        if (_placeId.isEmpty || x.placeId == _placeId) x,
    ];
    final String batchValue = batches.any((Batch x) => x.id == _batchId) ? _batchId : '';

    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              BhorIconButton(
                key: const ValueKey<String>('attrep-prev-month'),
                icon: BhorIcons.chevronLeft,
                semanticLabel: fmt.monthYear(_month.addMonths(-1)),
                onPressed: () => setState(() => _month = _month.addMonths(-1)),
              ),
              Expanded(
                child: Text(
                  l10n.extraCsvMonthLine(fmt.monthYear(_month)),
                  key: const ValueKey<String>('attrep-month'),
                  textAlign: TextAlign.center,
                  style: b.type.heading,
                ),
              ),
              BhorIconButton(
                key: const ValueKey<String>('attrep-next-month'),
                icon: BhorIcons.chevronRight,
                semanticLabel: fmt.monthYear(_month.addMonths(1)),
                onPressed: () => setState(() => _month = _month.addMonths(1)),
              ),
            ],
          ),
          const SizedBox(height: BhorSpace.s12),
          if (manyPlaces) ...<Widget>[
            BhorSelect<String>(
              key: const ValueKey<String>('attrep-place'),
              label: l10n.extraColPlace,
              value: _placeId,
              options: <BhorOption<String>>[
                BhorOption<String>('', l10n.extraAttRepAllPlaces),
                for (final Place p in places) BhorOption<String>(p.id, p.name),
              ],
              onChanged: (String id) => setState(() {
                _placeId = id;
                _batchId = '';
              }),
            ),
            const SizedBox(height: BhorSpace.s12),
          ],
          BhorSelect<String>(
            key: const ValueKey<String>('attrep-batch'),
            label: l10n.extraAttRepBatchLabel,
            value: batchValue,
            searchable: batches.length > kBhorSelectSearchAbove,
            options: <BhorOption<String>>[
              BhorOption<String>(
                '',
                _placeId.isEmpty ? l10n.extraAttRepAllBatches : l10n.extraAttRepAllInPlace,
              ),
              for (final Batch x in batches) BhorOption<String>(x.id, x.name),
            ],
            onChanged: (String id) => setState(() => _batchId = id),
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
                onPressed: _busy ? null : () => _run(share: true),
              ),
              BhorButton(
                key: const ValueKey<String>('attrep-save'),
                icon: BhorIcons.backupDown,
                label: l10n.extraCsvSave,
                loading: _busy,
                onPressed: _busy ? null : () => _run(share: false),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
