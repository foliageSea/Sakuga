import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:sakuga_media/data/directory_media/directory_media_client.dart';
import 'package:sakuga_media/data/media_server/media_models.dart';
import 'package:sakuga_media/data/media_server/server_profile.dart';
import 'package:sakuga_media/data/metadata/bangumi_provider.dart';
import 'package:sakuga_media/data/metadata/metadata_batch_scraper.dart';
import 'package:sakuga_media/data/metadata/metadata_enricher.dart';
import 'package:sakuga_media/data/metadata/metadata_models.dart';
import 'package:sakuga_media/data/metadata/metadata_probe.dart';
import 'package:sakuga_media/data/metadata/metadata_provider.dart';
import 'package:sakuga_media/data/metadata/metadata_proxy.dart';
import 'package:sakuga_media/data/metadata/metadata_store.dart';
import 'package:sakuga_media/data/metadata/sqlite_metadata_store.dart';
import 'package:sakuga_media/data/metadata/tmdb_provider.dart';
import 'package:sakuga_media/data/webdav/webdav_protocol.dart';
import 'package:sqlite3/open.dart' as sqlite_open;
import 'package:sqlite3/sqlite3.dart';

import '../../core/http/api_error.dart';
import '../../core/security/security.dart';

bool _backendLinuxSqliteHooked = false;

void _ensureSqliteLoaded() {
  if (_backendLinuxSqliteHooked) return;
  _backendLinuxSqliteHooked = true;
  if (Platform.isLinux) {
    sqlite_open.open.overrideFor(sqlite_open.OperatingSystem.linux, () {
      try {
        return DynamicLibrary.open('libsqlite3.so');
      } on ArgumentError {
        return DynamicLibrary.open('libsqlite3.so.0');
      }
    });
  }
}

/// Manages WebDAV/SMB metadata scraping, SQLite cache, encrypted provider
/// tokens, and strict isolated outbound policies for the self-hosted gateway.
class MetadataService {
  MetadataService._({
    required EncryptedStore encryptedStore,
    required Database db,
    required MetadataConfig config,
    String defaultProxyUrl = '',
    MetadataProvider? bangumiOverride,
    MetadataProvider? tmdbOverride,
    Iterable<Uri> extraAllowedImageOrigins = const [],
    bool allowLoopbackForTesting = false,
  }) : _encryptedStore = encryptedStore,
       _db = db,
       _store = SqliteMetadataStore(db),
       _config = config,
       _defaultProxyUrl = defaultProxyUrl,
       _bangumiOverride = bangumiOverride,
       _tmdbOverride = tmdbOverride,
       _extraAllowedImageOrigins = Set.unmodifiable(extraAllowedImageOrigins),
       _allowLoopbackForTesting = allowLoopbackForTesting {
    _rebuildRuntime();
  }

  static const _namespace = 'metadata';
  static const _configKey = 'config';

  static final _defaultApiOrigins = <Uri>[
    Uri.parse('https://api.bgm.tv'),
    Uri.parse('https://api.themoviedb.org'),
  ];
  static final _defaultImageOrigins = <Uri>[
    Uri.parse('https://lain.bgm.tv'),
    Uri.parse('https://image.tmdb.org'),
  ];

  static Future<MetadataService> open({
    required EncryptedStore encryptedStore,
    String? databasePath,
    String defaultProxyUrl = '',
    MetadataProvider? bangumiOverride,
    MetadataProvider? tmdbOverride,
    Iterable<Uri> extraAllowedImageOrigins = const [],
    bool allowLoopbackForTesting = false,
  }) async {
    _ensureSqliteLoaded();
    final Database db;
    if (databasePath != null && databasePath.isNotEmpty) {
      final file = File(databasePath);
      if (!await file.parent.exists()) {
        await file.parent.create(recursive: true);
      }
      db = sqlite3.open(databasePath);
      db.execute('PRAGMA journal_mode = WAL;');
    } else {
      db = sqlite3.openInMemory();
    }
    db.execute('PRAGMA synchronous = NORMAL;');
    db.execute('PRAGMA foreign_keys = ON;');
    db.execute('PRAGMA busy_timeout = 5000;');
    SqliteMetadataStore.ensureTables(db);

    final saved = await encryptedStore.load(_namespace, _configKey);
    final config = saved == null
        ? const MetadataConfig()
        : _decodeConfig(saved);

    return MetadataService._(
      encryptedStore: encryptedStore,
      db: db,
      config: config,
      defaultProxyUrl: defaultProxyUrl,
      bangumiOverride: bangumiOverride,
      tmdbOverride: tmdbOverride,
      extraAllowedImageOrigins: extraAllowedImageOrigins,
      allowLoopbackForTesting: allowLoopbackForTesting,
    );
  }

