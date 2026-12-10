import 'package:attendance_alamin/core/time/local_date.dart';
import 'package:attendance_alamin/domain/models/enums.dart';

class Student {
  const Student({
    required this.id,
    required this.name,
    required this.admissionDate,
    required this.status,
    this.roll,
    this.phone,
    this.guardianName,
    this.guardianPhone,
    this.leftDate,
    this.notes,
    this.hasPhoto = false,
    this.institution,
  });

  final String id;
  final String name;
  final String? roll;
  final String? phone;
  final String? guardianName;
  final String? guardianPhone;
  final LocalDate admissionDate;
  final StudentStatus status;
  final LocalDate? leftDate;
  final String? notes;
  final bool hasPhoto;

  /// School / college (schema v3); null when unknown.
  final String? institution;

  /// Who to call: the guardian when known, else the student.
  String? get callNumber => guardianPhone ?? phone;

  @override
  bool operator ==(Object other) =>
      other is Student &&
      other.id == id &&
      other.name == name &&
      other.roll == roll &&
      other.phone == phone &&
      other.guardianName == guardianName &&
      other.guardianPhone == guardianPhone &&
      other.admissionDate == admissionDate &&
      other.status == status &&
      other.leftDate == leftDate &&
      other.notes == notes &&
      other.hasPhoto == hasPhoto &&
      other.institution == institution;

  @override
  int get hashCode => Object.hash(id, name, roll, phone, guardianName,
      guardianPhone, admissionDate, status, leftDate, notes, hasPhoto,
      institution);

  @override
  String toString() => 'Student($id, $name)';
}

/// Suggestions for the institution field (schema v3): the distinct
/// institutions in [values], compared case- and space-insensitively, most
/// used first (then alphabetical). Each shows in its most used spelling
/// (ties: the first met). Blank values are skipped.
List<String> distinctInstitutions(Iterable<String?> values) {
  final Map<String, Map<String, int>> spellings = <String, Map<String, int>>{};
  final List<String> order = <String>[];
  for (final String? raw in values) {
    final String t = (raw ?? '').trim().replaceAll(RegExp(r'\s+'), ' ');
    if (t.isEmpty) continue;
    final String key = t.toLowerCase();
    final Map<String, int> forms = spellings.putIfAbsent(key, () {
      order.add(key);
      return <String, int>{};
    });
    forms[t] = (forms[t] ?? 0) + 1;
  }
  final List<(String, int)> out = <(String, int)>[];
  for (final String key in order) {
    final Map<String, int> forms = spellings[key]!;
    String best = forms.keys.first;
    var total = 0;
    for (final MapEntry<String, int> e in forms.entries) {
      total += e.value;
      if (e.value > forms[best]!) best = e.key;
    }
    out.add((best, total));
  }
  out.sort(((String, int) a, (String, int) b) {
    final int c = b.$2.compareTo(a.$2);
    return c != 0 ? c : a.$1.toLowerCase().compareTo(b.$1.toLowerCase());
  });
  return <String>[for (final (String, int) e in out) e.$1];
}
