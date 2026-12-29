import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/sakuga_database.dart';
import '../../data/gateway/gateway_api.dart';
import '../../data/media_server/media_models.dart';
import 'sqlite_skip_rule_repository_stub.dart'
    if (dart.library.io) 'sqlite_skip_rule_repository.dart'
    as sqlite_skip;

/// Persistence contract for per-series manual intro/outro skip durations (L3).
abstract interface class SkipRuleRepository {
  Future<SeriesSkipRule?> load({
    required String serverId,
    required String seriesId,
  });

  Future<SeriesSkipRule?> save({
    required String serverId,
    required String seriesId,
    int? introSeconds,
    int? outroSeconds,
  });

  Future<void> delete({
    required String serverId,
    required String seriesId,
  });
}

class MemorySkipRuleRepository implements SkipRuleRepository {
  final _rules = <(String, String), SeriesSkipRule>{};

  @override
  Future<SeriesSkipRule?> load({
    required String serverId,
    required String seriesId,
  }) async => _rules[(serverId, seriesId)];

  @override
  Future<SeriesSkipRule?> save({
    required String serverId,
    required String seriesId,
    int? introSeconds,
    int? outroSeconds,
  }) async {
    final normalizedIntro =
        introSeconds != null && introSeconds > 0 ? introSeconds : null;
    final normalizedOutro =
        outroSeconds != null && outroSeconds > 0 ? outroSeconds : null;
    if (normalizedIntro == null && normalizedOutro == null) {
      _rules.remove((serverId, seriesId));
      return null;
    }
    final rule = SeriesSkipRule(
      serverId: serverId,
      seriesId: seriesId,
      introSeconds: normalizedIntro,
      outroSeconds: normalizedOutro,
      updatedAtMs: DateTime.now().toUtc().millisecondsSinceEpoch,
    );
    _rules[(serverId, seriesId)] = rule;
    return rule;
  }

  @override
  Future<void> delete({
    required String serverId,
    required String seriesId,
  }) async {
    _rules.remove((serverId, seriesId));
  }
}

class GatewaySkipRuleRepository implements SkipRuleRepository {
  GatewaySkipRuleRepository(this._api);

  final GatewayApi _api;

  @override
  Future<SeriesSkipRule?> load({
    required String serverId,
    required String seriesId,
  }) async {
    try {
      final raw = await _api.request('GET', [
        'servers',
        serverId,
        'skip-rules',
        seriesId,
      ]);
      if (raw is! Map<String, dynamic>) return null;
      return _decode(serverId, seriesId, raw);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<SeriesSkipRule?> save({
    required String serverId,
    required String seriesId,
    int? introSeconds,
    int? outroSeconds,
  }) async {
    final normalizedIntro =
        introSeconds != null && introSeconds > 0 ? introSeconds : null;
    final normalizedOutro =
        outroSeconds != null && outroSeconds > 0 ? outroSeconds : null;
    if (normalizedIntro == null && normalizedOutro == null) {
      await delete(serverId: serverId, seriesId: seriesId);
      return null;
    }
    final raw = await _api.request(
      'PUT',
      ['servers', serverId, 'skip-rules', seriesId],
      body: {
        'introSeconds': ?normalizedIntro,
        'outroSeconds': ?normalizedOutro,
      },
    );
    if (raw is Map<String, dynamic>) {
      return _decode(serverId, seriesId, raw);
    }
    return SeriesSkipRule(
      serverId: serverId,
      seriesId: seriesId,
      introSeconds: normalizedIntro,
      outroSeconds: normalizedOutro,
      updatedAtMs: DateTime.now().toUtc().millisecondsSinceEpoch,
    );
  }

  @override
  Future<void> delete({
    required String serverId,
    required String seriesId,
  }) async {
    await _api.request('DELETE', ['servers', serverId, 'skip-rules', seriesId]);
  }

  SeriesSkipRule? _decode(
    String serverId,
    String seriesId,
    Map<String, dynamic> map,
  ) {
    final intro = map['introSeconds'] as int?;
    final outro = map['outroSeconds'] as int?;
    final updatedAtMs = map['updatedAtMs'] as int? ?? 0;
    final rule = SeriesSkipRule(
      serverId: serverId,
      seriesId: seriesId,
      introSeconds: intro != null && intro > 0 ? intro : null,
      outroSeconds: outro != null && outro > 0 ? outro : null,
      updatedAtMs: updatedAtMs,
    );
    return rule.isEmpty ? null : rule;
  }
}

/// Bumped whenever a skip rule is saved, deleted, or pulled via gateway sync.
class SkipRuleRevisionNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state++;
}

final skipRuleRevisionProvider =
    NotifierProvider<SkipRuleRevisionNotifier, int>(
      SkipRuleRevisionNotifier.new,
    );

final skipRuleRepositoryProvider = Provider<SkipRuleRepository>((ref) {
  if (kIsWeb) {
    return GatewaySkipRuleRepository(ref.watch(gatewayApiProvider));
  }
  final dbProvider = ref.watch(sakugaDatabaseProvider);
  final repo = sqlite_skip.createSqliteSkipRuleRepository(dbProvider);
  if (repo != null) {
    ref.onDispose(() => sqlite_skip.disposeSqliteSkipRuleRepository(repo));
    return repo;
  }
  return MemorySkipRuleRepository();
});
