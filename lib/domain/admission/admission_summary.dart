// Monthly summary of admission batches (schema v3, teacher feedback item 12):
// classes held and money earned per batch and per place. Pure Dart.

import 'package:attendance_alamin/core/time/year_month.dart';
import 'package:attendance_alamin/domain/models/attendance.dart';
import 'package:attendance_alamin/domain/models/batch.dart';
import 'package:attendance_alamin/domain/models/enums.dart';
import 'package:attendance_alamin/domain/models/fee_period.dart';
import 'package:attendance_alamin/domain/models/value_equality.dart';

/// One admission batch in one month.
class AdmissionBatchMonth {
  const AdmissionBatchMonth({
    required this.batch,
    required this.classesHeld,
    required this.payType,
    required this.rate,
    required this.amount,
  });

  final Batch batch;

  /// Live "class held" sessions of the batch dated in the month.
  final int classesHeld;
  final AdmissionPayType payType;

  /// Taka per class ([AdmissionPayType.perClass]) or the month's amount
  /// ([AdmissionPayType.monthly], from the batch fee history).
  final int rate;

  /// `rate × classesHeld` per class, `rate` monthly.
  final int amount;

  String get placeId => batch.placeId;

  @override
  bool operator ==(Object other) =>
      other is AdmissionBatchMonth &&
      other.batch == batch &&
      other.classesHeld == classesHeld &&
      other.payType == payType &&
      other.rate == rate &&
      other.amount == amount;

  @override
  int get hashCode => Object.hash(batch, classesHeld, payType, rate, amount);

  @override
  String toString() =>
      'AdmissionBatchMonth(${batch.name}, $classesHeld, $amount)';
}

/// The admission batches of one place in one month, with their totals.
class AdmissionPlaceMonth {
  const AdmissionPlaceMonth({required this.placeId, required this.batches});

  final String placeId;
  final List<AdmissionBatchMonth> batches;

  int get classesHeld =>
      batches.fold(0, (int s, AdmissionBatchMonth b) => s + b.classesHeld);
  int get amount => batches.fold(0, (int s, AdmissionBatchMonth b) => s + b.amount);

  @override
  bool operator ==(Object other) =>
      other is AdmissionPlaceMonth &&
      other.placeId == placeId &&
      listEq(other.batches, batches);

  @override
  int get hashCode => Object.hash(placeId, Object.hashAll(batches));
}

/// Every admission batch that ran in [month], grouped by place.
class AdmissionMonthSummary {
  const AdmissionMonthSummary({required this.month, this.places = const []});

  final YearMonth month;

  /// Places in the order of their first batch (batch sort order, then name).
  final List<AdmissionPlaceMonth> places;

  List<AdmissionBatchMonth> get batches =>
      <AdmissionBatchMonth>[for (final p in places) ...p.batches];
  int get classesHeld =>
      places.fold(0, (int s, AdmissionPlaceMonth p) => s + p.classesHeld);
  int get amount => places.fold(0, (int s, AdmissionPlaceMonth p) => s + p.amount);
  bool get isEmpty => places.isEmpty;

  @override
  bool operator ==(Object other) =>
      other is AdmissionMonthSummary &&
      other.month == month &&
      listEq(other.places, places);

  @override
  int get hashCode => Object.hash(month, Object.hashAll(places));
}

/// The fee of [month] in a fee history sorted ascending: the last period
/// effective on or before [month]; before the first period the first one
/// applies (the dues engine's rule). 0 when there is none.
int monthlyAmountFor(List<FeePeriod> fees, YearMonth month) {
  if (fees.isEmpty) return 0;
  int? found;
  for (final FeePeriod f in fees) {
    if (!f.effective.isAfter(month)) found = f.amount;
  }
  return found ?? fees.first.amount ?? 0;
}

/// Builds the summary of [month] from every batch (non-admission ones are
/// ignored), the batch fee histories and the attendance sessions (the
/// "class held" marks; sessions of other batches or months are ignored).
///
/// A batch is listed when it existed in the month (created on or before the
/// month's last day and not finished before its first day) or when it has a
/// class held in the month. [placeId] keeps one place only (null = all).
/// Monthly pay counts the month's amount for every listed batch, also with no
/// class held; per-class pay counts `per_class_rate × classes held`.
AdmissionMonthSummary buildAdmissionMonthSummary({
  required YearMonth month,
  required List<Batch> batches,
  required Map<String, List<FeePeriod>> feesByBatch,
  required List<AttendanceSession> sessions,
  String? placeId,
}) {
  final Map<String, int> held = <String, int>{};
  for (final AttendanceSession s in sessions) {
    if (s.date.yearMonth != month) continue;
    held[s.batchId] = (held[s.batchId] ?? 0) + 1;
  }
  final List<Batch> admission = <Batch>[
    for (final Batch b in batches)
      if (b.isAdmission && (placeId == null || b.placeId == placeId)) b,
  ]..sort((Batch a, Batch b) {
      final int c = a.sortOrder.compareTo(b.sortOrder);
      if (c != 0) return c;
      final int n = a.name.compareTo(b.name);
      return n != 0 ? n : a.id.compareTo(b.id);
    });

  final List<String> order = <String>[];
  final Map<String, List<AdmissionBatchMonth>> byPlace = <String, List<AdmissionBatchMonth>>{};
  for (final Batch b in admission) {
    final int count = held[b.id] ?? 0;
    final archivedOn = b.archivedOn;
    final bool existed = !b.createdOn.isAfter(month.lastDay) &&
        (archivedOn == null || !archivedOn.isBefore(month.firstDay));
    if (!existed && count == 0) continue;
    final AdmissionPayType pay = b.payType ?? AdmissionPayType.monthly;
    final int rate = pay == AdmissionPayType.perClass
        ? (b.perClassRate ?? 0)
        : monthlyAmountFor(feesByBatch[b.id] ?? const <FeePeriod>[], month);
    final int amount = pay == AdmissionPayType.perClass ? rate * count : rate;
    final List<AdmissionBatchMonth> list = byPlace.putIfAbsent(b.placeId, () {
      order.add(b.placeId);
      return <AdmissionBatchMonth>[];
    });
    list.add(AdmissionBatchMonth(
      batch: b,
      classesHeld: count,
      payType: pay,
      rate: rate,
      amount: amount,
    ));
  }
  return AdmissionMonthSummary(
    month: month,
    places: <AdmissionPlaceMonth>[
      for (final String p in order)
        AdmissionPlaceMonth(
          placeId: p,
          batches: List<AdmissionBatchMonth>.unmodifiable(byPlace[p]!),
        ),
    ],
  );
}
