// HolidayScreen (Settings > Holidays): the list of stored holidays, upcoming
// first and then past. Each shows its dates, reason, who it applies to and how
// many classes it cancelled. Add / edit open the holiday panel
// (holiday_form.dart); delete restores only the classes that holiday
// cancelled, and a toast offers Undo (the holiday is stored again).

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:attendance_alamin/app/ds/ds.dart';
import 'package:attendance_alamin/app/l10n/error_text.dart';
import 'package:attendance_alamin/app/l10n/l10n_x.dart';
import 'package:attendance_alamin/app/providers/core_providers.dart';
import 'package:attendance_alamin/app/shell/window_class.dart';
import 'package:attendance_alamin/core/format/app_format.dart';
import 'package:attendance_alamin/core/time/local_date.dart';
import 'package:attendance_alamin/data/repositories/holidays_repository.dart';
import 'package:attendance_alamin/data/repositories/structure_providers.dart';
import 'package:attendance_alamin/domain/models/batch.dart';
import 'package:attendance_alamin/domain/models/enums.dart';
import 'package:attendance_alamin/domain/models/holiday.dart';
import 'package:attendance_alamin/domain/models/subject.dart';
import 'package:attendance_alamin/features/batches/controllers/batch_providers.dart';
import 'package:attendance_alamin/features/batches/widgets/batch_format.dart';
import 'package:attendance_alamin/features/extras/controllers/holiday_providers.dart';
import 'package:attendance_alamin/features/extras/ui/holiday_form.dart';
import 'package:attendance_alamin/l10n/generated/app_localizations.dart';

class HolidayScreen extends ConsumerWidget {
  const HolidayScreen({super.key, this.embedded = false});

  /// Inside the More settings column (wide): only the content, no page chrome.
  final bool embedded;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final AsyncValue<List<Holiday>> async = ref.watch(holidaysProvider);
    final LocalDate today = ref.watch(todayProvider);
    final double g = WindowClass.of(context).gutter;

    final Widget addButton = BhorButton(
      key: const ValueKey<String>('holiday-add'),
      label: l10n.extraHolTitleNew,
      icon: BhorIcons.add,
      onPressed: () => showHolidayPanel(context),
    );

    final Widget body = async.when(
      loading: () => const Padding(padding: EdgeInsets.all(BhorSpace.s32), child: Center(child: BhorSpinner())),
      error: (Object e, StackTrace s) => BhorEmptyState(icon: BhorIcons.warning, title: l10n.commonLoadingFailed),
      data: (List<Holiday> all) => _List(holidays: all, today: today, host: context),
    );

    final Widget content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Align(alignment: AlignmentDirectional.centerStart, child: addButton),
        const SizedBox(height: BhorSpace.s16),
        body,
      ],
    );
    if (embedded) return content;
    return BhorScaffold(
      header: BhorHeader(title: l10n.shellTitleHolidays, large: true),
      body: Padding(
        padding: EdgeInsets.fromLTRB(g, 4, g, g),
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: SingleChildScrollView(child: content),
          ),
        ),
      ),
    );
  }
}

class _List extends ConsumerWidget {
  const _List({required this.holidays, required this.today, required this.host});

  final List<Holiday> holidays;
  final LocalDate today;

  /// The screen's own context: it outlives a row that is deleted.
  final BuildContext host;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final fmt = context.fmt;
    if (holidays.isEmpty) {
      return BhorEmptyState(
        icon: BhorIcons.holiday,
        title: l10n.extraHolEmptyTitle,
        message: l10n.extraHolEmptyBody,
      );
    }
    // Upcoming and running ones first (soonest first), then past (latest first).
    final List<Holiday> upcoming = <Holiday>[
      for (final Holiday h in holidays)
        if (!h.end.isBefore(today)) h,
    ]..sort((Holiday a, Holiday b) => a.start.compareTo(b.start));
    final List<Holiday> past = <Holiday>[
      for (final Holiday h in holidays)
        if (h.end.isBefore(today)) h,
    ]..sort((Holiday a, Holiday b) => b.start.compareTo(a.start));

    Widget section(String title, List<Holiday> items) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            BhorSectionHeader(title: title, count: fmt.digits(items.length.toString())),
            for (final Holiday h in items) ...<Widget>[
              HolidayTile(key: ValueKey<String>('holiday-${h.id}'), holiday: h, host: host),
              const SizedBox(height: BhorSpace.s8),
            ],
          ],
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (upcoming.isNotEmpty) section(l10n.extraHolUpcoming, upcoming),
        if (past.isNotEmpty) section(l10n.extraHolPast, past),
      ],
    );
  }
}

/// One holiday: dates, reason, who it applies to, classes cancelled; tap to
/// edit, the menu has Edit and Delete.
class HolidayTile extends ConsumerWidget {
  const HolidayTile({super.key, required this.holiday, required this.host});

  final Holiday holiday;

