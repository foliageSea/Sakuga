import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:logging/logging.dart';
import 'package:sakuga_media/core/app_exception.dart';
import 'package:sakuga_media/data/emby/emby_protocol.dart';
import 'package:sakuga_media/data/fnmovie/fnmovie_protocol.dart';
import 'package:sakuga_media/data/jellyfin/jellyfin_protocol.dart';
import 'package:sakuga_media/data/local/local_media_client.dart';
import 'package:sakuga_media/data/media_server/media_models.dart';
import 'package:sakuga_media/data/media_server/playback_models.dart';
import 'package:sakuga_media/data/media_server/playback_resource.dart';
import 'package:sakuga_media/data/media_server/server_profile.dart';
import 'package:sakuga_media/data/ugreen/ugreen_transport.dart';
import 'package:sakuga_media/data/webdav/webdav_auth.dart';

import '../../core/security/security.dart';

part 'stream_hls.dart';
part 'stream_http.dart';

final _mediaLog = Logger('sakuga.backend.Media');
const _warningWindow = Duration(seconds: 30);

class RegisteredPlayback implements WebDavPlaybackResource {
  RegisteredPlayback._(this.url, this.format, this.subtitles, this._close);

  @override
  final String url;
  final String format;
  @override
  final List<SubtitleSource> subtitles;
  final void Function() _close;

  @override
  Future<void> close() async => _close();
}

/// Session-scoped references to adapter metadata, never a URL-taking endpoint.
/// Only authenticated gateway requests may call [handle].
class ResourceService {
  ResourceService({
    required this.policy,
    this.localPolicy = const LocalMediaAccessPolicy(allowedRoots: []),
    this.metadataImagePolicy,
    this.manifestLimit = 2 * 1024 * 1024,
    this.subtitleLimit = 2 * 1024 * 1024,
    this.assSubtitleLimit,
    this.idleTimeout = const Duration(hours: 12),
    this.maxGroups = 4096,
    this.maxGroupResources = 8192,
    Duration Function()? monotonicNow,
  }) : _monotonicNow = monotonicNow,
       assert(manifestLimit > 0),
       assert(subtitleLimit > 0),
       assert(assSubtitleLimit == null || assSubtitleLimit > 0),
       assert(maxGroups > 0),
       assert(maxGroupResources > 0);

  final OutboundPolicy policy;
  final LocalMediaAccessPolicy localPolicy;
  final OutboundPolicy? Function(Uri target)? metadataImagePolicy;
  final int manifestLimit;
  final int subtitleLimit;
  final int? assSubtitleLimit;
  int get effectiveAssSubtitleLimit =>
      assSubtitleLimit ??
      (subtitleLimit < 2 * 1024 * 1024 ? subtitleLimit : 16 * 1024 * 1024);
  final Duration idleTimeout;
  final int maxGroups;
  final int maxGroupResources;
  final Duration Function()? _monotonicNow;
  final _stopwatch = Stopwatch()..start();
  final _lastWarning =
      <(_ResourceKind, _MediaPhase, _MediaOutcome), Duration>{};
  final _random = Random.secure();
  final _groups = <String, _ResourceGroup>{};
  final _resources = <String, _Resource>{};
  final _images = <(String, String, Uri), _ResourceGroup>{};
  bool _closed = false;

  String? registerExternalImage({
    required String owner,
    required String url,
    String scopeId = 'metadata',
  }) {
    try {
      final target = Uri.parse(url);
      final metaPolicy = metadataImagePolicy?.call(target);
      if (metaPolicy == null) return null;
      final origin = Uri(
        scheme: target.scheme,
        host: target.host,
        port: target.port,
      );
      final validated = metaPolicy.requireAllowed(target, origin: origin);
      final key = (owner, 'meta:$scopeId', validated);
      final existing = _images[key];
      if (existing != null && _usable(existing)) {
        return _touch(existing).root.url;
      }
      final group = _registerExternal(
        owner,
        scopeId,
        origin,
        validated,
        metaPolicy,
        imageKey: key,
      );
      return group.root.url;
    } catch (_) {
      return null;
    }
  }

