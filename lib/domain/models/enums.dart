import 'package:attendance_alamin/core/errors/app_exception.dart';
import 'package:attendance_alamin/core/errors/error_codes.dart';

/// When a batch's monthly fee falls due. DB codes: `prepaid`, `postpaid`.
enum BillingType {
  prepaid,
  postpaid;

  static BillingType parse(String s) {
    switch (s) {
      case 'prepaid':
        return BillingType.prepaid;
      case 'postpaid':
        return BillingType.postpaid;
    }
    throw FormatException('Unknown BillingType', s);
  }
}

/// What a `batches` row is (schema v2). DB codes: `batch`, `tuition`
/// (a private tuition: usually 1-2 students, same weekly slots, the subject
/// may be absent), `admission` (schema v3: the teacher's own classes at a
/// coaching centre; no students, no attendance, no dues; weekly slots are
/// optional; paid per class or monthly, see [AdmissionPayType]). Unknown
/// codes read as [batch].
enum BatchKind {
  batch,
  tuition,
  admission;

  String get code => name;

  static BatchKind parse(String? s) => switch (s) {
        'tuition' => BatchKind.tuition,
        'admission' => BatchKind.admission,
        _ => BatchKind.batch,
      };
}

/// How an admission batch is paid (schema v3, `batches.pay_type`). DB codes:
/// `monthly` (the batch fee from `batch_fees` is the month's amount),
/// `per_class` (`batches.per_class_rate` × classes held). Null for every
/// other kind of batch; unknown codes read as null.
enum AdmissionPayType {
  monthly('monthly'),
  perClass('per_class');

  const AdmissionPayType(this.code);

  final String code;

  static AdmissionPayType? parse(String? s) {
    for (final t in AdmissionPayType.values) {
      if (t.code == s) return t;
    }
    return null;
  }
}

/// Why a class did not happen (schema v3, `schedule_exceptions.reason`).
/// DB codes: `students`, `teacher`, `holiday` (made by a stored holiday,
/// `holiday_id` set), `other` (see `reason_text`). Cancels from before v3
/// have no reason (null); unknown codes read as [other].
enum CancelReason {
  students,
  teacher,
  holiday,
  other;

  String get code => name;

  static CancelReason? parse(String? s) {
    if (s == null) return null;
    for (final r in CancelReason.values) {
      if (r.code == s) return r;
    }
    return CancelReason.other;
  }
}

/// Label of an extra class (schema v3, `schedule_exceptions.extra_type`).
/// DB codes: `extra`, `makeup` (a make-up class; only a label, not tied to a
/// missed class). Unknown codes read as [extra].
enum ExtraType {
  extra,
  makeup;

  String get code => name;

  static ExtraType parse(String? s) =>
      s == 'makeup' ? ExtraType.makeup : ExtraType.extra;
}

/// Which batches a holiday covers (schema v3, `holidays.scope`). DB codes:
/// `all` (every batch of every kind), `batches` (kinds batch and admission),
/// `tuitions` (private tuitions), `custom` (the batches listed in
/// `holiday_batches`). Unknown codes read as [all].
enum HolidayScope {
  all,
  batches,
  tuitions,
  custom;

  String get code => name;

  static HolidayScope parse(String? s) {
    for (final v in HolidayScope.values) {
      if (v.code == s) return v;
    }
    return HolidayScope.all;
  }
}

/// DB codes: `active`, `left`.
enum StudentStatus {
  active,
  left;

  static StudentStatus parse(String s) {
    switch (s) {
      case 'active':
        return StudentStatus.active;
      case 'left':
        return StudentStatus.left;
    }
    throw FormatException('Unknown StudentStatus', s);
  }
}

/// DB codes: `cancel`, `reschedule`, `extra`.
enum ExceptionKind {
  cancel,
  reschedule,
  extra;

  static ExceptionKind parse(String s) {
    switch (s) {
      case 'cancel':
        return ExceptionKind.cancel;
      case 'reschedule':
        return ExceptionKind.reschedule;
      case 'extra':
        return ExceptionKind.extra;
    }
    throw FormatException('Unknown ExceptionKind', s);
  }
}

/// Declaration ORDER is binding: the theme maps `AttendanceKind.values[status.index]`
/// (present, absent, late, leave). DB codes P, A, L, E (E = leave / ছুটি).
enum AttendanceStatus {
  present('P'),
  absent('A'),
  late('L'),
  leave('E');

  const AttendanceStatus(this.code);

  final String code;

  static AttendanceStatus parse(String c) {
    for (final s in AttendanceStatus.values) {
      if (s.code == c) return s;
    }
    throw FormatException('Unknown AttendanceStatus code', c);
  }

  /// Counts toward attendance: present or late. Absent and leave do not.
  bool get attended =>
      this == AttendanceStatus.present || this == AttendanceStatus.late;
}

enum OccurrenceKind { regular, rescheduled, extra }

/// A payment method: a built-in code or `custom:<label>` (label 1..20 chars).
class PaymentMethod {
  const PaymentMethod(this.code);

  /// Builds `custom:<label>`; the label is trimmed.
  factory PaymentMethod.custom(String label) {
    final l = label.trim();
    if (l.isEmpty) {
      throw const ValidationException(ErrorCodes.nameRequired, field: 'method');
    }
    if (l.length > maxCustomLabelLength) {
      throw const ValidationException(ErrorCodes.nameTooLong, field: 'method');
    }
    return PaymentMethod('$_customPrefix$l');
  }

  /// Parses a stored code. Throws [FormatException] when it is neither a
  /// built-in nor a valid `custom:<label>`.
  factory PaymentMethod.parse(String code) {
    for (final b in builtIns) {
      if (b.code == code) return b;
    }
    if (code.startsWith(_customPrefix)) {
      final label = code.substring(_customPrefix.length);
      if (label.isNotEmpty && label.length <= maxCustomLabelLength) {
        return PaymentMethod(code);
      }
    }
    throw FormatException('Unknown payment method', code);
  }

  static const String _customPrefix = 'custom:';
  static const int maxCustomLabelLength = 20;

  final String code;

  static const cash = PaymentMethod('cash');
  static const bkash = PaymentMethod('bkash');
  static const nagad = PaymentMethod('nagad');
  static const rocket = PaymentMethod('rocket');
  static const bank = PaymentMethod('bank');
  static const other = PaymentMethod('other');
  static const builtIns = [cash, bkash, nagad, rocket, bank, other];

  bool get isCustom => code.startsWith(_customPrefix);

  String? get customLabel =>
      isCustom ? code.substring(_customPrefix.length) : null;

  @override
  bool operator ==(Object other) =>
      other is PaymentMethod && other.code == code;

  @override
  int get hashCode => code.hashCode;

  @override
  String toString() => 'PaymentMethod($code)';
}
