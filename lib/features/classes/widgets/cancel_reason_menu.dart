// "Class didn't happen ▾" (v1.1 feedback item 2): the menu of reasons
// (cancelled by students / by me / other reason…) anchored to the button
// that opened it, and the small anchored form for "other reason".

import 'package:flutter/services.dart' show TextInputAction;
import 'package:flutter/widgets.dart';

import 'package:attendance_alamin/app/ds/ds.dart';
import 'package:attendance_alamin/app/l10n/l10n_x.dart';
import 'package:attendance_alamin/domain/models/enums.dart';
import 'package:attendance_alamin/features/classes/controllers/cancel_reason.dart';

/// Longest "other reason" the teacher can type.
const int kCancelReasonMaxLength = 120;

/// Opens the reasons menu at [anchor] (the "Class didn't happen" button) and
/// returns the teacher's pick, or null when the menu was dismissed. "Other
/// reason…" asks for the words in a small form anchored to the same button.
Future<CancelChoice?> showCancelReasonMenu(BuildContext context, {BuildContext? anchor}) async {
  final l10n = context.l10n;
  CancelChoice? picked;
  var askOther = false;
  await showBhorMenu(
    context,
    anchor: anchor,
    items: <BhorMenuItem>[
      BhorMenuItem(
        key: const Key('cancel-reason-students'),
        icon: BhorIcons.students,
        label: l10n.clsReasonStudents,
        onTap: () => picked = const CancelChoice(CancelReason.students),
      ),
      BhorMenuItem(
        key: const Key('cancel-reason-teacher'),
        icon: BhorIcons.user,
        label: l10n.clsReasonTeacher,
        onTap: () => picked = const CancelChoice(CancelReason.teacher),
      ),
      BhorMenuItem(
        key: const Key('cancel-reason-other'),
        icon: BhorIcons.edit,
        label: l10n.clsReasonOther,
        onTap: () => askOther = true,
      ),
    ],
  );
  if (!askOther) return picked;
  if (!context.mounted) return null;
  final String? words = await showOtherReasonForm(
    context,
    anchor: (anchor != null && anchor.mounted) ? anchor : null,
  );
  if (words == null || words.trim().isEmpty) return null;
  return CancelChoice(CancelReason.other, words.trim());
}

/// The "other reason" form: one text field and "Cancel the class" (enabled
/// once something is typed). Anchored to [anchor] on wide windows, a sheet
/// on phones. Returns the typed words, or null.
Future<String?> showOtherReasonForm(BuildContext context, {BuildContext? anchor}) async {
  final TextEditingController text = TextEditingController();
  final ValueNotifier<bool> dirty = ValueNotifier<bool>(false);
  void sync() => dirty.value = text.text.trim().isNotEmpty;
  text.addListener(sync);
  final String? value = await showBhorPanel<String>(
    context,
    kind: BhorPanelKind.picker,
    anchor: anchor,
    title: context.l10n.clsReasonOtherTitle,
    width: 380,
    dirty: dirty,
    builder: (BuildContext ctx) => OtherReasonField(
      controller: text,
      onSubmit: () {
        if (text.text.trim().isNotEmpty) Navigator.of(ctx).pop(text.text);
      },
    ),
    footer: (BuildContext ctx) => ValueListenableBuilder<bool>(
      valueListenable: dirty,
      builder: (BuildContext bc, bool typed, Widget? _) => BhorButton(
        key: const ValueKey<String>('cancel-reason-other-save'),
        label: ctx.l10n.clsReasonOtherSave,
        expand: true,
        onPressed: typed ? () => Navigator.of(ctx).pop(text.text) : null,
      ),
    ),
  );
  // Not disposed here: the popover may still be fading out with the field.
  text.removeListener(sync);
  return value;
}

/// The text field of the "other reason" form (also used inline by the class
/// popover).
class OtherReasonField extends StatelessWidget {
  const OtherReasonField({super.key, required this.controller, this.onSubmit});

  final TextEditingController controller;
  final VoidCallback? onSubmit;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: BhorSpace.s4),
      child: BhorTextField(
        key: const ValueKey<String>('cancel-reason-other-field'),
        controller: controller,
        autofocus: true,
        maxLength: kCancelReasonMaxLength,
        hint: context.l10n.clsReasonOtherHint,
        textInputAction: TextInputAction.done,
        onSubmitted: onSubmit == null ? null : (String _) => onSubmit!(),
      ),
    );
  }
}
