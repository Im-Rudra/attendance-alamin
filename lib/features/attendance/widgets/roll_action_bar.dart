// The sticky bottom bar of the roll call on phones and narrow windows: the
// main action fills the width; a second action sits beside it (side by side)
// or under it. Same surface and top hairline as BhorActionBar. On wide
// windows the same two buttons go into BhorFocusPage's bar instead.

import 'package:flutter/widgets.dart';

import 'package:attendance_alamin/app/ds/ds.dart';

class RollPhoneBar extends StatelessWidget {
  const RollPhoneBar({
    super.key,
    required this.primary,
    this.secondary,
    this.sideBySide = false,
  });

  /// The main action (a full-width button unless [sideBySide]).
  final Widget primary;
  final Widget? secondary;

  /// [secondary] left of [primary] in one row; otherwise [secondary] sits
  /// under [primary].
  final bool sideBySide;

  @override
  Widget build(BuildContext context) {
    final BhorThemeData b = context.bhor;
    final Widget? second = secondary;
    final Widget content;
    if (second == null) {
      content = primary;
    } else if (sideBySide) {
      content = Row(
        children: <Widget>[
          second,
          const SizedBox(width: BhorSpace.s12),
          Expanded(child: primary),
        ],
      );
    } else {
      content = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[primary, const SizedBox(height: BhorSpace.s8), second],
      );
    }
    return BhorBottomObstruction(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: b.colors.surface,
          border: Border(top: BorderSide(color: b.colors.line)),
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(BhorSpace.s16, BhorSpace.s12, BhorSpace.s16, BhorSpace.s12),
            child: content,
          ),
        ),
      ),
    );
  }
}
