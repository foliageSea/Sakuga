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

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final auth = ref.watch(gatewayAuthProvider);
    final error = _error;
    return FScaffold(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Surface(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Image.asset(
                    'assets/icons/sakuga.png',
                    height: 56,
                    width: 56,
                    excludeFromSemantics: true,
                  ),
                  const SizedBox(height: 16),
                  Text(
                    l.appTitle,
                    textAlign: TextAlign.center,
                    style: context.theme.typography.body.xl.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 24),
                  if (auth.isLoading || auth.value == true)
                    const LoadingNotice()
                  else if (auth.hasError)
                    ErrorNotice(
                      auth.error!,
                      onRetry: () => ref.invalidate(gatewayAuthProvider),
                    )
                  else ...[
                    FTextField.password(
                      key: const ValueKey('gateway-site-password'),
                      control: .managed(controller: _password),
                      label: Text(l.webSitePassword),
                      textInputAction: TextInputAction.done,
                      enabled: !_busy,
                      onSubmit: (_) => _submit(),
                    ),
                    if (error != null) ...[
                      const SizedBox(height: 12),
                      Text(switch (error) {
                        'auth' || 'siteAuth' => l.webSignInRejected,
                        'rateLimited' => l.webSignInRateLimited,
                        _ => failureMessage(context, GatewayFailure(error)),
                      }, style: TextStyle(color: context.theme.colors.error)),
                    ],
                    const SizedBox(height: 16),
                    FButton(
                      key: const ValueKey('gateway-sign-in'),
                      builder: responsiveButtonContent,
                      onPress: _busy ? null : _submit,
                      child: Text(l.webSignIn),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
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