  String? registerImage({
    required String owner,
    required ServerProfile profile,
    required MediaImageResource image,
    int width = 600,
  }) {
    if (image.cacheKey.startsWith('meta:')) {
      return registerExternalImage(
        owner: owner,
        url: image.url(width: width.clamp(1, 2048)),
        scopeId: profile.id,
      );
    }
    if (profile.type == MediaServerType.local) {
      try {
        final rawUrl = image.url(width: width.clamp(1, 2048));
        final target = Uri.parse(rawUrl);
        if (target.scheme != 'file') return null;
        final canonicalRoot = localPolicy.resolveMountRoot(profile.baseUrl);
        final file = File.fromUri(target);
        if (!file.existsSync()) return null;
        final canonicalFile = file.resolveSymbolicLinksSync();
        if (!LocalMediaAccessPolicy.isPathWithin(canonicalFile, canonicalRoot)) {
          return null;
        }
        final canonicalUri = Uri.file(canonicalFile);
        final key = (owner, profile.id, canonicalUri);
        final existing = _images[key];
        if (existing != null && _usable(existing)) {
          return _touch(existing).root.url;
        }
        final group = _registerLocal(
          owner,
          profile,
          canonicalRoot,
          canonicalUri,
          _ResourceKind.image,
          imageKey: key,
        );
        return group.root.url;
      } catch (_) {
        return null;
      }
    }
    try {
      final origin = _origin(profile);
      var target = _target(origin, image.url(width: width.clamp(1, 2048)));
      if (profile.type == MediaServerType.ugreen &&
          !target.queryParameters.keys.any(
            (key) => key.toLowerCase() == 'api_key',
          ) &&
          profile.accessToken.isNotEmpty) {
        // The artwork mapper stores the token as local routing metadata, not a
        // wire header. Preserve the original query encoding and duplicates.
        target = target.replace(
          query: [
            if (target.query.isNotEmpty) target.query,
            'api_key=${Uri.encodeQueryComponent(profile.accessToken)}',
          ].join('&'),
        );
      }
      final key = (owner, profile.id, target);
      final existing = _images[key];
      if (existing != null && _usable(existing))
        return _touch(existing).root.url;
      final group = _register(
        owner,
        profile,
        origin,
        target,
        _ResourceKind.image,
        headers: _headers(image.headers),
        imageKey: key,
      );
      return group.root.url;
    } catch (_) {
      // An invalid or third-party artwork reference is simply unavailable.
      return null;
    }
  }

