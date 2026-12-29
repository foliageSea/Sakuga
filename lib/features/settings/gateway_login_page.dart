import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';

import '../../data/gateway/gateway_api.dart';
import '../../data/gateway/gateway_auth.dart';
import '../../shared/localization.dart';
import '../../shared/responsive_button.dart';
import '../../shared/widgets.dart';

const _supportedServerIcons = [
  'assets/icons/servers/jellyfin.png',
  'assets/icons/servers/emby.png',
  'assets/icons/servers/fnos.png',
  'assets/icons/servers/ugreen.png',
];

/// Accept only application destinations, not absolute/protocol-relative URLs.
String gatewayReturnLocation(String? location) {
  if (location == null ||
      location.isEmpty ||
      location.length > 4096 ||
      location.startsWith('//') ||
      location.contains('\\') ||
      location.contains(RegExp(r'[\x00-\x20\x7f]'))) {
    return '/home';
  }
  final uri = Uri.tryParse(location);
  if (uri == null ||
      uri.hasScheme ||
      uri.hasAuthority ||
      uri.hasFragment ||
      uri.pathSegments.any(
        (part) =>
            part == '.' ||
            part == '..' ||
            part.contains('/') ||
            part.contains('\\'),
      )) {
    return '/home';
  }
  final parts = uri.pathSegments;
  if (!uri.path.startsWith('/') || parts.isEmpty) return '/home';
  return switch (parts.first) {
    'home' || 'settings' || 'player' when parts.length == 1 => location,
    'library' when parts.length == 1 || parts.length == 2 => location,
    _ => '/home',
  };
}

class GatewayLoginPage extends ConsumerStatefulWidget {
  const GatewayLoginPage({super.key});

  @override
  ConsumerState<GatewayLoginPage> createState() => _GatewayLoginPageState();
}

