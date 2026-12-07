import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'gateway_api.dart';

final gatewayAuthProvider = AsyncNotifierProvider<GatewayAuth, bool>(
  GatewayAuth.new,
);

class GatewayAuth extends AsyncNotifier<bool> {
  @override
  Future<bool> build() async {
    final api = ref.watch(gatewayApiProvider);
    final subscription = api.expired.listen((_) {
      if (ref.mounted && state.value == true) {
        api.sessionChanged();
        state = const AsyncData(false);
      }
    });
    ref.onDispose(() => unawaited(subscription.cancel()));
    final result = await api.request('GET', ['auth', 'session']);
    return _sessionValue(result);
  }

  Future<void> login(String password) async {
    final api = ref.read(gatewayApiProvider);
    final result = await api.request(
      'POST',
      ['auth', 'login'],
      body: {'password': password},
    );
    if (!_sessionValue(result)) throw const GatewayFailure('siteAuth');
    if (ref.mounted) {
      api.sessionChanged();
      state = const AsyncData(true);
    }
  }

  Future<void> logout() async {
    final api = ref.read(gatewayApiProvider);
    try {
      await api.request('POST', ['auth', 'logout']);
    } on GatewayFailure catch (error) {
      if (error.code != 'siteAuth') rethrow;
    }
    if (ref.mounted) {
      api.sessionChanged();
      state = const AsyncData(false);
    }
  }

  static bool _sessionValue(Object? result) {
    if (result case {'authenticated': final bool value}) return value;
    throw const GatewayFailure('invalidData');
  }
}
