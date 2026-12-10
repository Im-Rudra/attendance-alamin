import 'package:attendance_alamin/core/format/lang.dart';

/// Default message templates (01-product.md section 5, verbatim). They live in
/// Dart, not ARB, because `{placeholders}` would be parsed by gen-l10n.
///
/// Reminder placeholders: `{student}` `{batch}` `{months}` `{amount}`
/// `{center}` `{teacher_phone}`.
/// Receipt placeholders: `{center}` `{student}` `{id}` `{batch}` `{months}`
/// `{amount}` `{method}` `{date}` `{remaining_line}` `{receipt_no}` (slip
/// number, schema v2; in the default titles: "রসিদ নং 2026-0007 — centre").
/// A receipt without a number drops it (see `renderReceiptText`). Schema v3
/// adds `{institution}` and `{guardian_phone}`: the default receipts (bn and
/// en) print them on their own lines under the student, and a line whose value
/// is empty is dropped. A teacher's own template keeps exactly what it says.
abstract final class DefaultTemplates {
  static const reminderBn = 'সম্মানিত অভিভাবক,\n'
      '{student}-এর {batch} ব্যাচের {months} মাসের বেতন মোট ৳{amount} এখনো বাকি আছে। '
      'অনুগ্রহ করে দ্রুত পরিশোধ করুন।\n'
      'ধন্যবাদ — {center} ({teacher_phone})';

  static const reminderEn =
      "Dear Guardian, {student}'s fee for {batch} for {months} "
      '(total ৳{amount}) is still due. Please pay at your earliest. '
      'Thank you — {center} ({teacher_phone})';

  static const receiptBn = 'রসিদ নং {receipt_no} — {center}\n'
      'শিক্ষার্থী: {student} ({id})\n'
      'অভিভাবকের ফোন: {guardian_phone}\n'
      'স্কুল/কলেজ: {institution}\n'
      'ব্যাচ: {batch}\n'
      'মাস: {months}\n'
      'জমা: ৳{amount} ({method}), তারিখ {date}\n'
      '{remaining_line}\n'
      'ধন্যবাদ।';

  static const receiptEn = 'Receipt #{receipt_no} — {center}\n'
      'Student: {student} ({id})\n'
      "Guardian's phone: {guardian_phone}\n"
      'School / college: {institution}\n'
      'Batch: {batch}\n'
      'Months: {months}\n'
      'Paid: ৳{amount} ({method}), date {date}\n'
      '{remaining_line}\n'
      'Thank you.';

  static String reminder(Lang lang) =>
      lang == Lang.bn ? reminderBn : reminderEn;

  static String receipt(Lang lang) => lang == Lang.bn ? receiptBn : receiptEn;
}