  final EncryptedStore _encryptedStore;
  final Database _db;
  final SqliteMetadataStore _store;
  final String _defaultProxyUrl;
  final MetadataProvider? _bangumiOverride;
  final MetadataProvider? _tmdbOverride;
  final Set<Uri> _extraAllowedImageOrigins;
  final bool _allowLoopbackForTesting;
  final _codec = WebDavPathCodec();
  final _bgQueue = <({
    String key,
    String serverId,
    String path,
    bool isDir,
    MetadataMediaKind kind,
    String name,
    MetadataSourceMode? sourceMode,
    bool fetchEpisodes,
  })>[];
  final _bgKeys = <String>{};
  int _bgActive = 0;

  MetadataConfig _config;
  late OutboundPolicy _apiPolicy;
  late OutboundPolicy _imagePolicy;
  late MetadataEnricher _enricher;
  final _dios = <Dio>[];
  final _batchJobs = <String, _BatchScrapeJob>{};
  bool _closed = false;

  MetadataStore get store => _store;
  MetadataConfig get config => _config;
  MetadataEnricher get enricher => _enricher;

  /// Returns an isolated [OutboundPolicy] if [target] points to an explicitly
  /// permitted metadata image host (Bangumi / TMDB / validated mirror).
  OutboundPolicy? imagePolicyFor(Uri target) {
    if (_closed) return null;
    try {
      _imagePolicy.requireAllowed(target);
      return _imagePolicy;
    } catch (_) {
      return null;
    }
  }

  JsonObject publicSettings() {
    final stats = _store.stats();
    return {
      'enabled': _config.enabled,
      'sourceMode': _config.sourceMode.name,
      'language': _config.language,
      'tmdbApiBaseUrl': _config.tmdbApiBaseUrl,
      'tmdbImageBaseUrl': _config.tmdbImageBaseUrl,
      'proxyUrl': _config.proxyUrl,
      'envProxyConfigured': _defaultProxyUrl.isNotEmpty,
      'hasTmdbToken': _config.hasTmdbToken,
      'hasBangumiToken': _config.bangumiAccessToken.trim().isNotEmpty,
      'stats': {
        'bindings': stats.bindings,
        'entities': stats.entities,
        'episodes': stats.episodes,
      },
    };
  }