  RegisteredPlayback registerPlayback({
    required String owner,
    required ServerProfile profile,
    required PlaybackSource source,
  }) {
    _ResourceGroup? created;
    try {
      final existing = _resources[source.url];
      if (existing != null &&
          identical(existing, existing.group.root) &&
          existing.group.isLocalFile) {
        final group = existing.group;
        if (!_usable(group) ||
            group.owner != owner ||
            group.profileId != profile.id ||
            existing.kind != _ResourceKind.file) {
          throw const FormatException('Invalid local playback reference');
        }
        final subtitles = <SubtitleSource>[];
        for (final track in source.subtitles.take(128)) {
          final existingSub = _resources[track.url];
          if (existingSub != null && identical(existingSub.group, group)) {
            subtitles.add(track);
          }
        }
        return RegisteredPlayback._(
          group.root.url,
          'file',
          List.unmodifiable(subtitles),
          () => _remove(group),
        );
      }
      final origin = _origin(profile);
      final _ResourceGroup group;
      if (existing != null && identical(existing, existing.group.root)) {
        group = existing.group;
        if (!_usable(group) ||
            group.owner != owner ||
            group.profileId != profile.id ||
            group.origin != origin ||
            existing.kind != _ResourceKind.file) {
          throw const FormatException('Invalid playback reference');
        }
      } else {
        final target = _target(origin, source.url);
        final kind = _manifestPath(target)
            ? _ResourceKind.manifest
            : _ResourceKind.file;
        if (source.playMethod == PlayMethod.transcode &&
            kind != _ResourceKind.manifest) {
          throw const FormatException('Unsupported transcoding representation');
        }
        group = created = _register(
          owner,
          profile,
          origin,
          target,
          kind,
          headers: _headers(source.headers),
        );
      }
      final subtitles = <SubtitleSource>[];
      for (final track in source.subtitles.take(128)) {
        final existingSub = _resources[track.url];
        if (existingSub != null && identical(existingSub.group, group)) {
          subtitles.add(track);
          continue;
        }
        try {
          final target = _target(origin, track.url);
          if (_unsupportedSubtitlePath(target)) continue;
          final codec = _normalizedSubtitleCodec(track.codec, target);
          final kind = _isAssCodec(codec)
              ? _ResourceKind.assSubtitle
              : _ResourceKind.subtitle;
          final resource = _child(group, target, kind);
          subtitles.add(
            SubtitleSource(
              url: resource.url,
              title: track.title,
              language: track.language,
              index: track.index,
              embedded: track.embedded,
              codec: codec,
            ),
          );
        } on FormatException {
          // Optional upstream subtitle metadata can be unsupported.
        } on SecurityException {
          // A subtitle may not follow a third-party reference.
        }
      }
      return RegisteredPlayback._(
        group.root.url,
        group.root.kind == _ResourceKind.manifest ? 'hls' : 'file',
        List.unmodifiable(subtitles),
        () => _remove(group),
      );
    } catch (_) {
      if (created != null) _remove(created);
      throw const AppException(
        FailureKind.invalidData,
        'Unsupported playback resource',
      );
    }
  }

  FnMoviePlaybackStarter fnMovieStarter({
    required String owner,
    required ServerProfile profile,
  }) => ({required base, required upstream, fallback, required token}) async {
    try {
      final origin = _origin(profile);
      policy.requireAllowed(base, origin: origin);
      final alternate = fallback == null
          ? null
          : policy.requireAllowed(fallback, origin: origin);
      Uri selected;
      try {
        selected = policy.requireAllowed(upstream, origin: origin);
      } on SecurityException {
        if (alternate == null) rethrow;
        selected = alternate;
      }
      final group = _register(
        owner,
        profile,
        origin,
        selected,
        _ResourceKind.file,
        fnToken: token,
        fallback: selected == alternate ? null : alternate,
      );
      return RegisteredPlayback._(
        group.root.url,
        'file',
        const [],
        () => _remove(group),
      );
    } catch (_) {
      throw const AppException(
        FailureKind.invalidData,
        'Unsupported playback resource',
      );
    }
  };

  UgreenPlaybackStarter ugreenStarter({
    required String owner,
    required ServerProfile profile,
  }) => ({required baseUrl, required fingerprint, required upstream}) async {
    try {
      final origin = _origin(profile);
      policy.requireAllowed(
        Uri.parse(normalizeUgreenBaseUrl(baseUrl)),
        origin: origin,
      );
      if (normalizeUgreenFingerprint(fingerprint) !=
          normalizeUgreenFingerprint(profile.certificateFingerprint)) {
        throw const FormatException('Playback pin does not match profile');
      }
      final group = _register(
        owner,
        profile,
        origin,
        policy.requireAllowed(upstream, origin: origin),
        _ResourceKind.file,
      );
      return RegisteredPlayback._(
        group.root.url,
        'file',
        const [],
        () => _remove(group),
      );
    } catch (_) {
      throw const AppException(
        FailureKind.invalidData,
        'Unsupported playback resource',
      );
    }
  };

