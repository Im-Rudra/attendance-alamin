// "Enrol in: Not yet · Batch · Private tuition" and a searchable picker of
// that kind. Shared by the add-student form, bulk add and rejoin.

import 'package:flutter/widgets.dart';

import 'package:attendance_alamin/app/ds/ds.dart';
import 'package:attendance_alamin/app/l10n/l10n_x.dart';
import 'package:attendance_alamin/domain/models/batch.dart';

/// "Enrol in" choice.
enum EnrollKindChoice { none, batch, tuition }

class EnrollInPicker extends StatefulWidget {
  const EnrollInPicker({
    super.key,
    required this.batches,
    required this.labelOf,
    required this.value,
    required this.onChanged,
    this.keyPrefix = 'stu',
    this.allowNone = true,
  });

  /// Batches and tuitions that can be joined (not finished).
  final List<Batch> batches;
  final String Function(Batch batch) labelOf;

  /// The chosen batch / tuition id (null = none yet).
  final String? value;
  final ValueChanged<String?> onChanged;

  /// Keys: `<prefix>-form-enroll-kind`, `<prefix>-enroll-kind-<kind>`,
  /// `<prefix>-form-batch`.
  final String keyPrefix;

  /// Offers "Not yet" (false: the choice starts on Batch).
  final bool allowNone;

  @override
  State<EnrollInPicker> createState() => _EnrollInPickerState();
}

class _EnrollInPickerState extends State<EnrollInPicker> {
  /// The teacher's pick; null = follow the chosen batch.
  EnrollKindChoice? _kindPick;

  EnrollKindChoice _kind() {
    final EnrollKindChoice? picked = _kindPick;
    if (picked != null) return picked;
    for (final Batch b in widget.batches) {
      if (b.id == widget.value) return b.isTuition ? EnrollKindChoice.tuition : EnrollKindChoice.batch;
    }
    return widget.allowNone ? EnrollKindChoice.none : EnrollKindChoice.batch;
  }

  void _pick(EnrollKindChoice k) {
    // A batch of the other kind (or "Not yet") is no longer chosen.
    final bool keep = k != EnrollKindChoice.none &&
        widget.batches.any((Batch b) => b.id == widget.value && b.isTuition == (k == EnrollKindChoice.tuition));
    setState(() => _kindPick = k);
    if (!keep && widget.value != null) widget.onChanged(null);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final BhorThemeData th = context.bhor;
    final String p = widget.keyPrefix;
    final EnrollKindChoice kind = _kind();
    final List<Batch> ofKind = <Batch>[
      for (final Batch b in widget.batches)
        // Admission batches take no students (v1.1 item 12).
        if (!b.isAdmission && b.isTuition == (kind == EnrollKindChoice.tuition)) b,
    ];
    final String? chosen = ofKind.any((Batch b) => b.id == widget.value) ? widget.value : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Wrap(
          key: ValueKey<String>('$p-form-enroll-kind'),
          spacing: BhorSpace.s8,
          runSpacing: BhorSpace.s8,
          children: <Widget>[
            for (final (EnrollKindChoice k, String label) in <(EnrollKindChoice, String)>[
              if (widget.allowNone) (EnrollKindChoice.none, l10n.stuEnrollKindNone),
              (EnrollKindChoice.batch, l10n.stuEnrollKindBatch),
              (EnrollKindChoice.tuition, l10n.stuEnrollKindTuition),
            ])
              BhorChip(
                key: ValueKey<String>('$p-enroll-kind-${k.name}'),
                label: label,
                selected: kind == k,
                onSelected: (_) => _pick(k),
              ),
          ],
        ),
        if (kind != EnrollKindChoice.none) ...<Widget>[
          const SizedBox(height: BhorSpace.s12),
          if (ofKind.isEmpty)
            Text(
              kind == EnrollKindChoice.tuition ? l10n.stuNoTuitionsYet : l10n.stuNoBatchesYet,
              style: th.type.body.copyWith(color: th.colors.text2),
            )
          else
            BhorSelect<String>(
              key: ValueKey<String>('$p-form-batch'),
              label: kind == EnrollKindChoice.tuition ? l10n.stuPickTuition : l10n.stuBatchOptional,
              hint: l10n.stuPickHint,
              searchable: true,
              value: chosen,
              options: <BhorOption<String>>[
                for (final Batch b in ofKind) BhorOption<String>(b.id, widget.labelOf(b)),
              ],
              onChanged: widget.onChanged,
            ),
        ],
      ],
    );
  }
}