  /// The screen's context (toasts and panels survive this row going away).
  final BuildContext host;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final fmt = context.fmt;
    final BhorThemeData th = context.bhor;
    final Holiday h = holiday;
    final int? cancelled = ref.watch(holidayCancelledCountProvider(h.id)).value;
    final String range =
        h.start == h.end ? fmt.date(h.start) : '${fmt.date(h.start)} – ${fmt.date(h.end)}';
    final String? reason = h.reason;
    final String scope = _scopeText(ref, l10n, fmt, h);
    final String meta = <String>[
      scope,
      if (cancelled != null)
        cancelled == 0
            ? l10n.extraHolCancelledNone
            : l10n.extraHolCancelledCount(fmt.digits(cancelled.toString())),
    ].join(' · ');

    return BhorCard(
      onTap: () => showHolidayPanel(host, holiday: h),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(range, style: th.type.bodyStrong),
                if (reason != null && reason.isNotEmpty) Text(reason, style: th.type.body),
                const SizedBox(height: BhorSpace.s4),
                Text(meta, style: th.type.meta),
              ],
            ),
          ),
          const SizedBox(width: BhorSpace.s8),
          Builder(
            builder: (BuildContext bc) => BhorIconButton(
              key: ValueKey<String>('holiday-menu-${h.id}'),
              icon: BhorIcons.more,
              semanticLabel: l10n.extraHolMenuLabel,
              onPressed: () => _menu(bc, ref),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _menu(BuildContext anchor, WidgetRef ref) async {
    final l10n = anchor.l10n;
    await showBhorMenu(
      anchor,
      anchor: anchor,
      items: <BhorMenuItem>[
        BhorMenuItem(
          key: ValueKey<String>('holiday-edit-${holiday.id}'),
          icon: BhorIcons.edit,
          label: l10n.commonEdit,
          onTap: () => showHolidayPanel(host, holiday: holiday),
        ),
        BhorMenuItem(
          key: ValueKey<String>('holiday-delete-${holiday.id}'),
          icon: BhorIcons.delete,
          label: l10n.commonDelete,
          destructive: true,
          onTap: () => _delete(anchor, ref),
        ),
      ],
    );
  }

  Future<void> _delete(BuildContext context, WidgetRef ref) async {
    final l10n = context.l10n;
    final AppFormat fmt = context.fmt;
    final repo = ref.read(holidaysRepositoryProvider);
    final Holiday h = holiday;
    final int n = await repo.cancelledCount(h.id);
    if (!context.mounted) return;
    final bool ok = await showBhorConfirm(
      context,
      title: l10n.extraHolDeleteTitle,
      message: l10n.extraHolDeleteBody(fmt.digits(n.toString())),
      confirmLabel: l10n.commonDelete,
      destructive: true,
    );
    if (!ok || !context.mounted) return;
    final BuildContext screen = host;
    try {
      await repo.delete(h.id);
    } on Object catch (e) {
      if (screen.mounted) BhorToast.show(screen, message: errorText(l10n, e), tone: BhorTone.danger);
      return;
    }
    if (!screen.mounted) return;
    BhorToast.show(
      screen,
      message: l10n.extraHolDeleted(fmt.digits(n.toString())),
      actionLabel: l10n.commonUndo,
      onAction: () => _undoDelete(screen, repo, h, l10n, fmt),
      duration: const Duration(seconds: 8),
    );
  }

  /// Runs from the toast: stores the same holiday again (it cancels the same
  /// classes, nothing else).
  Future<void> _undoDelete(
    BuildContext screen,
    HolidaysRepository repo,
    Holiday h,
    AppLocalizations l10n,
    AppFormat fmt,
  ) async {
    try {
      await repo.create(HolidayDraft(
        start: h.start,
        end: h.end,
        scope: h.scope,
        reason: h.reason,
        batchIds: h.batchIds,
      ));
    } on Object catch (e) {
      if (screen.mounted) BhorToast.show(screen, message: errorText(l10n, e), tone: BhorTone.danger);
    }
  }

  /// "Everything", "All batches", ..., or the names (up to two) / the count
  /// of the batches a picked holiday covers.
  String _scopeText(WidgetRef ref, AppLocalizations l10n, AppFormat fmt, Holiday h) {
    switch (h.scope) {
      case HolidayScope.all:
        return l10n.extraHolScopeAll;
      case HolidayScope.batches:
        return l10n.extraHolScopeBatches;
      case HolidayScope.tuitions:
        return l10n.extraHolScopeTuitions;
      case HolidayScope.custom:
        final List<Batch> live = ref.watch(batchLiveBatchesProvider).value ?? const <Batch>[];
        final Map<String, String> subjects = <String, String>{
          for (final Subject s in ref.watch(batchSubjectsProvider).value ?? const <Subject>[]) s.id: s.name,
        };
        final List<String> names = <String>[
          for (final Batch b in live)
            if (h.batchIds.contains(b.id)) batchLabel(l10n, subjects[b.subjectId] ?? '', b.name),
        ];
        if (names.isNotEmpty && names.length <= 2) return names.join(', ');
        return l10n.extraHolScopeCustom(fmt.digits(h.batchIds.length.toString()));
    }
  }
}