  WebDavPlaybackStarter webDavStarter({
    required String owner,
    required ServerProfile profile,
  }) => ({
    required base,
    required upstream,
    required fileExtension,
    required subtitles,
    required username,
    required password,
  }) async {
    try {
      final origin = _origin(profile);
      policy.requireAllowed(base, origin: origin);
      final target = policy.requireAllowed(upstream, origin: origin);
      final group = _register(
        owner,
        profile,
        origin,
        target,
        _ResourceKind.file,
      );
      final registeredSubtitles = <SubtitleSource>[];
      for (var i = 0; i < subtitles.length && i < 128; i++) {
        final track = subtitles[i];
        try {
          final subTarget = policy.requireAllowed(track.uri, origin: origin);
          if (_unsupportedSubtitlePath(subTarget)) continue;
          final codec = _normalizedSubtitleCodec(track.extension, subTarget);
          final kind = _isAssCodec(codec)
              ? _ResourceKind.assSubtitle
              : _ResourceKind.subtitle;
          final resource = _child(group, subTarget, kind);
          registeredSubtitles.add(
            SubtitleSource(
              url: resource.url,
              title: track.title,
              language: track.language,
              index: i,
              embedded: false,
              codec: codec,
            ),
          );
        } on FormatException {
          // Skip unsupported subtitle entries.
        } on SecurityException {
          // Skip third-party subtitle entries.
        }
      }
      return RegisteredPlayback._(
        group.root.url,
        'file',
        List.unmodifiable(registeredSubtitles),
        () => _remove(group),
      );
    } catch (_) {
      throw const AppException(
        FailureKind.invalidData,
        'Unsupported playback resource',
      );
    }
  };

  LocalPlaybackStarter localStarter({
    required String owner,
    required ServerProfile profile,
  }) => ({
    required mediaFile,
    required fileExtension,
    required subtitles,
    required startPosition,
  }) async {
    try {
      final canonicalRoot = localPolicy.resolveMountRoot(profile.baseUrl);
      if (!await mediaFile.exists()) {
        throw const FormatException('Local media file not found');
      }
      final canonicalMedia = await mediaFile.resolveSymbolicLinks();
      if (!LocalMediaAccessPolicy.isPathWithin(canonicalMedia, canonicalRoot)) {
        throw const FormatException('Local media escapes root');
      }
      final group = _registerLocal(
        owner,
        profile,
        canonicalRoot,
        Uri.file(canonicalMedia),
        _ResourceKind.file,
      );
      final registeredSubtitles = <SubtitleSource>[];
      for (var i = 0; i < subtitles.length && i < 128; i++) {
        final track = subtitles[i];
        try {
          if (!await track.file.exists()) continue;
          final canonicalSub = await track.file.resolveSymbolicLinks();
          if (!LocalMediaAccessPolicy.isPathWithin(
            canonicalSub,
            canonicalRoot,
          )) {
            continue;
          }
          final subUri = Uri.file(canonicalSub);
          if (_unsupportedSubtitlePath(subUri)) continue;
          final codec = _normalizedSubtitleCodec(track.extension, subUri);
          final kind = _isAssCodec(codec)
              ? _ResourceKind.assSubtitle
              : _ResourceKind.subtitle;
          final resource = _childLocal(group, subUri, kind);
          registeredSubtitles.add(
            SubtitleSource(
              url: resource.url,
              title: track.title,
              language: track.language,
              index: i,
              embedded: false,
              codec: codec,
            ),
          );
        } catch (_) {}
      }
      final reg = RegisteredPlayback._(
        group.root.url,
        'file',
        List.unmodifiable(registeredSubtitles),
        () => _remove(group),
      );
      return PlaybackSource(
        url: reg.url,
        headers: const {},
        session: _GatewayLocalPlaybackSession(reg),
        startPosition: startPosition,
        subtitles: reg.subtitles,
        playMethod: PlayMethod.directPlay,
      );
    } catch (_) {
      throw const AppException(
        FailureKind.invalidData,
        'Unsupported local playback resource',
      );
    }
  };

