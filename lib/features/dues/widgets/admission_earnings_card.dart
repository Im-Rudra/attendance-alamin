// Fees › Collected: what the admission batches earned in the month (v1.1
// item 12): "Admission classes: 12 classes · ৳6,000", and with 2+ places and
// "All places" one line per centre. It sits beside the cash-in block because
// it is the teacher's own income, not student fees (it is not added to the
// fee totals). Hidden when there is no admission batch in the month.

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:attendance_alamin/app/ds/ds.dart';
import 'package:attendance_alamin/app/l10n/l10n_x.dart';
import 'package:attendance_alamin/core/time/year_month.dart';
import 'package:attendance_alamin/data/repositories/place_providers.dart';
import 'package:attendance_alamin/domain/admission/admission_summary.dart';
import 'package:attendance_alamin/domain/models/place.dart';
import 'package:attendance_alamin/features/admission/controllers/admission_providers.dart';
import 'package:attendance_alamin/features/admission/widgets/admission_format.dart';
import 'package:attendance_alamin/features/settings/settings_entry.dart';

class AdmissionEarningsCard extends ConsumerWidget {
  const AdmissionEarningsCard({super.key, required this.month, this.topGap = 0});

  final YearMonth month;

  /// Space above the card, only when it shows.
  final double topGap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final fmt = context.fmt;
    final BhorThemeData b = context.bhor;
    final String? placeId = ref.watch(placeFilterProvider);
    final AdmissionMonthSummary? summary =
        ref.watch(admissionMonthSummaryProvider((month: month, placeId: placeId))).value;
    if (summary == null || summary.isEmpty) return const SizedBox.shrink();
    final bool byPlace = ref.watch(hasManyPlacesProvider) && placeId == null;
    final Map<String, String> names = <String, String>{
      for (final Place p in ref.watch(placesProvider).value ?? const <Place>[]) p.id: p.name,
    };

    String line(int classes, int amount) => l10n.batchAdmEarningsLine(
          l10n.admClassCountText(classes, fmt.number(classes)),
          fmt.money(amount),
        );

    return Padding(
      padding: EdgeInsets.only(top: topGap),
      child: BhorCard(
      key: const ValueKey<String>('coll-admission'),
      padding: const EdgeInsets.symmetric(vertical: BhorSpace.s12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: BhorSpace.s16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Semantics(header: true, child: Text(l10n.batchAdmEarningsTitle, style: b.type.heading)),
                const SizedBox(height: 2),
                Text(l10n.batchAdmEarningsHint, style: b.type.meta),
                const SizedBox(height: BhorSpace.s8),
                Text(
                  line(summary.classesHeld, summary.amount),
                  key: const ValueKey<String>('coll-admission-total'),
                  style: b.type.bodyStrong,
                ),
              ],
            ),
          ),
          if (byPlace) ...<Widget>[
            const SizedBox(height: BhorSpace.s4),
            for (int i = 0; i < summary.places.length; i++)
              BhorListRow(
                key: ValueKey<String>('coll-admission-${summary.places[i].placeId}'),
                title: names[summary.places[i].placeId] ?? '',
                subtitle: line(summary.places[i].classesHeld, summary.places[i].amount),
                divider: i < summary.places.length - 1,
              ),
          ],
        ],
      ),
      ),
    );
  }
}
