import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

final serverSecretFieldStyle = FTextFieldStyleDelta.delta(
  obscureButtonStyle: .delta(
    tappableStyle: .delta(cursor: FVariants.all(MouseCursor.defer)),
    decoration: .delta([
      .remove({FTappableVariant.hovered, FTappableVariant.pressed}),
    ]),
  ),
);

Widget buildServerSecretToggle(
  BuildContext context,
  FTextFieldStyle style,
  ValueNotifier<bool> obscure,
  Set<FTextFieldVariant> variants,
) {
  final icons = context.theme.icons;
  final l = FLocalizations.of(context) ?? FDefaultLocalizations();
  final hidden = obscure.value;
  return Padding(
    padding: style.obscureButtonPadding,
    child: FButton.icon(
      style: style.obscureButtonStyle,
      onPress: variants.contains(FTextFieldVariant.disabled)
          ? null
          : () => obscure.value = !obscure.value,
      child: (hidden ? icons.eyeClosed : icons.eye)(
        context,
        semanticsLabel: hidden
            ? l.passwordFieldUnobscureTextButtonSemanticsLabel
            : l.passwordFieldObscureTextButtonSemanticsLabel,
      ),
    ),
  );
}
