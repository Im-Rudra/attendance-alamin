// First-run rescue (v1.1 #9): on the first onboarding step, when this device
// has no data but the backup folder still holds a backup with data, a card
// offers "We found your data from {date}" with Restore / Start fresh. Restore
// is the normal merge (with its safety copy); it then finishes onboarding and
// opens Today. Shows nothing when there is nothing to offer.

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:attendance_alamin/app/ds/ds.dart';
import 'package:attendance_alamin/app/l10n/error_text.dart';
import 'package:attendance_alamin/app/l10n/l10n_x.dart';
import 'package:attendance_alamin/core/format/app_format.dart';
import 'package:attendance_alamin/data/backup/backup_providers.dart';
import 'package:attendance_alamin/data/infra_providers.dart';
import 'package:attendance_alamin/features/backup/controllers/auto_backup.dart';
import 'package:attendance_alamin/features/backup/controllers/backup_text.dart';
import 'package:attendance_alamin/features/backup/controllers/rescue.dart';
import 'package:attendance_alamin/features/onboarding/controllers/onboarding_service.dart';
import 'package:attendance_alamin/features/reminders/reminders_entry.dart';

class RescueCard extends ConsumerStatefulWidget {
  const RescueCard({super.key, required this.onRestored, required this.onFresh});

  /// The data is back and onboarding is marked done: leave for Today.
  final VoidCallback onRestored;

  /// "Start fresh": hide the card and carry on with onboarding.
  final VoidCallback onFresh;

  @override
  ConsumerState<RescueCard> createState() => _RescueCardState();
}

class _RescueCardState extends ConsumerState<RescueCard> {
  bool _busy = false;
  String? _error;

  Future<void> _restore(RescueCandidate c) async {
    if (_busy) return;
    final l10n = context.l10n;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await applyRescue(ref.read(backupRepositoryProvider), c);
      await ref.read(onboardingServiceProvider).markDone();
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = errorText(l10n, e);
        });
      }
      return;
    }
    unawaited(ref.read(autoBackupServiceProvider).run(force: true));
    if (!mounted) return;
    requestRemindersReplan(context);
    BhorToast.show(context, message: l10n.onbRescueDone, tone: BhorTone.ok);
    widget.onRestored();
  }

  @override
  Widget build(BuildContext context) {
    final RescueCandidate? c = ref.watch(rescueCandidateProvider).value;
    if (c == null) return const SizedBox.shrink();
    final l10n = context.l10n;
    final AppFormat fmt = context.fmt;
    final BhorThemeData b = context.bhor;
    final String when = backupWhenText(l10n, fmt, ref.watch(centerTimeProvider), c.createdAtMs);
    final String? error = _error;
    return Padding(
      padding: const EdgeInsets.only(bottom: BhorSpace.s20),
      child: BhorCard(
        key: const Key('onb-rescue'),
        padding: const EdgeInsets.all(BhorSpace.s20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Icon(BhorIcons.backupDown, color: b.colors.accent),
                const SizedBox(width: BhorSpace.s12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(l10n.onbRescueTitle(when), key: const Key('onb-rescue-title'), style: b.type.heading),
                      const SizedBox(height: BhorSpace.s4),
                      Text(
                        l10n.onbRescueCounts(
                          fmt.number(c.students),
                          fmt.number(c.batches),
                          fmt.number(c.payments),
                        ),
                        style: b.type.meta,
                      ),
                      const SizedBox(height: BhorSpace.s8),
                      Text(l10n.onbRescueBody, style: b.type.body.copyWith(color: b.colors.text2)),
                    ],
                  ),
                ),
              ],
            ),
            if (error != null) ...<Widget>[
              const SizedBox(height: BhorSpace.s12),
              Text(error, key: const Key('onb-rescue-error'), style: b.type.body.copyWith(color: b.colors.danger)),
            ],
            const SizedBox(height: BhorSpace.s16),
            BhorButton(
              key: const Key('onb-rescue-restore'),
              label: _busy ? l10n.onbRescueRestoring : l10n.onbRescueRestore,
              icon: BhorIcons.backupDown,
              loading: _busy,
              expand: true,
              onPressed: _busy ? null : () => _restore(c),
            ),
            const SizedBox(height: BhorSpace.s8),
            BhorButton(
              key: const Key('onb-rescue-fresh'),
              label: l10n.onbRescueFresh,
              variant: BhorButtonVariant.ghost,
              expand: true,
              onPressed: _busy ? null : widget.onFresh,
            ),
          ],
        ),
      ),
    );
  }
}
