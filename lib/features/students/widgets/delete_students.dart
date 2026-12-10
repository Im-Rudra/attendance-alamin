// Deleting students (one from the profile, several from the selection bar):
// a confirm with what goes with them, then a soft delete and an Undo toast
// that brings back exactly what the delete removed (StudentsRepository
// .restore).

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:attendance_alamin/app/ds/ds.dart';
import 'package:attendance_alamin/app/l10n/error_text.dart';
import 'package:attendance_alamin/app/l10n/l10n_x.dart';
import 'package:attendance_alamin/core/errors/app_exception.dart';
import 'package:attendance_alamin/data/repositories/people_providers.dart';
import 'package:attendance_alamin/data/repositories/students_repository.dart';
import 'package:attendance_alamin/domain/models/student.dart';

/// How long the Undo toast stays.
const Duration kDeleteUndoDuration = Duration(seconds: 10);

/// The impact of deleting every student of [ids], summed.
Future<DeleteImpact> totalDeleteImpact(StudentsRepository repo, Iterable<String> ids) async {
  var sessions = 0;
  var payments = 0;
  var students = 0;
  for (final String id in ids) {
    final DeleteImpact i = await repo.deleteImpact(id);
    sessions += i.sessions;
    payments += i.payments;
    students += i.students;
  }
  return DeleteImpact(sessions: sessions, payments: payments, students: students);
}

/// Asks, deletes [students] and shows the Undo toast. [onDeleted] runs right
/// after the delete (leave the profile, clear the selection). True when
/// something was deleted.
Future<bool> deleteStudentsWithUndo(
  BuildContext context,
  List<Student> students, {
  VoidCallback? onDeleted,
}) async {
  if (students.isEmpty) return false;
  final l10n = context.l10n;
  final fmt = context.fmt;
  final BuildContext anchor = BhorToast.anchorOf(context);
  final ProviderContainer c = ProviderScope.containerOf(context, listen: false);
  final StudentsRepository repo = c.read(studentsRepositoryProvider);
  final List<String> ids = <String>[for (final Student s in students) s.id];
  final DeleteImpact? impact = await _impactOrToast(anchor, repo, ids);
  if (impact == null) return false;
  if (!context.mounted) return false;
  final bool one = students.length == 1;
  final String body = one
      ? l10n.stuDeleteBody(fmt.number(impact.sessions), fmt.number(impact.payments))
      : l10n.stuBulkDeleteBody(
          fmt.number(students.length),
          fmt.number(impact.payments),
          fmt.number(impact.sessions),
        );
  final String message = (!one && impact.payments > 0) ? '$body\n\n${l10n.stuBulkDeletePaymentsWarn}' : body;
  final bool ok = await showBhorConfirm(
    context,
    title: one ? l10n.stuDeleteTitle(students.first.name) : l10n.stuBulkDeleteTitle(fmt.number(students.length)),
    message: message,
    confirmLabel: one ? l10n.commonDelete : l10n.stuBulkDeleteConfirm(fmt.number(students.length)),
    destructive: true,
  );
  if (!ok) return false;
  final List<String> done = <String>[];
  AppException? failure;
  for (final String id in ids) {
    try {
      await repo.softDelete(id);
      done.add(id);
    } on AppException catch (e) {
      failure = e;
      break;
    }
  }
  if (done.isNotEmpty) onDeleted?.call();
  if (!anchor.mounted) return done.isNotEmpty;
  if (failure != null && done.isEmpty) {
    BhorToast.show(anchor, message: errorText(l10n, failure), tone: BhorTone.danger);
    return false;
  }
  final String deleted = one ? l10n.stuDeleted(students.first.name) : l10n.stuBulkDeleted(fmt.number(done.length));
  BhorToast.show(
    anchor,
    message: failure == null ? deleted : '$deleted · ${errorText(l10n, failure)}',
    tone: failure == null ? BhorTone.ok : BhorTone.warn,
    actions: <BhorToastAction>[
      BhorToastAction(
        key: const ValueKey<String>('stu-delete-undo'),
        label: l10n.commonUndo,
        onPressed: () => _undo(anchor, repo, done),
      ),
    ],
    duration: kDeleteUndoDuration,
  );
  return true;
}

/// The summed impact, or null (after an error toast) when it cannot be read.
Future<DeleteImpact?> _impactOrToast(BuildContext anchor, StudentsRepository repo, List<String> ids) async {
  try {
    return await totalDeleteImpact(repo, ids);
  } on AppException catch (e) {
    if (anchor.mounted) BhorToast.show(anchor, message: errorText(anchor.l10n, e), tone: BhorTone.danger);
    return null;
  }
}

Future<void> _undo(BuildContext anchor, StudentsRepository repo, List<String> ids) async {
  final l10n = anchor.l10n;
  try {
    await repo.restore(ids);
    if (anchor.mounted) BhorToast.show(anchor, message: l10n.stuDeleteUndone, tone: BhorTone.ok);
  } on AppException catch (e) {
    if (anchor.mounted) BhorToast.show(anchor, message: errorText(l10n, e), tone: BhorTone.danger);
  }
}
