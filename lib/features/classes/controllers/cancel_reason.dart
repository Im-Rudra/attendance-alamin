// "Class didn't happen" (v1.1 feedback item 2): the reason a class was
// cancelled, as the teacher picked it, and the words every screen shows for
// it ("Cancelled — by students"). Pure helpers, no widgets.

import 'package:attendance_alamin/domain/models/enums.dart';
import 'package:attendance_alamin/l10n/generated/app_localizations.dart';

/// What the "Class didn't happen" menu returns: who / why, plus the
/// teacher's own words for [CancelReason.other].
class CancelChoice {
  const CancelChoice(this.reason, [this.text]);

  final CancelReason reason;
  final String? text;

  @override
  bool operator ==(Object other) => other is CancelChoice && other.reason == reason && other.text == text;

  @override
  int get hashCode => Object.hash(reason, text);

  @override
  String toString() => 'CancelChoice($reason, $text)';
}

/// The short "why" of a cancelled class: "by students", "by me", the
/// teacher's words, the holiday. Null when nothing is known (cancels from
/// before v1.1 without a reason).
String? cancelWhy(AppLocalizations l10n, CancelReason? reason, String? text) {
  final String? words = (text == null || text.trim().isEmpty) ? null : text.trim();
  if (reason == null) return words;
  return switch (reason) {
    CancelReason.students => l10n.clsWhyStudents,
    CancelReason.teacher => l10n.clsWhyTeacher,
    CancelReason.holiday => words == null ? l10n.clsWhyHoliday : l10n.clsWhyHolidayNamed(words),
    CancelReason.other => words ?? l10n.clsWhyOther,
  };
}

/// "Cancelled — by students", or plain "Cancelled" without a reason.
String cancelledLabel(AppLocalizations l10n, CancelReason? reason, String? text) {
  final String? why = cancelWhy(l10n, reason, text);
  return why == null ? l10n.uiClassCancelled : l10n.clsCancelledWhy(why);
}