  Future<JsonObject> updateSettings(JsonObject input) async {
    final enabled = flag(input, 'enabled');
    final sourceModeRaw = str(input, 'sourceMode', max: 32);
    final languageRaw = str(input, 'language', max: 16);
    final tmdbTokenRaw = str(input, 'tmdbReadAccessToken', max: 2048);
    final bangumiTokenRaw = str(input, 'bangumiAccessToken', max: 2048);
    final clearTmdbToken = flag(input, 'clearTmdbToken') ?? false;
    final clearBangumiToken = flag(input, 'clearBangumiToken') ?? false;
    final tmdbApiRaw = str(input, 'tmdbApiBaseUrl', max: 512);
    final tmdbImageRaw = str(input, 'tmdbImageBaseUrl', max: 512);
    final proxyRaw = str(input, 'proxyUrl', max: 512);

    MetadataSourceMode? sourceMode;
    if (sourceModeRaw != null) {
      sourceMode = MetadataSourceMode.values
          .where((m) => m.name == sourceModeRaw)
          .firstOrNull;
      if (sourceMode == null) throw ApiError.invalid;
    }

    String? language;
    if (languageRaw != null) {
      if (languageRaw != 'zh-CN' && languageRaw != 'en-US') {
        throw ApiError.invalid;
      }
      language = languageRaw;
    }

    final nextApiBase = tmdbApiRaw == null
        ? _config.tmdbApiBaseUrl
        : _validateOptionalHttpsBaseUrl(tmdbApiRaw);
    final nextImageBase = tmdbImageRaw == null
        ? _config.tmdbImageBaseUrl
        : _validateOptionalHttpsBaseUrl(tmdbImageRaw);
    final nextProxyUrl = proxyRaw == null
        ? _config.proxyUrl
        : _validateOptionalProxyUrl(proxyRaw);

    final nextTmdbToken = clearTmdbToken
        ? ''
        : (tmdbTokenRaw != null && tmdbTokenRaw.trim().isNotEmpty
              ? tmdbTokenRaw.trim()
              : _config.tmdbReadAccessToken);
    final nextBangumiToken = clearBangumiToken
        ? ''
        : (bangumiTokenRaw != null && bangumiTokenRaw.trim().isNotEmpty
              ? bangumiTokenRaw.trim()
              : _config.bangumiAccessToken);

    final nextConfig = _config.copyWith(
      enabled: enabled ?? _config.enabled,
      sourceMode: sourceMode ?? _config.sourceMode,
      language: language ?? _config.language,
      tmdbReadAccessToken: nextTmdbToken,
      tmdbApiBaseUrl: nextApiBase,
      tmdbImageBaseUrl: nextImageBase,
      bangumiAccessToken: nextBangumiToken,
      proxyUrl: nextProxyUrl,
    );

    await _encryptedStore.save(
      _namespace,
      _configKey,
      _encodeConfig(nextConfig),
    );
    _config = nextConfig;
    _rebuildRuntime();
    return publicSettings();
  }

