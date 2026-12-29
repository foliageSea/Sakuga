import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

/// Keep button labels inside the available width, including at large text scales.
Widget responsiveButtonContent(
  BuildContext context,
  FButtonStyle style,
  TextStyle textStyle,
  IconThemeData iconStyle,
  FCircularProgressStyle progressStyle,
  Widget? child,
) => Flexible(child: child!);

/// Shared button with a built-in loading state that displays a compact spinner
/// prefix alongside the label and disables interaction while [loading] is true.
class LoadingButton extends StatelessWidget {
  const LoadingButton({
    required this.loading,
    required this.onPress,
    required this.child,
    this.prefix,
    this.suffix,
    this.semanticsLabel,
    this.variant = FButtonVariant.primary,
    this.size = FButtonSizeVariant.md,
    this.mainAxisSize = MainAxisSize.min,
    this.spinnerSize = 14,
    super.key,
  });

  final bool loading;
  final VoidCallback? onPress;
  final Widget child;
  final Widget? prefix;
  final Widget? suffix;
  final String? semanticsLabel;
  final FButtonVariant variant;
  final FButtonSizeVariant size;
  final MainAxisSize mainAxisSize;
  final double spinnerSize;

  @override
  Widget build(BuildContext context) => FButton(
    builder: responsiveButtonContent,
    variant: variant,
    size: size,
    mainAxisSize: mainAxisSize,
    semanticsLabel: semanticsLabel,
    prefix: loading
        ? SizedBox.square(
            dimension: spinnerSize,
            child: const FCircularProgress(),
          )
        : prefix,
    suffix: suffix,
    onPress: loading ? null : onPress,
    child: child,
  );
}