  OpenListPlaybackStarter openListStarter({
    required String owner,
    required ServerProfile profile,
  }) => ({
    required base,
    required upstream,
    required upstreamHeaders,
    fallbackUpstream,
    required fileExtension,
    required subtitles,
    required token,
  }) async {
    try {
      final origin = _origin(profile);
      policy.requireAllowed(base, origin: origin);
      final alternate = fallbackUpstream == null
          ? null
          : policy.requireAllowed(fallbackUpstream, origin: origin);
      Uri selected;
      try {
        selected = policy.requireAllowed(upstream, origin: origin);
      } on SecurityException {
        if (alternate == null) rethrow;
        selected = alternate;
      }
      final group = _register(
        owner,
        profile,
        origin,
        selected,
        _ResourceKind.file,
        fallback: selected == alternate ? null : alternate,
      );
      final registeredSubtitles = <SubtitleSource>[];
      for (var i = 0; i < subtitles.length && i < 128; i++) {
        final track = subtitles[i];
        try {
          Uri? subTarget;
          try {
            subTarget = policy.requireAllowed(track.uri, origin: origin);
          } on SecurityException {
            if (track.fallbackUri != null) {
              subTarget = policy.requireAllowed(
                track.fallbackUri!,
                origin: origin,
              );
            }
          }
          if (subTarget == null || _unsupportedSubtitlePath(subTarget)) {
            continue;
          }
          final codec = _normalizedSubtitleCodec(track.extension, subTarget);
          final kind = _isAssCodec(codec)
              ? _ResourceKind.assSubtitle
              : _ResourceKind.subtitle;
          final resource = _child(group, subTarget, kind);
          registeredSubtitles.add(
            SubtitleSource(
              url: resource.url,
              title: track.title,
              language: track.language,
              index: i,
              embedded: false,
              codec: codec,
            ),
          );
        } on FormatException {
          // Skip unsupported subtitle entries.
        } on SecurityException {
          // Skip third-party subtitle entries.
        }
      }
      return RegisteredPlayback._(
        group.root.url,
        'file',
        List.unmodifiable(registeredSubtitles),
        () => _remove(group),
      );
    } catch (_) {
      throw const AppException(
        FailureKind.invalidData,
        'Unsupported playback resource',
      );
    }
  };

  Future<bool> handle(HttpRequest request, {required String owner}) async {
    final path = request.uri.path;
    if (!path.startsWith('/media/')) return false;
    final target = _resources[path];
    final response = request.response;
    _protect(response);
    if (target == null ||
        target.group.owner != owner ||
        request.uri.hasQuery ||
        !_usable(target.group)) {
      response.statusCode = HttpStatus.notFound;
      await response.close();
      return true;
    }
    if (request.method != 'GET' && request.method != 'HEAD') {
      response.statusCode = HttpStatus.methodNotAllowed;
      response.headers.set(HttpHeaders.allowHeader, 'GET, HEAD');
      await response.close();
      return true;
    }
    _touch(target.group);
    final transfer = _Transfer(_now());
    target.group.transfers.add(transfer);
    unawaited(
      response.done.then<void>(
        (_) {},
        onError: (Object _, StackTrace _) => transfer.abort(
          _MediaOutcome.browser_disconnect,
          phase: _MediaPhase.write,
        ),
      ),
    );
    try {
      await _serveResource(this, request, target, transfer);
    } catch (_) {
      transfer.recordFailure();
      // Never mirror upstream error pages, redirect locations, credentials or
      // exceptions. A transfer that has already begun cannot change status.
      if (!transfer.started) {
        response.headers.clear();
        _protect(response);
        response.statusCode = HttpStatus.badGateway;
      }
    } finally {
      transfer.cancel();
      target.group.transfers.remove(transfer);
      try {
        await response.close();
      } catch (_) {
        // The downstream player can abandon a seek or close the page.
        if (!transfer.started) {
          transfer.record(
            _MediaOutcome.browser_disconnect,
            phase: _MediaPhase.write,
          );
        }
      }
      _logTransfer(target.kind, transfer);
    }
    return true;
  }