  /// Probes Bangumi (and TMDB when configured) using draft or persisted
  /// metadata settings and proxy configuration without persisting changes.
  Future<JsonObject> testConnection(JsonObject input) async {
    final tmdbTokenRaw = str(input, 'tmdbReadAccessToken', max: 2048);
    final bangumiTokenRaw = str(input, 'bangumiAccessToken', max: 2048);
    final tmdbApiRaw = str(input, 'tmdbApiBaseUrl', max: 512);
    final proxyRaw = str(input, 'proxyUrl', max: 512);

    final effectiveApiBase = tmdbApiRaw == null
        ? _config.tmdbApiBaseUrl
        : _validateOptionalHttpsBaseUrl(tmdbApiRaw);
    final effectiveProxyInput = proxyRaw == null
        ? _config.proxyUrl
        : _validateOptionalProxyUrl(proxyRaw);
    final effectiveProxy = effectiveProxyInput.isNotEmpty
        ? effectiveProxyInput
        : _defaultProxyUrl;
    final proxyUri = effectiveProxy.isEmpty
        ? null
        : parseMetadataProxyUrl(effectiveProxy)?.uri;

    final tmdbToken =
        (tmdbTokenRaw != null && tmdbTokenRaw.trim().isNotEmpty)
        ? tmdbTokenRaw.trim()
        : _config.tmdbReadAccessToken;
    final bangumiToken =
        (bangumiTokenRaw != null && bangumiTokenRaw.trim().isNotEmpty)
        ? bangumiTokenRaw.trim()
        : _config.bangumiAccessToken;

    final tmdbUrl = effectiveApiBase.isEmpty
        ? MetadataConfig.defaultTmdbApiBaseUrl
        : effectiveApiBase;
    final bangumiOrigin = Uri.parse(MetadataConfig.defaultBangumiApiBaseUrl);
    final tmdbOrigin = Uri.parse(tmdbUrl);

    final testPolicy = OutboundPolicy(
      allowedOrigins: [
        ..._defaultApiOrigins,
        Uri(scheme: tmdbOrigin.scheme, host: tmdbOrigin.host, port: tmdbOrigin.port),
      ],
      allowWebAuthorization: false,
      httpProxy: proxyUri,
    );

    Dio makeDio(Uri origin) => Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 8),
        sendTimeout: const Duration(seconds: 8),
        receiveTimeout: const Duration(seconds: 12),
        followRedirects: false,
      ),
    )..httpClientAdapter = IOHttpClientAdapter(
        createHttpClient: () => testPolicy.createClient(origin: origin),
      );

    final bgmDio = makeDio(bangumiOrigin);
    final tmdbDio = makeDio(tmdbOrigin);
    try {
      final result = await probeMetadataConnection(
        bangumiDio: bgmDio,
        tmdbDio: tmdbDio,
        bangumiAccessToken: bangumiToken,
        tmdbReadAccessToken: tmdbToken,
        tmdbApiBaseUrl: tmdbUrl,
        userAgent: _config.userAgent,
      );
      return result.toJson();
    } finally {
      bgmDio.close(force: true);
      tmdbDio.close(force: true);
    }
  }

  void clearCache({bool preserveManual = false}) {
    _store.clearAll(preserveManual: preserveManual);
  }

  void clearServerCache(String serverId, {bool preserveManual = false}) {
    _store.clearServer(serverId, preserveManual: preserveManual);
  }

  Future<List<JsonObject>> search(
    String serverId,
    JsonObject input, {
    String? Function(String url)? registerPreviewImage,
  }) async {
    final query = str(input, 'query', max: 256)?.trim();
    if (query == null || query.isEmpty) throw ApiError.invalid;
    final kindRaw = str(input, 'mediaKind', max: 32) ?? 'series';
    final kind = MetadataMediaKind.values
        .where((k) => k.name == kindRaw)
        .firstOrNull;
    if (kind == null) throw ApiError.invalid;

    MetadataProviderKind? provider;
    final providerRaw = str(input, 'provider', max: 32);
    if (providerRaw != null && providerRaw.isNotEmpty) {
      provider = MetadataProviderKind.values
          .where((p) => p.name == providerRaw)
          .firstOrNull;
      if (provider == null) throw ApiError.invalid;
    }

    final year = number(input, 'year', min: 1900, max: 2035);
    final candidates = await _enricher.searchManual(
      query,
      kind: kind,
      provider: provider,
      year: year,
    );

    return [
      for (final c in candidates)
        {
          'provider': c.provider.name,
          'externalId': c.externalId,
          'mediaKind': c.mediaKind.name,
          'title': c.title,
          if (c.originalTitle != null) 'originalTitle': c.originalTitle,
          if (c.year != null) 'year': c.year,
          if (c.posterUrl != null)
            'posterUrl': registerPreviewImage?.call(c.posterUrl!) ?? c.posterUrl,
          if (c.backdropUrl != null)
            'backdropUrl':
                registerPreviewImage?.call(c.backdropUrl!) ?? c.backdropUrl,
          if (c.overview != null) 'overview': c.overview,
          if (c.rating != null) 'rating': c.rating,
          'score': c.score,
        },
    ];
  }

  Future<String> setManualBinding(String serverId, JsonObject input) async {
    final rawPath = str(input, 'path', max: 2048);
    if (rawPath == null || rawPath.trim().isEmpty) throw ApiError.invalid;
    final providerRaw = str(input, 'provider', max: 32);
    final provider = MetadataProviderKind.values
        .where((p) => p.name == providerRaw)
        .firstOrNull;
    final externalId = str(input, 'externalId', max: 128)?.trim();
    final kindRaw = str(input, 'mediaKind', max: 32);
    final kind = MetadataMediaKind.values
        .where((k) => k.name == kindRaw)
        .firstOrNull;
    if (provider == null ||
        externalId == null ||
        externalId.isEmpty ||
        kind == null) {
      throw ApiError.invalid;
    }
    final seasonNumber = number(input, 'seasonNumber', min: 0, max: 99);
    final normalizedPath = WebDavPathCodec.normalizeRelativePath(rawPath);
    await _enricher.applyManualMatch(
      serverId: serverId,
      normalizedPath: normalizedPath,
      provider: provider,
      externalId: externalId,
      mediaKind: kind,
      seasonNumber: seasonNumber,
    );
    return normalizedPath;
  }

  String clearBinding(String serverId, String rawPath) {
    if (rawPath.trim().isEmpty) throw ApiError.invalid;
    final normalizedPath = WebDavPathCodec.normalizeRelativePath(rawPath);
    _enricher.clearMatch(serverId, normalizedPath);
    return normalizedPath;
  }

  /// Non-blocking Stage-2 background enrichment for WebDAV browse items.
  void enqueueWebDavItems(
    ServerProfile server,
    List<MediaItem> items, {
    bool fetchEpisodes = false,
  }) {
    if (_closed || !server.isWebDavMetadataEnabled) return;
    final sourceMode = switch (server.webDavMetadataMode) {
      WebDavMetadataMode.off => null,
      WebDavMetadataMode.auto => MetadataSourceMode.auto,
      WebDavMetadataMode.bangumi => MetadataSourceMode.bangumi,
      WebDavMetadataMode.tmdb => MetadataSourceMode.tmdb,
    };
    for (final item in items) {
      if (item.type != MediaType.series && item.type != MediaType.movie) {
        continue;
      }
      if (item.poster != null &&
          item.overview != null &&
          item.overview!.isNotEmpty) {
        continue;
      }
      final path = _codec.decode(item.id);
      if (path == null || path == '/') continue;
      final norm = WebDavPathCodec.normalizeRelativePath(path);
      final key = '${server.id}\u0000$norm\u0000$fetchEpisodes';
      if (!_bgKeys.add(key)) continue;
      if (_bgQueue.length >= 64) {
        _bgKeys.remove(key);
        break;
      }
      _bgQueue.add((
        key: key,
        serverId: server.id,
        path: norm,
        isDir: _codec.isFolderId(item.id),
        kind: item.type == MediaType.series
            ? MetadataMediaKind.series
            : MetadataMediaKind.movie,
        name: item.name,
        sourceMode: sourceMode,
        fetchEpisodes: fetchEpisodes,
      ));
    }
    _pumpBackground();
  }

  void _pumpBackground() {
    if (_closed) return;
    while (_bgActive < 2 && _bgQueue.isNotEmpty) {
      final task = _bgQueue.removeAt(0);
      _bgActive++;
      unawaited(
        _enricher
            .enrichPath(
              serverId: task.serverId,
              normalizedPath: task.path,
              isDirectory: task.isDir,
              mediaKind: task.kind,
              displayName: task.name,
              enabledOverride: true,
              sourceModeOverride: task.sourceMode,
              fetchEpisodes: task.fetchEpisodes,
            )
            .catchError((Object _) => null)
            .whenComplete(() {
              _bgActive--;
              _bgKeys.remove(task.key);
              _pumpBackground();
            }),
      );
    }
  }

  void _rebuildRuntime() {
    for (final dio in _dios) {
      dio.close(force: true);
    }
    _dios.clear();

    final apiOrigins = <Uri>[..._defaultApiOrigins];
    final imageOrigins = <Uri>[
      ..._defaultImageOrigins,
      ..._extraAllowedImageOrigins,
    ];
    if (_config.tmdbApiBaseUrl.isNotEmpty) {
      final uri = Uri.parse(_config.tmdbApiBaseUrl);
      apiOrigins.add(Uri(scheme: uri.scheme, host: uri.host, port: uri.port));
    }
    if (_config.tmdbImageBaseUrl.isNotEmpty) {
      final uri = Uri.parse(_config.tmdbImageBaseUrl);
      imageOrigins.add(Uri(scheme: uri.scheme, host: uri.host, port: uri.port));
    }

    final effectiveProxyRaw = _config.proxyUrl.trim().isNotEmpty
        ? _config.proxyUrl
        : _defaultProxyUrl;
    Uri? proxyUri;
    try {
      proxyUri = parseMetadataProxyUrl(effectiveProxyRaw)?.uri;
    } on FormatException {
      proxyUri = null;
    }

    _apiPolicy = OutboundPolicy(
      allowedOrigins: apiOrigins,
      allowWebAuthorization: false,
      httpProxy: proxyUri,
    );
    _imagePolicy = OutboundPolicy(
      allowedOrigins: imageOrigins,
      allowWebAuthorization: false,
      allowLoopbackForTesting: _allowLoopbackForTesting,
      httpProxy: proxyUri,
    );

    final bangumiOrigin = Uri.parse(MetadataConfig.defaultBangumiApiBaseUrl);
    final tmdbOrigin = Uri.parse(_config.effectiveTmdbApiBaseUrl);

    final bgmProvider =
        _bangumiOverride ??
        BangumiProvider(
          dio: _pinnedDio(bangumiOrigin),
          accessToken: _config.bangumiAccessToken,
          userAgent: _config.userAgent,
        );
    final tmdbProvider =
        _tmdbOverride ??
        (_config.hasTmdbToken
            ? TmdbProvider(
                readAccessToken: _config.tmdbReadAccessToken,
                dio: _pinnedDio(tmdbOrigin),
                apiBaseUrl: _config.effectiveTmdbApiBaseUrl,
                imageBaseUrl: _config.effectiveTmdbImageBaseUrl,
              )
            : null);

    _enricher = MetadataEnricher(
      store: _store,
      config: _config,
      bangumi: bgmProvider,
      tmdb: tmdbProvider,
    );
  }

  Dio _pinnedDio(Uri origin) {
    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 8),
        sendTimeout: const Duration(seconds: 8),
        receiveTimeout: const Duration(seconds: 15),
        followRedirects: false,
      ),
    )..httpClientAdapter = IOHttpClientAdapter(
        createHttpClient: () => _apiPolicy.createClient(origin: origin),
      );
    _dios.add(dio);
    return dio;
  }

  static String _validateOptionalHttpsBaseUrl(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    final uri = Uri.tryParse(trimmed);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.authority.contains('@') ||
        uri.hasQuery ||
        uri.hasFragment) {
      throw ApiError.invalid;
    }
    final hostLower = uri.host.toLowerCase();
    if (hostLower == 'localhost' ||
        hostLower.endsWith('.localhost') ||
        hostLower == 'metadata.google.internal') {
      throw ApiError.invalid;
    }
    final literal = InternetAddress.tryParse(uri.host);
    if (literal != null && _isPrivateOrSpecial(literal)) {
      throw ApiError.invalid;
    }
    return trimmed.endsWith('/')
        ? trimmed.substring(0, trimmed.length - 1)
        : trimmed;
  }

  static bool _isPrivateOrSpecial(InternetAddress addr) {
    if (addr.isLoopback || addr.isLinkLocal || addr.isMulticast) return true;
    final b = addr.rawAddress;
    if (addr.type == InternetAddressType.IPv4 && b.length == 4) {
      if (b[0] == 10 || b[0] == 127 || b[0] == 0) return true;
      if (b[0] == 172 && b[1] >= 16 && b[1] <= 31) return true;
      if (b[0] == 192 && b[1] == 168) return true;
      if (b[0] == 169 && b[1] == 254) return true;
      if (b[0] == 100 && b[1] >= 64 && b[1] <= 127) return true;
    }
    if (addr.type == InternetAddressType.IPv6 && b.length == 16) {
      if ((b[0] & 0xfe) == 0xfc) return true; // fc00::/7 ULA
    }
    return false;
  }

  static String _validateOptionalProxyUrl(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    try {
      return parseMetadataProxyUrl(trimmed)!.normalizedUrl;
    } on FormatException {
      throw ApiError.invalid;
    }
  }

  static String _encodeConfig(MetadataConfig config) => jsonEncode({
    'enabled': config.enabled,
    'sourceMode': config.sourceMode.name,
    'language': config.language,
    'tmdbReadAccessToken': config.tmdbReadAccessToken,
    'tmdbApiBaseUrl': config.tmdbApiBaseUrl,
    'tmdbImageBaseUrl': config.tmdbImageBaseUrl,
    'bangumiAccessToken': config.bangumiAccessToken,
    'proxyUrl': config.proxyUrl,
  });

  static MetadataConfig _decodeConfig(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return const MetadataConfig();
      final modeName = decoded['sourceMode'] as String?;
      final mode =
          MetadataSourceMode.values
              .where((m) => m.name == modeName)
              .firstOrNull ??
          MetadataSourceMode.auto;
      final lang = decoded['language'] as String?;
      return MetadataConfig(
        enabled: decoded['enabled'] == true,
        sourceMode: mode,
        language: lang == 'en-US' ? 'en-US' : 'zh-CN',
        tmdbReadAccessToken: decoded['tmdbReadAccessToken'] as String? ?? '',
        tmdbApiBaseUrl: decoded['tmdbApiBaseUrl'] as String? ?? '',
        tmdbImageBaseUrl: decoded['tmdbImageBaseUrl'] as String? ?? '',
        bangumiAccessToken: decoded['bangumiAccessToken'] as String? ?? '',
        proxyUrl: decoded['proxyUrl'] as String? ?? '',
      );
    } catch (_) {
      return const MetadataConfig();
    }
  }

  /// Starts (or returns the active) background batch scrape job for [serverId].
  MetadataScrapeProgress startBatchScrape({
    required String serverId,
    required DirectoryMediaClient client,
    required String userId,
    String? libraryId,
    WebDavMetadataMode? serverMode,
    bool forceRefresh = false,
  }) {
    if (_closed) {
      return MetadataScrapeProgress(serverId: serverId, running: false);
    }
    final existing = _batchJobs[serverId];
    if (existing != null && existing.progress.running) {
      return existing.progress;
    }
    final job = _BatchScrapeJob(
      MetadataScrapeProgress(serverId: serverId, running: true),
    );
    _batchJobs[serverId] = job;
    unawaited(
      scrapeDirectoryLibrary(
        client: client,
        enricher: _enricher,
        serverId: serverId,
        userId: userId,
        libraryId: libraryId,
        serverMode: serverMode,
        forceRefresh: forceRefresh,
        isCancelled: () => _closed || job.cancelled,
        onProgress: (progress) {
          if (_batchJobs[serverId] == job) {
            job.progress = progress;
          }
        },
      ).catchError((Object _) {
        final failed = MetadataScrapeProgress(
          serverId: serverId,
          running: false,
          completed: job.progress.completed,
          total: job.progress.total,
          matched: job.progress.matched,
          skipped: job.progress.skipped,
          cancelled: job.cancelled,
          error: job.cancelled ? null : 'scrape_failed',
        );
        if (_batchJobs[serverId] == job) {
          job.progress = failed;
        }
        return failed;
      }),
    );
    return job.progress;
  }

  MetadataScrapeProgress batchScrapeStatus(String serverId) {
    final job = _batchJobs[serverId];
    if (job == null) {
      return MetadataScrapeProgress(serverId: serverId, running: false);
    }
    return job.progress;
  }

  void cancelBatchScrape(String serverId) {
    final job = _batchJobs[serverId];
    if (job == null) return;
    job.cancelled = true;
    if (job.progress.running) {
      job.progress = MetadataScrapeProgress(
        serverId: serverId,
        running: false,
        completed: job.progress.completed,
        total: job.progress.total,
        matched: job.progress.matched,
        skipped: job.progress.skipped,
        cancelled: true,
      );
    }
  }

  void close() {
    if (_closed) return;
    _closed = true;
    for (final job in _batchJobs.values) {
      job.cancelled = true;
    }
    _batchJobs.clear();
    _bgQueue.clear();
    _bgKeys.clear();
    for (final dio in _dios) {
      dio.close(force: true);
    }
    _dios.clear();
    _db.dispose();
  }
}

final class _BatchScrapeJob {
  _BatchScrapeJob(this.progress);

  MetadataScrapeProgress progress;
  bool cancelled = false;
}
