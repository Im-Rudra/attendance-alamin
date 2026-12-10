// Small shared pieces of admission batches: the "Admission" tag, the pay
// line ("৳৫০০ / ক্লাস", "৳৮,০০০ / মাস") and the class-count text.

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:attendance_alamin/app/ds/ds.dart';
import 'package:attendance_alamin/app/l10n/l10n_x.dart';
import 'package:attendance_alamin/app/providers/core_providers.dart';
import 'package:attendance_alamin/core/format/app_format.dart';
import 'package:attendance_alamin/domain/models/batch.dart';
import 'package:attendance_alamin/domain/models/enums.dart';
import 'package:attendance_alamin/domain/models/fee_period.dart';
import 'package:attendance_alamin/features/batches/controllers/batch_providers.dart';
import 'package:attendance_alamin/l10n/generated/app_localizations.dart';

/// "Admission" on an admission batch: a small neutral tag (cards, detail).
class AdmissionTag extends StatelessWidget {
  const AdmissionTag({super.key});

  @override
  Widget build(BuildContext context) =>
      BhorTag(label: context.l10n.batchAdmTag, tone: BhorTone.neutral);
}

/// How an admission batch is paid, as one short line. [monthlyFee] is the
/// month's amount of a monthly batch (null = not loaded yet: empty text).
String admissionPayLabel(AppLocalizations l10n, AppFormat fmt, Batch batch, int? monthlyFee) {
  if ((batch.payType ?? AdmissionPayType.monthly) == AdmissionPayType.perClass) {
    return l10n.batchAdmPerClass(fmt.money(batch.perClassRate ?? 0));
  }
  if (monthlyFee == null) return '';
  return l10n.batchFeePerMonth(fmt.money(monthlyFee));
}

/// The pay line of [batch] for the current month (watches the fee history of
/// a monthly batch).
class AdmissionPayText extends ConsumerWidget {
  const AdmissionPayText({super.key, required this.batch, this.style});

  final Batch batch;
  final TextStyle? style;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final List<FeePeriod>? fees = ref.watch(batchFeesProvider(batch.id)).value;
    final int? fee = fees == null ? null : (feeIn(fees, ref.watch(todayProvider).yearMonth) ?? 0);
    final String text = admissionPayLabel(context.l10n, context.fmt, batch, fee);
    if (text.isEmpty) return const SizedBox.shrink();
    return Text(text, style: style ?? context.bhor.type.label);
  }
}

/// English singular / plural of the class count (Bangla reads the same).
extension AdmissionPlurals on AppLocalizations {
  String admClassCountText(int n, String formatted) =>
      n == 1 ? batchAdmClassCountOne(formatted) : batchAdmClassCount(formatted);
}
