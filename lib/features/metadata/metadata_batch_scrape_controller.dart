import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sakuga_media/data/directory_media/directory_media_client.dart';
import 'package:sakuga_media/data/metadata/metadata_batch_scraper.dart';

import '../../data/gateway/gateway_api.dart';
import '../../data/gateway/gateway_metadata.dart';
import '../../data/media_server/media_server_client.dart';
import '../../data/media_server/server_profile.dart';
import '../library/library_providers.dart';
import 'metadata_providers.dart';

final metadataBatchScrapeProvider =
    NotifierProvider<MetadataBatchScrapeController, MetadataScrapeProgress?>(
      MetadataBatchScrapeController.new,
    );

/// Coordinates user-initiated batch metadata scraping across both native
/// (local [MetadataEnricher]) and Web (gateway background job) runtimes.
class MetadataBatchScrapeController extends Notifier<MetadataScrapeProgress?> {
  int _runEpoch = 0;
  bool _cancelled = false;
  Timer? _pollTimer;

  @override
  MetadataScrapeProgress? build() {
    ref.onDispose(() {
      _runEpoch += 1;
      _cancelled = true;
      _pollTimer?.cancel();
      _pollTimer = null;
    });
    return null;
  }

  Future<MetadataScrapeProgress?> start({
    required MediaServerClient client,
    required String userId,
    String? libraryId,
    bool forceRefresh = false,
  }) async {
    final server = client.server;
    if (!server.type.supportsDirectoryMetadata) return null;
    if (state?.running == true) return state;

    final epoch = ++_runEpoch;
    _cancelled = false;
    _pollTimer?.cancel();
    _pollTimer = null;

    if (kIsWeb || server.isGatewayHostedLocal) {
      final gateway = kIsWeb
          ? ref.read(gatewayMetadataClientProvider)
          : switch (ref.read(nativeSyncGatewayApiProvider)) {
              final api? => GatewayMetadataClient(api),
              null => null,
            };
      if (gateway == null) return null;
      return _startWeb(
        epoch: epoch,
        gateway: gateway,
        serverId: server.isGatewayHostedLocal
            ? server.gatewayServerId
            : server.id,
        libraryId: libraryId,
        forceRefresh: forceRefresh,
      );
    }

    if (client is! DirectoryMediaClient) return null;
    final enricher = ref.read(metadataEnricherProvider);
    if (enricher == null) return null;
    final queue = ref.read(metadataScrapeQueueProvider);

    state = MetadataScrapeProgress(serverId: server.id, running: true);
    final finalProgress = await scrapeDirectoryLibrary(
      client: client,
      enricher: enricher,
      serverId: server.id,
      userId: userId,
      libraryId: libraryId,
      serverMode: server.webDavMetadataMode,
      forceRefresh: forceRefresh,
      isCancelled: () => _cancelled || epoch != _runEpoch,
      onProgress: (progress) {
        if (!ref.mounted || epoch != _runEpoch) return;
        state = progress;
      },
      onItemScraped: (normalizedPath, resolved) {
        if (!ref.mounted || epoch != _runEpoch) return;
        queue.notifyChanged(
          serverId: server.id,
          normalizedPath: normalizedPath,
          resolved: resolved,
        );
      },
    );
    if (!ref.mounted || epoch != _runEpoch) return finalProgress;
    state = finalProgress;
    ref.read(metadataCacheRevisionProvider.notifier).bump();
    return finalProgress;
  }

  GatewayMetadataClient? _activeGateway;

  Future<MetadataScrapeProgress?> _startWeb({
    required int epoch,
    required GatewayMetadataClient gateway,
    required String serverId,
    String? libraryId,
    required bool forceRefresh,
  }) async {
    _activeGateway = gateway;
    state = MetadataScrapeProgress(serverId: serverId, running: true);
    final completer = Completer<MetadataScrapeProgress?>();

    try {
      final initial = await gateway.startScrape(
        serverId,
        libraryId: libraryId,
        forceRefresh: forceRefresh,
      );
      if (!ref.mounted || epoch != _runEpoch) return initial;
      state = initial;
      if (!initial.running) {
        ref.read(metadataCacheRevisionProvider.notifier).bump();
        ref.invalidate(libraryViewsProvider);
        return initial;
      }

      var lastCompleted = initial.completed;
      _pollTimer = Timer.periodic(const Duration(milliseconds: 900), (
        timer,
      ) async {
        if (!ref.mounted || epoch != _runEpoch || _cancelled) {
          timer.cancel();
          if (!completer.isCompleted) completer.complete(state);
          return;
        }
        try {
          final status = await gateway.scrapeStatus(serverId);
          if (!ref.mounted || epoch != _runEpoch) {
            timer.cancel();
            if (!completer.isCompleted) completer.complete(status);
            return;
          }
          state = status;
          if (status.completed != lastCompleted) {
            lastCompleted = status.completed;
            ref.read(metadataCacheRevisionProvider.notifier).bump();
          }
          if (!status.running) {
            timer.cancel();
            _pollTimer = null;
            ref.read(metadataCacheRevisionProvider.notifier).bump();
            ref.invalidate(libraryViewsProvider);
            if (!completer.isCompleted) completer.complete(status);
          }
        } catch (_) {
          // Keep polling on transient network hiccups until cancelled or done.
        }
      });
      return await completer.future;
    } catch (_) {
      if (!ref.mounted || epoch != _runEpoch) return null;
      final failed = MetadataScrapeProgress(
        serverId: serverId,
        running: false,
        error: 'scrape_failed',
      );
      state = failed;
      return failed;
    }
  }

  Future<void> cancel() async {
    final current = state;
    if (current == null || !current.running) return;
    _cancelled = true;
    _pollTimer?.cancel();
    _pollTimer = null;
    if (kIsWeb || _activeGateway != null) {
      try {
        final gateway = _activeGateway ?? ref.read(gatewayMetadataClientProvider);
        await gateway?.cancelScrape(current.serverId);
      } catch (_) {}
    }
    if (!ref.mounted) return;
    state = MetadataScrapeProgress(
      serverId: current.serverId,
      running: false,
      completed: current.completed,
      total: current.total,
      matched: current.matched,
      skipped: current.skipped,
      cancelled: true,
    );
  }

  /// Clears a finished/cancelled snapshot so the dialog returns to mode
  /// selection for a fresh run.
  void clearFinished() {
    if (state?.running == true) return;
    state = null;
  }
}
