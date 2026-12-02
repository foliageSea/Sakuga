import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

enum AppToastType { info, success, error }

/// Shows a transient message in the app's [FToaster].
/// The returned entry can be dismissed early if the message becomes stale.
FToasterEntry showAppToast(
  BuildContext context,
  String message, {
  AppToastType type = AppToastType.info,
  Key? messageKey,
}) {
  final successColor = context.theme.colors.brightness == Brightness.dark
      ? const Color(0xff4ade80)
      : const Color(0xff15803d);
  return showFToast(
    context: context,
    alignment: .topCenter,
    variant: type == .error ? .destructive : .primary,
    style: type == .success
        ? .delta(
            iconStyle: .delta(color: successColor),
            titleTextStyle: .delta(color: successColor),
          )
        : const .context(),
    icon: switch (type) {
      .info => null,
      .success => const Icon(FLucideIcons.circleCheck),
      .error => const Icon(FLucideIcons.circleAlert),
    },
    title: Text(message, key: messageKey),
  );
}