  Duration _now() => _monotonicNow?.call() ?? _stopwatch.elapsed;

  void _logTransfer(_ResourceKind kind, _Transfer transfer) {
    final event = transfer.event;
    if (event == null) return;
    final (phase, outcome) = event;
    final level = switch (outcome) {
      _MediaOutcome.upstream_failure ||
      _MediaOutcome.invalid_content => Level.WARNING,
      _MediaOutcome.browser_disconnect || _MediaOutcome.revoked => Level.FINE,
    };
    if (!_mediaLog.isLoggable(level)) return;
    final now = _now();
    if (level == Level.WARNING) {
      // All three dimensions are fixed enums, so the map cannot grow with
      // origins, users, resource IDs, or repeated requests.
      final key = (kind, phase, outcome);
      final last = _lastWarning[key];
      if (last != null && now - last < _warningWindow) return;
      _lastWarning[key] = now;
    }
    _mediaLog.log(
      level,
      'kind=${kind.name} phase=${phase.name} '
      'elapsed_ms=${(now - transfer.startedAt).inMilliseconds} '
      'outcome=${outcome.name}',
    );
  }

  void revokeOwner(String owner) {
    for (final group
        in _groups.values.where((g) => g.owner == owner).toList()) {
      _remove(group);
    }
  }

  void revokeProfile(String profileId) {
    for (final group
        in _groups.values.where((g) => g.profileId == profileId).toList()) {
      _remove(group);
    }
  }

  void close() {
    _closed = true;
    for (final group in _groups.values.toList()) {
      _remove(group);
    }
  }

  Uri _origin(ServerProfile profile) {
    final value = profile.type == MediaServerType.ugreen
        ? normalizeUgreenBaseUrl(profile.baseUrl)
        : profile.baseUrl;
    final target = policy.requireAllowed(Uri.parse(value));
    return Uri.parse(target.origin);
  }

  Uri _target(Uri origin, String value) =>
      policy.requireAllowed(Uri.parse(value), origin: origin);

  _ResourceGroup _register(
    String owner,
    ServerProfile profile,
    Uri origin,
    Uri target,
    _ResourceKind kind, {
    Map<String, String> headers = const {},
    String? fnToken,
    Uri? fallback,
    (String, String, Uri)? imageKey,
  }) {
    if (_closed || owner.isEmpty)
      throw const FormatException('Resource service unavailable');
    final now = DateTime.now();
    while (_groups.isNotEmpty &&
        (_groups.length >= maxGroups ||
            now.difference(_groups.values.first.touched) > idleTimeout)) {
      _remove(_groups.values.first);
    }
    final id = _token();
    final group = _ResourceGroup(
      id,
      owner,
      profile.id,
      origin,
      now,
      headers: _profileHeaders(profile, headers),
      fnToken: fnToken,
      fallback: fallback,
      imageKey: imageKey,
      pin: profile.type == MediaServerType.ugreen
          ? profile.certificateFingerprint
          : null,
      webDavAuth: profile.type == MediaServerType.webdav
          ? WebDavAuthManager(
              username: profile.username,
              password: profile.accessToken,
            )
          : null,
    );
    group.root = _child(group, target, kind);
    _groups[id] = group;
    if (imageKey != null) _images[imageKey] = group;
    return group;
  }

