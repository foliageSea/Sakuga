import 'dart:convert';

import 'package:sakuga_media/data/media_server/media_models.dart';

import '../../core/security/security.dart';
import '../servers/server_directory.dart';

/// Persists per-series manual skip intro/outro rules for Web clients in the
/// gateway's encrypted store, with optional hooks for [SyncService].
class SkipRuleStore {
  SkipRuleStore(this._store);

  static const _namespace = 'skip_rules';

  final EncryptedStore _store;

  Future<void> Function(BoundServer server, SeriesSkipRule rule)? onSaved;
  Future<void> Function(BoundServer server, String seriesId)? onDeleted;

  String _key(BoundServer server, String seriesId) =>
      jsonEncode([server.id, seriesId]);

  Future<SeriesSkipRule?> get(BoundServer server, String seriesId) async {
    final raw = await _store.load(_namespace, _key(server, seriesId));
    if (raw == null) return null;
    try {
      return _decode(server.id, seriesId, raw);
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, SeriesSkipRule>> entries(BoundServer server) async {
    final all = await _store.loadAll(_namespace);
    final result = <String, SeriesSkipRule>{};
    for (final entry in all.entries) {
      try {
        final key = jsonDecode(entry.key);
        if (key is! List || key.length != 2) continue;
        if (key[0] != server.id || key[1] is! String) continue;
        final seriesId = key[1] as String;
        final parsed = _decode(server.id, seriesId, entry.value);
        if (parsed != null && !parsed.isEmpty) {
          result[seriesId] = parsed;
        }
      } catch (_) {}
    }
    return result;
  }

  Future<void> save(
    BoundServer server,
    SeriesSkipRule rule, {
    bool notifySync = true,
  }) async {
    if (rule.isEmpty) {
      await delete(server, rule.seriesId, notifySync: notifySync);
      return;
    }
    await _store.save(
      _namespace,
      _key(server, rule.seriesId),
      jsonEncode({
        if (rule.hasIntro) 'introSeconds': rule.introSeconds,
        if (rule.hasOutro) 'outroSeconds': rule.outroSeconds,
        'updatedAtMs': rule.updatedAtMs,
      }),
    );
    if (notifySync) {
      await onSaved?.call(server, rule);
    }
  }

  Future<void> delete(
    BoundServer server,
    String seriesId, {
    bool notifySync = true,
  }) async {
    await _store.delete(_namespace, _key(server, seriesId));
    if (notifySync) {
      await onDeleted?.call(server, seriesId);
    }
  }

  Future<void> removeServer(BoundServer server) async {
    final all = await _store.loadAll(_namespace);
    for (final rawKey in all.keys) {
      try {
        final key = jsonDecode(rawKey);
        if (key is List && key.length == 2 && key[0] == server.id) {
          await _store.delete(_namespace, rawKey);
        }
      } catch (_) {}
    }
  }

  SeriesSkipRule? _decode(String serverId, String seriesId, String raw) {
    final map = jsonDecode(raw) as Map<String, dynamic>;
    final intro = map['introSeconds'] as int?;
    final outro = map['outroSeconds'] as int?;
    final updatedAtMs = map['updatedAtMs'] as int?;
    if (updatedAtMs == null || updatedAtMs < 0) return null;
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