class _GatewayLoginPageState extends ConsumerState<GatewayLoginPage> {
  final _password = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || _password.text.isEmpty) return;
    final password = _password.text;
    setState(() {
      _busy = true;
      _error = null;
      _password.clear();
    });
    try {
      await ref.read(gatewayAuthProvider.notifier).login(password);
    } on GatewayFailure catch (error) {
      if (mounted) setState(() => _error = error.code);
    } catch (_) {
      if (mounted) setState(() => _error = 'network');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static Widget _buildPasswordToggle(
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

  String _errorMessage(BuildContext context, String code) {
    final l = context.l10n;
    return switch (code) {
      'auth' || 'siteAuth' => l.webSignInRejected,
      'rateLimited' => l.webSignInRateLimited,
      _ => failureMessage(context, GatewayFailure(code)),
    };
  }

  Widget _buildAppIcon(BuildContext context, {required double size}) {
    final colors = context.theme.colors;
    final isDark = colors.brightness == Brightness.dark;
    return Container(
      width: size,
      height: size,
      padding: EdgeInsets.all(size * 0.18),
      decoration: BoxDecoration(
        color: colors.background,
        borderRadius: BorderRadius.circular(size * 0.25),
        border: Border.all(color: colors.border),
        boxShadow: [
          BoxShadow(
            color: isDark ? const Color(0x4D000000) : const Color(0x18000000),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Image.asset(
        isDark ? 'assets/icons/sakuga-dark.png' : 'assets/icons/sakuga.png',
        excludeFromSemantics: true,
      ),
    );
  }

  Widget _buildServerBadges(BuildContext context, {bool centered = false}) {
    final colors = context.theme.colors;
    final isDark = colors.brightness == Brightness.dark;
    return Wrap(
      alignment: centered ? WrapAlignment.center : WrapAlignment.start,
      spacing: 10,
      runSpacing: 10,
      children: [
        for (final asset in _supportedServerIcons)
          Container(
            width: 34,
            height: 34,
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: isDark
                  ? colors.background.withValues(alpha: 0.72)
                  : colors.background.withValues(alpha: 0.92),
              borderRadius: BorderRadius.circular(9),
              border: Border.all(color: colors.border),
            ),
            child: Image.asset(asset, excludeFromSemantics: true),
          ),
      ],
    );
  }

  Widget _buildFormContent(
    BuildContext context,
    AsyncValue<bool> auth, {
    required bool wide,
  }) {
    final l = context.l10n;
    final theme = context.theme;
    final colors = theme.colors;
    final error = _error;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (wide) ...[
          Row(
            spacing: 10,
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: colors.primary.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(FLucideIcons.lock, size: 16, color: colors.primary),
              ),
              Expanded(
                child: Text(
                  l.webSignIn,
                  style: theme.typography.display.sm.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            l.webSignInSubtitle,
            style: theme.typography.body.sm.copyWith(
              color: colors.mutedForeground,
            ),
          ),
          const SizedBox(height: 28),
        ] else ...[
          Center(child: _buildAppIcon(context, size: 60)),
          const SizedBox(height: 16),
          Text(
            l.appTitle,
            textAlign: TextAlign.center,
            style: theme.typography.display.sm.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            l.webSignInSubtitle,
            textAlign: TextAlign.center,
            style: theme.typography.body.sm.copyWith(
              color: colors.mutedForeground,
            ),
          ),
          const SizedBox(height: 24),
        ],
        if (auth.isLoading || auth.value == true)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 20),
            child: LoadingNotice(),
          )
        else if (auth.hasError)
          ErrorNotice(
            auth.error!,
            onRetry: () => ref.invalidate(gatewayAuthProvider),
          )
        else ...[
          FTextField.password(
            key: const ValueKey('gateway-site-password'),
            autofocus: true,
            style: .delta(
              obscureButtonStyle: .delta(
                decoration: .delta([
                  .remove({FTappableVariant.hovered, FTappableVariant.pressed}),
                ]),
              ),
            ),
            suffixBuilder: _buildPasswordToggle,
            control: .managed(controller: _password),
            label: Text(l.webSitePassword),
            textInputAction: TextInputAction.done,
            enabled: !_busy,
            onSubmit: (_) => _submit(),
          ),
          if (error != null) ...[
            const SizedBox(height: 14),
            DecoratedBox(
              decoration: BoxDecoration(
                color: colors.error.withValues(alpha: 0.1),
                borderRadius: theme.style.borderRadius.md,
                border: Border.all(color: colors.error.withValues(alpha: 0.35)),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 8,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 1),
                      child: Icon(
                        FLucideIcons.circleAlert,
                        size: 16,
                        color: colors.error,
                      ),
                    ),
                    Expanded(
                      child: Text(
                        _errorMessage(context, error),
                        style: theme.typography.body.sm.copyWith(
                          color: colors.error,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: 20),
          LoadingButton(
            key: const ValueKey('gateway-sign-in'),
            loading: _busy,
            mainAxisSize: MainAxisSize.max,
            suffix: const Icon(FLucideIcons.arrowRight),
            onPress: _submit,
            child: Text(l.webSignIn),
          ),
        ],
        if (!wide) ...[
          const SizedBox(height: 24),
          _buildServerBadges(context, centered: true),
        ],
      ],
    );
  }

  Widget _buildWideCard(BuildContext context, AsyncValue<bool> auth) {
    final l = context.l10n;
    final theme = context.theme;
    final colors = theme.colors;
    final isDark = colors.brightness == Brightness.dark;
    final radius = theme.style.borderRadius.lg;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 840),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.background,
          borderRadius: radius,
          border: Border.all(color: colors.border),
          boxShadow: [
            BoxShadow(
              color: isDark ? const Color(0x66000000) : const Color(0x16000000),
              blurRadius: 36,
              offset: const Offset(0, 18),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: radius,
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  flex: 5,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          colors.primary.withValues(
                            alpha: isDark ? 0.20 : 0.12,
                          ),
                          colors.muted.withValues(alpha: isDark ? 0.65 : 0.75),
                        ],
                      ),
                      border: Border(right: BorderSide(color: colors.border)),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(36),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _buildAppIcon(context, size: 64),
                          const SizedBox(height: 24),
                          Text(
                            l.appTitle,
                            style: theme.typography.display.md.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            l.aboutTagline,
                            style: theme.typography.body.md.copyWith(
                              color: colors.mutedForeground,
                              height: 1.5,
                            ),
                          ),
                          const Spacer(),
                          const SizedBox(height: 36),
                          _buildServerBadges(context),
                        ],
                      ),
                    ),
                  ),
                ),
                Expanded(
                  flex: 6,
                  child: Padding(
                    padding: const EdgeInsets.all(36),
                    child: Center(
                      child: _buildFormContent(context, auth, wide: true),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCompactCard(BuildContext context, AsyncValue<bool> auth) {
    final theme = context.theme;
    final colors = theme.colors;
    final isDark = colors.brightness == Brightness.dark;
    final radius = theme.style.borderRadius.lg;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 400),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.background,
          borderRadius: radius,
          border: Border.all(color: colors.border),
          boxShadow: [
            BoxShadow(
              color: isDark ? const Color(0x59000000) : const Color(0x14000000),
              blurRadius: 28,
              offset: const Offset(0, 14),
            ),
          ],
        ),
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: _buildFormContent(context, auth, wide: false),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(gatewayAuthProvider);
    final colors = context.theme.colors;
    final isDark = colors.brightness == Brightness.dark;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return FScaffold(
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(
                painter: _LoginBackdropPainter(
                  primary: colors.primary,
                  border: colors.border,
                  isDark: isDark,
                ),
              ),
            ),
          ),
          LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= 820;
              final card = wide
                  ? _buildWideCard(context, auth)
                  : _buildCompactCard(context, auth);
              final animated = reduceMotion
                  ? card
                  : TweenAnimationBuilder<double>(
                      tween: Tween(begin: 0, end: 1),
                      duration: const Duration(milliseconds: 280),
                      curve: Curves.easeOutCubic,
                      child: card,
                      builder: (context, value, child) => Opacity(
                        opacity: value,
                        child: Transform.translate(
                          offset: Offset(0, 12 * (1 - value)),
                          child: child,
                        ),
                      ),
                    );
              return Center(
                child: SingleChildScrollView(
                  padding: EdgeInsets.all(wide ? 32 : 20),
                  child: animated,
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

class _LoginBackdropPainter extends CustomPainter {
  const _LoginBackdropPainter({
    required this.primary,
    required this.border,
    required this.isDark,
  });

  final Color primary;
  final Color border;
  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    final topGlow = Rect.fromCircle(
      center: Offset(size.width * 0.18, size.height * 0.16),
      radius: size.longestSide * 0.42,
    );
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = RadialGradient(
          colors: [
            primary.withValues(alpha: isDark ? 0.16 : 0.10),
            primary.withValues(alpha: 0),
          ],
        ).createShader(topGlow),
    );

    final bottomGlow = Rect.fromCircle(
      center: Offset(size.width * 0.84, size.height * 0.86),
      radius: size.longestSide * 0.38,
    );
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = RadialGradient(
          colors: [
            primary.withValues(alpha: isDark ? 0.11 : 0.07),
            primary.withValues(alpha: 0),
          ],
        ).createShader(bottomGlow),
    );

    // Subtle dot matrix texture.
    const spacing = 28.0;
    final dotPaint = Paint()
      ..color = border.withValues(alpha: isDark ? 0.22 : 0.35);
    for (var x = spacing / 2; x < size.width; x += spacing) {
      for (var y = spacing / 2; y < size.height; y += spacing) {
        canvas.drawCircle(Offset(x, y), 1, dotPaint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _LoginBackdropPainter oldDelegate) =>
      oldDelegate.primary != primary ||
      oldDelegate.border != border ||
      oldDelegate.isDark != isDark;
}

class GatewaySignOutButton extends ConsumerStatefulWidget {
  const GatewaySignOutButton({super.key});

  @override
  ConsumerState<GatewaySignOutButton> createState() =>
      _GatewaySignOutButtonState();
}

class _GatewaySignOutButtonState extends ConsumerState<GatewaySignOutButton> {
  bool _busy = false;

  Future<void> _signOut() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await ref.read(gatewayAuthProvider.notifier).logout();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return FTooltip(
      tipBuilder: (_, _) => Text(l.webSignOut),
      child: FButton.icon(
        key: const ValueKey('gateway-sign-out'),
        variant: .ghost,
        size: .sm,
        onPress: _busy ? null : _signOut,
        semanticsLabel: l.webSignOut,
        child: const Icon(FLucideIcons.logOut),
      ),
    );
  }
}

String gatewayLoginLocation(Uri intended) => Uri(
  path: '/login',
  queryParameters: {'next': gatewayReturnLocation(intended.toString())},
).toString();

String? gatewayAuthRedirect(AsyncValue<bool> auth, GoRouterState state) {
  final onLogin = state.matchedLocation == '/login';
  if (auth.value != true) {
    return onLogin ? null : gatewayLoginLocation(state.uri);
  }
  return onLogin
      ? gatewayReturnLocation(state.uri.queryParameters['next'])
      : null;
}