  _ResourceGroup _registerExternal(
    String owner,
    String scopeId,
    Uri origin,
    Uri target,
    OutboundPolicy externalPolicy, {
    (String, String, Uri)? imageKey,
  }) {
    if (_closed || owner.isEmpty) {
      throw const FormatException('Resource service unavailable');
    }
    final now = DateTime.now();
    while (_groups.isNotEmpty &&
        (_groups.length >= maxGroups ||
            now.difference(_groups.values.first.touched) > idleTimeout)) {
      _remove(_groups.values.first);
    }
    final id = _token();
    final group = _ResourceGroup(
      id,
      owner,
      'meta:$scopeId',
      origin,
      now,
      headers: const {},
      imageKey: imageKey,
      policyOverride: externalPolicy,
    );
    group.root = _child(group, target, _ResourceKind.image);
    _groups[id] = group;
    if (imageKey != null) _images[imageKey] = group;
    return group;
  }

  _ResourceGroup _registerLocal(
    String owner,
    ServerProfile profile,
    String canonicalRoot,
    Uri target,
    _ResourceKind kind, {
    (String, String, Uri)? imageKey,
  }) {
    if (_closed || owner.isEmpty) {
      throw const FormatException('Resource service unavailable');
    }
    final now = DateTime.now();
    while (_groups.isNotEmpty &&
        (_groups.length >= maxGroups ||
            now.difference(_groups.values.first.touched) > idleTimeout)) {
      _remove(_groups.values.first);
    }
    final id = _token();
    final group = _ResourceGroup(
      id,
      owner,
      profile.id,
      Uri.parse('file:///'),
      now,
      headers: const {},
      imageKey: imageKey,
      localRootPath: canonicalRoot,
    );
    group.root = _childLocal(group, target, kind);
    _groups[id] = group;
    if (imageKey != null) _images[imageKey] = group;
    return group;
  }

  _Resource _childLocal(_ResourceGroup group, Uri target, _ResourceKind kind) {
    if (group.revoked || !group.isLocalFile) {
      throw const FormatException('Expired local media reference');
    }
    final previous = group.children[(target, kind)];
    if (previous != null) return previous;
    if (group.children.length >= maxGroupResources) {
      throw const FormatException('Too many media references');
    }
    final suffix = switch (kind) {
      _ResourceKind.subtitle => '.vtt',
      _ResourceKind.assSubtitle => '.ass',
      _ => '',
    };
    final url = '/media/${_token()}$suffix';
    final resource = _Resource(group, target, kind, url);
    group.children[(target, kind)] = resource;
    _resources[url] = resource;
    return resource;
  }

  _Resource _child(_ResourceGroup group, Uri target, _ResourceKind kind) {
    (group.policyOverride ?? policy).requireAllowed(
      target,
      origin: group.origin,
    );
    if (group.revoked) throw const FormatException('Expired media reference');
    final previous = group.children[(target, kind)];
    if (previous != null) return previous;
    if (group.children.length >= maxGroupResources)
      throw const FormatException('Too many media references');
    final suffix = switch (kind) {
      _ResourceKind.manifest => '.m3u8',
      _ResourceKind.subtitle => '.vtt',
      _ResourceKind.assSubtitle => '.ass',
      _ => '',
    };
    final url = '/media/${_token()}$suffix';
    final resource = _Resource(group, target, kind, url);
    group.children[(target, kind)] = resource;
    _resources[url] = resource;
    return resource;
  }

  String _token() =>
      base64Url.encode(List.generate(24, (_) => _random.nextInt(256)));

  bool _usable(_ResourceGroup group) {
    if (group.revoked) return false;
    if (DateTime.now().difference(group.touched) <= idleTimeout ||
        group.transfers.isNotEmpty)
      return true;
    _remove(group);
    return false;
  }

  _ResourceGroup _touch(_ResourceGroup group) {
    group.touched = DateTime.now();
    _groups.remove(group.id);
    _groups[group.id] = group;
    return group;
  }

  void _remove(_ResourceGroup group) {
    if (group.revoked) return;
    group.revoked = true;
    _groups.remove(group.id);
    _images.remove(group.imageKey);
    for (final child in group.children.values) {
      _resources.remove(child.url);
    }
    for (final transfer in group.transfers) {
      transfer.abort(_MediaOutcome.revoked);
    }
  }
}

enum _ResourceKind { image, file, manifest, segment, key, subtitle, assSubtitle }

class _ResourceGroup {
  _ResourceGroup(
    this.id,
    this.owner,
    this.profileId,
    this.origin,
    this.touched, {
    required this.headers,
    this.imageKey,
    this.fnToken,
    this.fallback,
    this.pin,
    this.webDavAuth,
    this.policyOverride,
    this.localRootPath,
  });
  final String id, owner, profileId;
  final Uri origin;
  final Map<String, String> headers;
  final String? fnToken, pin;
  final WebDavAuthManager? webDavAuth;
  final OutboundPolicy? policyOverride;
  final String? localRootPath;
  bool get isLocalFile => localRootPath != null;
  final Uri? fallback;
  final (String, String, Uri)? imageKey;
  final children = <(Uri, _ResourceKind), _Resource>{};
  final transfers = <_Transfer>{};
  late final _Resource root;
  DateTime touched;
  bool revoked = false;
  Uri? committedSource;
}

class _Resource {
  const _Resource(this.group, this.target, this.kind, this.url);
  final _ResourceGroup group;
  final Uri target;
  final _ResourceKind kind;
  final String url;
}

Map<String, String> _headers(Map<String, String> headers) => {
  for (final entry in headers.entries)
    if (const {
          'authorization',
          'x-emby-authorization',
          'x-emby-token',
          'x-mediabrowser-token',
          'user-agent',
        }.contains(entry.key.toLowerCase()) &&
        !RegExp(r'[\x00-\x1f\x7f]').hasMatch(entry.value))
      entry.key.toLowerCase(): entry.value,
};

Map<String, String> _profileHeaders(
  ServerProfile profile,
  Map<String, String> metadata,
) {
  final generated = switch (profile.type) {
    MediaServerType.emby => embyAuthHeaders(
      accessToken: profile.accessToken,
      deviceId: profile.deviceId,
    ),
    MediaServerType.jellyfin => jellyfinAuthHeaders(
      token: profile.usesAccount ? profile.accessToken : profile.apiKey,
      deviceId: profile.deviceId,
      username: profile.usesAccount ? profile.username : '',
    ),
    MediaServerType.openlist => {
      if ((profile.usesAccount ? profile.accessToken : profile.apiKey)
          .isNotEmpty)
        'authorization': profile.usesAccount
            ? profile.accessToken
            : profile.apiKey,
    },
    _ => const <String, String>{},
  };
  return {..._headers(generated), ...metadata};
}

bool _manifestPath(Uri target) => target.path.toLowerCase().endsWith('.m3u8');
bool _unsupportedSubtitlePath(Uri target) => const [
  '.sub',
  '.sup',
  '.idx',
  '.ttml',
].any(target.path.toLowerCase().endsWith);

String? _normalizedSubtitleCodec(String? codec, Uri target) {
  final normalized = codec?.trim().toLowerCase();
  if (normalized != null && normalized.isNotEmpty) {
    return switch (normalized) {
      'ass' => 'ass',
      'ssa' => 'ssa',
      'vtt' || 'webvtt' => 'vtt',
      'srt' || 'subrip' => 'srt',
      _ => null,
    };
  }
  final path = target.path.toLowerCase();
  if (path.endsWith('.ass')) return 'ass';
  if (path.endsWith('.ssa')) return 'ssa';
  if (path.endsWith('.vtt')) return 'vtt';
  if (path.endsWith('.srt')) return 'srt';
  return null;
}

bool _isAssCodec(String? codec) => codec == 'ass' || codec == 'ssa';

class _GatewayLocalPlaybackSession implements PlaybackSession {
  const _GatewayLocalPlaybackSession(this.resource);
  final RegisteredPlayback resource;
}
