import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:shelf_web_socket/shelf_web_socket.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../audio/dual_deck_orchestrator.dart';
import '../core/models/party_curation.dart';
import '../core/models/playback_state.dart';
import '../core/models/track.dart';
import '../core/qr_svg_builder.dart';
import '../data/audio_file_validator.dart';
import '../data/jukebox_database.dart';
import '../data/library_scanner.dart';
import 'embedded_web_pages.dart';

/// Embedded LAN HTTP + WebSocket server serving Guest QR UI (`/`), `/stage`, REST API, and uploads.
class LanServer {
  LanServer({
    required this.database,
    required this.scanner,
    required this.orchestrator,
    required this.uploadsDirectory,
    Directory? photosDirectory,
  }) : photosDirectory = photosDirectory ??
            Directory(p.join(uploadsDirectory.parent.path, 'party_photos'));

  final JukeboxDatabase database;
  final LibraryScanner scanner;
  final DualDeckOrchestrator orchestrator;
  final Directory uploadsDirectory;
  final Directory photosDirectory;

  static const int maxUploadBytes = 50 * 1024 * 1024; // 50 MB
  static const int maxPhotoBytes = 10 * 1024 * 1024; // 10 MB
  static const int maxJsonBodyBytes = 64 * 1024; // 64 KB
  static const int maxUploadsTotalBytes = 1024 * 1024 * 1024; // 1 GB
  static const int maxPhotosTotalBytes = 250 * 1024 * 1024; // 250 MB
  static const int maxConcurrentUploads = 3;
  static const int maxUploadsPerMinutePerIp = 5;
  static const int maxGuestSockets = 150;
  static const int maxStageSockets = 20;
  static const int maxHostTokens = 64;
  static const int hostTokenTtlMs = 12 * 60 * 60 * 1000; // 12 hours
  static const int maxAuthFailuresPerMinute = 5;
  static const int authLockoutMs = 60 * 1000; // 60 seconds

  final Map<String, int> _lastReactionByGuestMs = {};
  final Map<String, int> _lastReactionByIpMs = {};
  final Map<String, ({int count, int windowStartMs, int lockedUntilMs})>
      _authFailuresByIp = {};
  final Map<String, List<int>> _uploadsByIp = {};
  final Map<String, String> _folderTokenToPath = {};
  int _activeUploads = 0;

  HttpServer? _server;
  String _lanIp = '127.0.0.1';
  int _port = 8765;

  final Set<WebSocketChannel> _guestSockets = {};
  final Set<WebSocketChannel> _stageSockets = {};
  final Map<String, ({int pinVersion, int expiresAtMs})> _hostTokens = {};
  final Random _secureRandom = Random.secure();
  StreamSubscription<String>? _eventSub;
  Timer? _fftTimer;

  String get lanUrl => 'http://$_lanIp:$_port/';
  String get stageUrl => 'http://$_lanIp:$_port/stage';
  String get hostUrl => 'http://$_lanIp:$_port/host';
  int get connectedGuestCount => _guestSockets.length;

  static String _remoteIp(Request req) {
    final info = req.context['shelf.io.connection_info'];
    if (info is HttpConnectionInfo) {
      return info.remoteAddress.address;
    }
    return 'unknown';
  }

  String _folderTokenForPath(String realPath) {
    final digest = sha256.convert(utf8.encode(realPath)).toString();
    final token = 'f_${digest.substring(0, 12)}';
    _folderTokenToPath[token] = realPath;
    return token;
  }

  String _issueHostToken() {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    _hostTokens.removeWhere((_, v) => v.expiresAtMs <= nowMs);
    while (_hostTokens.length >= maxHostTokens) {
      _hostTokens.remove(_hostTokens.keys.first);
    }
    final bytes = List<int>.generate(32, (_) => _secureRandom.nextInt(256));
    final token =
        bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    _hostTokens[token] = (
      pinVersion: orchestrator.hostPinVersion,
      expiresAtMs: nowMs + hostTokenTtlMs,
    );
    return token;
  }

  String? _extractBearerToken(Request req) {
    final auth = req.headers['authorization'] ?? '';
    if (!auth.startsWith('Bearer ')) return null;
    final token = auth.substring('Bearer '.length).trim();
    return token.isEmpty ? null : token;
  }

  bool _isValidHostRequest(Request req) {
    if (!orchestrator.snapshot.hostPinEnabled) return false;
    final token = _extractBearerToken(req);
    if (token == null) return false;
    final entry = _hostTokens[token];
    if (entry == null) return false;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (entry.pinVersion != orchestrator.hostPinVersion ||
        entry.expiresAtMs <= nowMs) {
      _hostTokens.remove(token);
      return false;
    }
    return true;
  }

  Future<Map<String, dynamic>> _readJsonObject(
    Request req, {
    int maxBytes = maxJsonBodyBytes,
    bool allowEmpty = false,
  }) async {
    final cl = req.contentLength;
    if (cl != null && cl > maxBytes) {
      throw const _HttpError(413, 'Request body too large.');
    }
    final builder = BytesBuilder(copy: false);
    await for (final chunk in req.read()) {
      builder.add(chunk);
      if (builder.length > maxBytes) {
        throw const _HttpError(413, 'Request body too large.');
      }
    }
    final bytes = builder.takeBytes();
    if (bytes.isEmpty) {
      if (allowEmpty) return <String, dynamic>{};
      throw const _HttpError(400, 'Empty JSON request body.');
    }
    final String raw;
    try {
      raw = utf8.decode(bytes);
    } catch (_) {
      throw const _HttpError(400, 'Invalid UTF-8 request body.');
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      throw const _HttpError(400, 'Invalid JSON request body.');
    }
    if (decoded is! Map<String, dynamic>) {
      throw const _HttpError(400, 'Expected a JSON object.');
    }
    return decoded;
  }

  static void _pruneOldTimestamps(Map<String, int> map, int nowMs) {
    if (map.length > 256) {
      map.removeWhere((_, ts) => nowMs - ts > 60000);
    }
  }

  static int _directorySizeBytes(Directory dir) {
    if (!dir.existsSync()) return 0;
    var total = 0;
    try {
      for (final entity in dir.listSync(followLinks: false)) {
        if (entity is File) {
          total += entity.lengthSync();
        }
      }
    } catch (_) {}
    return total;
  }

  bool _checkAndRecordUploadRate(String ip, int nowMs) {
    if (_uploadsByIp.length > 256) {
      _uploadsByIp.removeWhere(
        (_, list) => list.isEmpty || nowMs - list.last > 60000,
      );
    }
    final history = (_uploadsByIp[ip] ?? <int>[])
        .where((ts) => nowMs - ts < 60000)
        .toList();
    if (history.length >= maxUploadsPerMinutePerIp) {
      _uploadsByIp[ip] = history;
      return false;
    }
    history.add(nowMs);
    _uploadsByIp[ip] = history;
    return true;
  }

  Future<void> start({int preferredPort = 8765}) async {
    if (_server != null) return;
    if (!uploadsDirectory.existsSync()) {
      uploadsDirectory.createSync(recursive: true);
    }

    _lanIp = await _detectBestLanIp();

    final handler = const Pipeline()
        .addMiddleware(_securityHeadersMiddleware())
        .addHandler(_routeRequest);

    try {
      _server = await shelf_io.serve(
        handler,
        InternetAddress.anyIPv4,
        preferredPort,
      );
    } catch (_) {
      _server = await shelf_io.serve(handler, InternetAddress.anyIPv4, 0);
    }
    _port = _server!.port;

    _eventSub = orchestrator.serverEvents.listen((_) {
      _broadcastGuestUpdate();
      _broadcastStageState();
    });

    _fftTimer = Timer.periodic(const Duration(milliseconds: 40), (_) {
      if (_stageSockets.isEmpty) return;
      final snap = orchestrator.snapshot;
      final frame = orchestrator.audioEngine.frameNotifier.value;
      final payload = jsonEncode({
        'type': 'fft',
        'bands': frame.bands24,
        'beat': frame.beatPulse,
        'positionMs': orchestrator.positionNotifier.value,
        'lyricsOffsetMs': orchestrator.lyricsOffsetNotifier.value,
        'durationMs': snap.durationMs,
        'isPlaying': snap.isPlaying,
        'isBlending': snap.isBlending,
        'blendProgress': orchestrator.blendProgressNotifier.value,
        'currentTrackId': snap.currentTrack?.id,
        'currentHasArtwork': snap.currentTrack?.artworkPath != null &&
            snap.currentTrack!.artworkPath!.isNotEmpty &&
            File(snap.currentTrack!.artworkPath!).existsSync(),
        'currentArtworkKey':
            _artworkVersionForPath(snap.currentTrack?.artworkPath),
      });
      _sendToSockets(_stageSockets, payload);
    });
  }

  Future<Response> _routeRequest(Request req) async {
    try {
      return await _routeRequestInner(req);
    } on _HttpError catch (e) {
      return _jsonError(e.status, e.message);
    }
  }

  Future<Response> _routeRequestInner(Request req) async {
    final path = req.url.path;

    if (path == 'ws/guest') {
      if (_guestSockets.length >= maxGuestSockets) {
        return _jsonError(503, 'Too many guest connections.');
      }
      return webSocketHandler((WebSocketChannel socket, String? _) {
        _guestSockets.add(socket);
        socket.stream.listen(
          (_) {},
          onDone: () => _guestSockets.remove(socket),
          onError: (_) => _guestSockets.remove(socket),
        );
      })(req);
    }

    if (path == 'ws/stage') {
      if (_stageSockets.length >= maxStageSockets) {
        return _jsonError(503, 'Too many stage display connections.');
      }
      return webSocketHandler((WebSocketChannel socket, String? _) {
        _stageSockets.add(socket);
        socket.sink.add(_buildStageStateJson());
        socket.stream.listen(
          (_) {},
          onDone: () => _stageSockets.remove(socket),
          onError: (_) => _stageSockets.remove(socket),
        );
      })(req);
    }

    if (req.method == 'GET' && path.isEmpty) {
      return Response.ok(
        EmbeddedWebPages.guestHtml,
        headers: {'Content-Type': 'text/html; charset=utf-8'},
      );
    }

    if (req.method == 'GET' && path == 'stage') {
      return Response.ok(
        EmbeddedWebPages.stageHtml,
        headers: {'Content-Type': 'text/html; charset=utf-8'},
      );
    }

    if (req.method == 'GET' && path == 'host') {
      return Response.ok(
        EmbeddedWebPages.hostHtml,
        headers: {'Content-Type': 'text/html; charset=utf-8'},
      );
    }

    if (req.method == 'GET' && path == 'api/qr.svg') {
      return Response.ok(
        buildQrSvg(lanUrl),
        headers: {
          'Content-Type': 'image/svg+xml; charset=utf-8',
          'Cache-Control': 'no-cache',
        },
      );
    }

    if (req.method == 'GET' && path == 'api/host-qr.svg') {
      return Response.ok(
        buildQrSvg(hostUrl),
        headers: {
          'Content-Type': 'image/svg+xml; charset=utf-8',
          'Cache-Control': 'no-cache',
        },
      );
    }

    if (req.method == 'GET' && path == 'api/wifi-qr.svg') {
      final snap = orchestrator.snapshot;
      if (snap.wifiSsid.trim().isEmpty) {
        return Response.notFound('Wi-Fi QR not configured');
      }
      final payload = buildWifiQrPayload(
        ssid: snap.wifiSsid,
        password: snap.wifiPassword,
        security: snap.wifiSecurity,
      );
      return Response.ok(
        buildQrSvg(payload),
        headers: {
          'Content-Type': 'image/svg+xml; charset=utf-8',
          'Cache-Control': 'no-cache',
        },
      );
    }

    if (req.method == 'GET' && path == 'print-qr') {
      final snap = orchestrator.snapshot;
      return Response.ok(
        buildPrintableQrHtml(
          lanUrl: lanUrl,
          stageUrl: stageUrl,
          uploadsEnabled: snap.guestUploadsEnabled,
          wifiSsid: snap.wifiSsid,
          wifiPassword: snap.wifiPassword,
          wifiSecurity: snap.wifiSecurity,
        ),
        headers: {'Content-Type': 'text/html; charset=utf-8'},
      );
    }

    if (req.method == 'GET' && path == 'api/info') {
      return _jsonOk({
        'name': "Guido's Jukebox",
        'uploadsEnabled': orchestrator.snapshot.guestUploadsEnabled,
        'trackCount': database.countTracks(),
      });
    }

    if (req.method == 'GET' && path == 'api/library/genres') {
      final genres = database.getGenreCounts(
        excludeHiddenDuplicates: orchestrator.snapshot.autoFilterDuplicates,
        exclusions: orchestrator.guestExclusions,
      );
      return _jsonOk({
        'genres': genres
            .map((g) => {'genre': g.genre, 'count': g.count})
            .toList(),
      });
    }

    if (req.method == 'GET' && path == 'api/library/browse') {
      final rawBy = (req.url.queryParameters['by'] ?? 'artist').trim().toLowerCase();
      final by = (rawBy == 'album' || rawBy == 'folder') ? rawBy : 'artist';
      final q = req.url.queryParameters['q'] ?? '';
      final parsedLimit = int.tryParse(req.url.queryParameters['limit'] ?? '');
      final limit = (parsedLimit ?? 80).clamp(1, 200);
      final groups = database.getBrowseGroups(
        by: by,
        query: q,
        limit: limit,
        excludeHiddenDuplicates: orchestrator.snapshot.autoFilterDuplicates,
        exclusions: orchestrator.guestExclusions,
      );
      return _jsonOk({
        'by': by,
        'groups': groups.map((g) {
          if (by == 'folder') {
            final token = _folderTokenForPath(g.name);
            final label = p.basename(g.name);
            return {
              'name': label.isEmpty ? 'Library Folder' : label,
              'id': token,
              'count': g.count,
            };
          }
          return {'name': g.name, 'count': g.count};
        }).toList(),
      });
    }

    if (req.method == 'GET' && path == 'api/library/search') {
      final mode = (req.url.queryParameters['mode'] ?? '').trim().toLowerCase();
      final q = req.url.queryParameters['q'] ?? '';
      final rawGenre = req.url.queryParameters['genre']?.trim();
      final genre = (rawGenre == null || rawGenre.isEmpty) ? null : rawGenre;
      final rawArtist = req.url.queryParameters['artist']?.trim();
      final artist = (rawArtist == null || rawArtist.isEmpty) ? null : rawArtist;
      final rawAlbum = req.url.queryParameters['album']?.trim();
      final album = (rawAlbum == null || rawAlbum.isEmpty) ? null : rawAlbum;
      final rawDir = req.url.queryParameters['directory']?.trim();
      String? directory;
      if (rawDir != null && rawDir.isNotEmpty) {
        final resolvedDir = _folderTokenToPath[rawDir];
        if (resolvedDir == null) {
          return _jsonOk({
            'tracks': const <Object>[],
            'hasMore': false,
            'total': 0,
            'offset': 0,
            'limit': 80,
          });
        }
        directory = resolvedDir;
      }
      final parsedLimit = int.tryParse(req.url.queryParameters['limit'] ?? '');
      final parsedOffset = int.tryParse(req.url.queryParameters['offset'] ?? '');
      final limit = (parsedLimit ?? 80).clamp(1, 200);
      final offset = (parsedOffset ?? 0) < 0 ? 0 : (parsedOffset ?? 0);

      if (mode == 'surprise') {
        final tracks = database.getRandomTracks(
          limit: limit.clamp(1, 40),
          excludeHiddenDuplicates: orchestrator.snapshot.autoFilterDuplicates,
          exclusions: orchestrator.guestExclusions,
        );
        return _jsonOk({
          'tracks': tracks.map((t) => t.toJson()).toList(),
          'hasMore': false,
          'total': tracks.length,
          'offset': 0,
          'limit': limit,
          'mode': 'surprise',
        });
      }

      final page = mode == 'recent'
          ? database.getRecentlyAddedTracksPage(
              limit: limit,
              offset: offset,
              excludeHiddenDuplicates: orchestrator.snapshot.autoFilterDuplicates,
              exclusions: orchestrator.guestExclusions,
            )
          : database.searchTracksPage(
              q,
              genre: genre,
              artist: artist,
              album: album,
              directory: directory,
              limit: limit,
              offset: offset,
              excludeHiddenDuplicates: orchestrator.snapshot.autoFilterDuplicates,
              exclusions: orchestrator.guestExclusions,
            );
      return _jsonOk({
        'tracks': page.tracks.map((t) => t.toJson()).toList(),
        'hasMore': page.hasMore,
        'total': page.totalCount,
        'offset': offset,
        'limit': limit,
        'genre': genre,
        'artist': artist,
        'album': album,
      });
    }

    if (req.method == 'GET' && path == 'api/history') {
      final recap = orchestrator.getPartyRecapStats();
      return _jsonOk({
        'entries': recap.entries
            .take(25)
            .map(
              (e) => {
                'id': e.id,
                'trackId': e.trackId,
                'title': e.title,
                'artist': e.artist,
                'album': e.album,
                'genre': e.genre,
                'durationMs': e.durationMs,
                'guestName': e.guestName,
                'startedAtMs': e.startedAtMs,
                'wasSkipped': e.wasSkipped,
              },
            )
            .toList(),
      });
    }

    if (req.method == 'POST' && path == 'api/reactions') {
      if (!orchestrator.snapshot.reactionsEnabled) {
        return _jsonError(403, 'Live reactions are disabled by the host.');
      }
      final body = await _readJsonObject(req);
      final emoji = (body['emoji'] as String?)?.trim() ?? '';
      final guestId = (body['guestId'] as String?)?.trim() ?? 'lan_guest';
      final guestName = (body['guestName'] as String?)?.trim() ?? 'Guest';
      if (!StageReactionEvent.allowedEmojis.contains(emoji)) {
        return _jsonError(400, 'Unsupported reaction emoji.');
      }
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final ip = _remoteIp(req);
      _pruneOldTimestamps(_lastReactionByGuestMs, nowMs);
      _pruneOldTimestamps(_lastReactionByIpMs, nowMs);
      final lastGuestMs = _lastReactionByGuestMs[guestId] ?? 0;
      final lastIpMs = _lastReactionByIpMs[ip] ?? 0;
      if (nowMs - lastGuestMs < 2000 || nowMs - lastIpMs < 1000) {
        return _jsonError(429, 'Slow down! Wait a moment before reacting again.');
      }
      _lastReactionByGuestMs[guestId] = nowMs;
      _lastReactionByIpMs[ip] = nowMs;
      orchestrator.emitStageReaction(
        StageReactionEvent(
          emoji: emoji,
          guestName: guestName.isEmpty ? 'Guest' : guestName,
          timestampMs: nowMs,
        ),
      );
      _sendToSockets(
        _stageSockets,
        jsonEncode({
          'type': 'reaction',
          'emoji': emoji,
          'guestName': guestName.isEmpty ? 'Guest' : guestName,
        }),
      );
      return _jsonOk({'ok': true, 'emoji': emoji});
    }

    if (req.method == 'GET' && path == 'api/photos') {
      final approved = orchestrator.snapshot.partyPhotos
          .where((p) => p.approved)
          .map((p) => p.toJson())
          .toList();
      return _jsonOk({'photos': approved});
    }

    if (req.method == 'POST' && path == 'api/photos') {
      return _handlePhotoUpload(req);
    }

    if (req.method == 'GET' &&
        path.startsWith('api/photos/') &&
        path.endsWith('/image')) {
      final parts = path.split('/');
      if (parts.length == 4) {
        final photoId = Uri.decodeComponent(parts[2]);
        final photo = database.getPartyPhotoById(photoId);
        if (photo == null) return Response.notFound('Photo not found');
        if (!photo.approved) {
          return _jsonError(403, 'Photo is awaiting host approval.');
        }
        final file = File(photo.filePath);
        if (!file.existsSync()) return Response.notFound('Photo missing');
        final ext = p.extension(file.path).toLowerCase();
        final contentType = ext == '.png'
            ? 'image/png'
            : (ext == '.webp' ? 'image/webp' : 'image/jpeg');
        return Response.ok(
          file.readAsBytesSync(),
          headers: {
            'Content-Type': contentType,
            'Cache-Control': 'public, max-age=3600',
          },
        );
      }
    }

    if (req.method == 'GET' && path == 'api/queue') {
      final viewerId = req.url.queryParameters['guestId'];
      final snap = orchestrator.snapshot;
      final currentJson = snap.currentTrack?.toJson();
      if (currentJson != null) {
        final artPath = snap.currentTrack?.artworkPath;
        currentJson['hasArtwork'] =
            artPath != null && artPath.isNotEmpty && File(artPath).existsSync();
        currentJson['artworkKey'] = _artworkVersionForPath(artPath);
      }
      final blendMs = (snap.blendDurationSec * 1000).round();
      var runningWaitMs = 0;
      if (snap.currentTrack != null && snap.durationMs > 0) {
        final pos = orchestrator.positionNotifier.value;
        runningWaitMs = (snap.durationMs - pos - blendMs).clamp(0, snap.durationMs);
      }
      final queueJson = <Map<String, Object?>>[];
      for (var i = 0; i < snap.queue.length; i++) {
        final entry = snap.queue[i];
        queueJson.add({
          ...entry.toJson(viewerGuestId: viewerId),
          'isLockedNext': i == 0 && !entry.isAutoDj,
          'canRemove': viewerId != null &&
              !entry.isAutoDj &&
              entry.guestId == viewerId &&
              !(i == 0 && !entry.isAutoDj),
          'estimatedWaitMs': runningWaitMs,
        });
        final dur = entry.track.durationMs > 0 ? entry.track.durationMs : 210000;
        runningWaitMs += (dur - blendMs).clamp(15000, dur);
      }
      return _jsonOk({
        'currentTrack': currentJson,
        'requestedBy': snap.currentRequestedBy,
        'currentDedication': snap.currentDedication,
        'isPlaying': snap.isPlaying,
        'voteToSkipThreshold': snap.voteToSkipThreshold,
        'skipVoteCount': snap.currentSkipVoteCount,
        'hasVotedSkip': orchestrator.hasGuestVotedSkip(viewerId),
        'maxGuestQueueSize': snap.maxGuestQueueSize,
        'maxTrackDurationMinutes': snap.maxTrackDurationMinutes,
        'requireUploadApproval': snap.requireUploadApproval,
        'wishlistEnabled': snap.wishlistEnabled,
        'karaokeEnabled': snap.karaokeEnabled,
        'reactionsEnabled': snap.reactionsEnabled,
        'photoWallEnabled': snap.photoWallEnabled,
        'queue': queueJson,
      });
    }

    if (req.method == 'POST' && path == 'api/playback/vote-skip') {
      final body = await _readJsonObject(req);
      final guestId = (body['guestId'] as String?)?.trim() ?? '';
      if (guestId.isEmpty) {
        return _jsonError(400, 'Missing guestId');
      }
      final res = await orchestrator.toggleSkipVote(guestId);
      return _jsonOk({
        'ok': res.ok,
        'votes': res.votes,
        'threshold': res.threshold,
        'skipped': res.skipped,
        'error': res.error,
      });
    }

    if (req.method == 'GET' && path == 'api/wishlist') {
      return _jsonOk({
        'items': orchestrator.snapshot.wishList
            .take(20)
            .map((w) => w.toJson())
            .toList(),
      });
    }

    if (req.method == 'POST' && path == 'api/wishlist') {
      final body = await _readJsonObject(req);
      final query = (body['query'] as String?)?.trim() ?? '';
      final guestId = (body['guestId'] as String?)?.trim() ?? 'lan_guest';
      final guestName = (body['guestName'] as String?)?.trim() ?? 'Guest';
      final res = await orchestrator.submitWishListRequest(
        query: query,
        guestId: guestId,
        guestName: guestName,
      );
      return _jsonOk({
        'ok': res.ok,
        'message': res.message,
        'error': res.error,
        'item': res.item?.toJson(),
      });
    }

    if (req.method == 'DELETE' && path.startsWith('api/queue/')) {
      final entryId = Uri.decodeComponent(path.substring('api/queue/'.length));
      final guestId = req.url.queryParameters['guestId']?.trim() ?? '';
      final res = orchestrator.removeOwnQueueEntry(
        entryId: entryId,
        guestId: guestId,
      );
      return _jsonOk({'ok': res.ok, 'error': res.error});
    }

    if (req.method == 'POST' && path == 'api/queue') {
      final body = await _readJsonObject(req);
      final trackId = body['trackId'] as String?;
      final guestId = (body['guestId'] as String?) ?? 'lan_guest';
      final guestName = (body['guestName'] as String?)?.trim() ?? 'Guest';
      final dedication = (body['dedication'] as String?)?.trim();
      if (trackId == null) {
        return _jsonError(400, 'Missing trackId');
      }
      final track = database.getTrackById(trackId);
      if (track == null) {
        return _jsonError(404, 'Track not found');
      }
      final res = await orchestrator.enqueueTrack(
        track: track,
        guestId: guestId,
        guestName: guestName.isEmpty ? 'Guest' : guestName,
        dedication: dedication,
      );
      return _jsonOk({
        'accepted': res.accepted,
        'upvoted': res.wasUpvotedInstead,
        'message': res.infoMessage,
        'error': res.rejectionReason,
      });
    }

    if (req.method == 'POST' &&
        path.startsWith('api/queue/') &&
        path.endsWith('/vote')) {
      final parts = path.split('/');
      if (parts.length == 4) {
        final entryId = parts[2];
        final body = await _readJsonObject(req);
        final guestId = (body['guestId'] as String?) ?? 'lan_guest';
        final ok = orchestrator.toggleVote(entryId: entryId, guestId: guestId);
        final locked = !ok && orchestrator.queueEngine.isLockedNext(entryId);
        return _jsonOk({
          'ok': ok,
          'error': ok
              ? null
              : (locked
                  ? 'Next song is locked and will play next.'
                  : 'You cannot upvote your own song.'),
        });
      }
    }

    if (req.method == 'POST' && path == 'api/guest/name') {
      final body = await _readJsonObject(req);
      final guestId = (body['guestId'] as String?)?.trim() ?? '';
      final guestName = (body['guestName'] as String?)?.trim() ?? '';
      if (guestId.isEmpty || guestName.isEmpty) {
        return _jsonError(400, 'Missing guestId or guestName');
      }
      final capped = guestName.length > 24 ? guestName.substring(0, 24) : guestName;
      final updatedCount = orchestrator.renameGuest(
        guestId: guestId,
        newName: capped,
      );
      return _jsonOk({
        'ok': true,
        'guestName': capped,
        'updatedCount': updatedCount,
      });
    }

    if (req.method == 'POST' && path == 'api/upload') {
      return _handleUpload(req);
    }

    if (req.method == 'POST' && path == 'api/host/auth') {
      if (!orchestrator.snapshot.hostPinEnabled) {
        return _jsonError(
          403,
          'Host PIN is not set yet. Set a Host PIN in Kiosk Settings first.',
        );
      }
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final ip = _remoteIp(req);
      if (_authFailuresByIp.length > 512) {
        _authFailuresByIp.removeWhere(
          (_, v) => v.lockedUntilMs <= nowMs && nowMs - v.windowStartMs > 60000,
        );
      }
      final failRec = _authFailuresByIp[ip];
      if (failRec != null && failRec.lockedUntilMs > nowMs) {
        final retrySec =
            ((failRec.lockedUntilMs - nowMs) / 1000).ceil().clamp(1, 60);
        return Response(
          429,
          body: jsonEncode({
            'accepted': false,
            'error': 'Too many failed PIN attempts. Try again in ${retrySec}s.',
          }),
          headers: {
            'Content-Type': 'application/json; charset=utf-8',
            'Retry-After': '$retrySec',
          },
        );
      }
      final body = await _readJsonObject(req);
      final pin = (body['pin'] as String?)?.trim() ?? '';
      if (!orchestrator.verifyHostPin(pin)) {
        final inWindow =
            failRec != null && (nowMs - failRec.windowStartMs) < 60000;
        final nextCount = inWindow ? (failRec.count + 1) : 1;
        final windowStart = inWindow ? failRec.windowStartMs : nowMs;
        final lockedUntil =
            nextCount >= maxAuthFailuresPerMinute ? (nowMs + authLockoutMs) : 0;
        _authFailuresByIp[ip] = (
          count: nextCount,
          windowStartMs: windowStart,
          lockedUntilMs: lockedUntil,
        );
        if (lockedUntil > 0) {
          return Response(
            429,
            body: jsonEncode({
              'accepted': false,
              'error': 'Too many failed PIN attempts. Locked for 60s.',
            }),
            headers: {
              'Content-Type': 'application/json; charset=utf-8',
              'Retry-After': '60',
            },
          );
        }
        return _jsonError(401, 'Incorrect Host PIN.');
      }
      _authFailuresByIp.remove(ip);
      final token = _issueHostToken();
      return _jsonOk({'ok': true, 'token': token});
    }

    if (path.startsWith('api/host/')) {
      if (!_isValidHostRequest(req)) {
        return _jsonError(401, 'Host authentication required.');
      }

      if (req.method == 'POST' && path == 'api/host/logout') {
        final token = _extractBearerToken(req);
        if (token != null) {
          _hostTokens.remove(token);
        }
        return _jsonOk({'ok': true});
      }

      if (req.method == 'GET' && path == 'api/host/state') {
        return _jsonOk(_buildHostStateMap());
      }

      if (req.method == 'POST' && path == 'api/host/playback') {
        final body = await _readJsonObject(req);
        final action = (body['action'] as String?)?.trim() ?? '';
        switch (action) {
          case 'play_pause':
            orchestrator.togglePlayPause();
            break;
          case 'back':
            await orchestrator.blendPrevious();
            break;
          case 'skip':
            await orchestrator.blendNext(manualSkip: true);
            break;
          case 'duck':
            final enabled = body['enabled'];
            if (enabled is bool) {
              orchestrator.setSpeechDucked(enabled);
            } else {
              orchestrator.toggleSpeechDuck();
            }
            break;
          case 'karaoke':
            final enabled = body['enabled'];
            if (enabled is bool) {
              await orchestrator.setKaraokeEnabled(enabled);
            } else {
              await orchestrator.toggleKaraokeMode();
            }
            break;
          case 'volume':
            final val = body['value'];
            if (val is num) {
              orchestrator.setVolume(val.toDouble());
            }
            break;
          case 'max_volume':
            final val = body['value'];
            if (val is num) {
              orchestrator.setMaxVolumeCeiling(val.toDouble());
            }
            break;
          default:
            return _jsonError(400, 'Unknown playback action: $action');
        }
        return _jsonOk(_buildHostStateMap());
      }

      if (req.method == 'DELETE' && path.startsWith('api/host/queue/')) {
        final entryId = Uri.decodeComponent(
          path.substring('api/host/queue/'.length),
        );
        final ok = orchestrator.removeQueueEntry(entryId);
        return _jsonOk({'ok': ok, ..._buildHostStateMap()});
      }

      if (req.method == 'POST' &&
          path.startsWith('api/host/queue/') &&
          path.endsWith('/move')) {
        final parts = path.split('/');
        if (parts.length == 5) {
          final entryId = Uri.decodeComponent(parts[3]);
          final body = await _readJsonObject(req);
          final dir = (body['direction'] as String?)?.trim() ?? '';
          final ok = orchestrator.moveQueueEntry(entryId, direction: dir);
          return _jsonOk({'ok': ok, ..._buildHostStateMap()});
        }
      }

      if (req.method == 'POST' && path == 'api/host/settings') {
        final body = await _readJsonObject(req);
        if (body['autoDjEnabled'] is bool) {
          orchestrator.setAutoDjEnabled(body['autoDjEnabled'] as bool);
        }
        if (body['guestUploadsEnabled'] is bool) {
          orchestrator.setGuestUploadsEnabled(
            body['guestUploadsEnabled'] as bool,
          );
        }
        if (body.containsKey('autoDjPreferredGenre')) {
          final g = (body['autoDjPreferredGenre'] as String?)?.trim();
          orchestrator.setAutoDjPreferredGenre(
            (g == null || g.isEmpty) ? null : g,
          );
        }
        if (body.containsKey('activePartyMoodId')) {
          final m = (body['activePartyMoodId'] as String?)?.trim();
          orchestrator.setActivePartyMood((m == null || m.isEmpty) ? null : m);
        }
        if (body['maxTrackDurationMinutes'] is num) {
          orchestrator.setMaxTrackDurationMinutes(
            (body['maxTrackDurationMinutes'] as num).round(),
          );
        }
        if (body['maxGuestQueueSize'] is num) {
          orchestrator.setMaxGuestQueueSize(
            (body['maxGuestQueueSize'] as num).round(),
          );
        }
        if (body['voteToSkipThreshold'] is num) {
          orchestrator.setVoteToSkipThreshold(
            (body['voteToSkipThreshold'] as num).round(),
          );
        }
        if (body['requireUploadApproval'] is bool) {
          orchestrator.setRequireUploadApproval(
            body['requireUploadApproval'] as bool,
          );
        }
        if (body['loudnessNormEnabled'] is bool) {
          orchestrator.setLoudnessNormEnabled(
            body['loudnessNormEnabled'] as bool,
          );
        }
        if (body['wishlistEnabled'] is bool) {
          orchestrator.setWishlistEnabled(body['wishlistEnabled'] as bool);
        }
        if (body['wishlistAutoFetch'] is bool) {
          orchestrator.setWishlistAutoFetch(body['wishlistAutoFetch'] as bool);
        }
        if (body['reactionsEnabled'] is bool) {
          orchestrator.setReactionsEnabled(body['reactionsEnabled'] as bool);
        }
        if (body['photoWallEnabled'] is bool) {
          orchestrator.setPhotoWallEnabled(body['photoWallEnabled'] as bool);
        }
        return _jsonOk(_buildHostStateMap());
      }

      if (req.method == 'POST' && path == 'api/host/soundboard') {
        final body = await _readJsonObject(req);
        final rawId = (body['jingleId'] as String?)?.trim() ?? '';
        final duck = body['duckAudio'] != false;
        SoundboardJingleId? match;
        for (final j in SoundboardJingleId.values) {
          if (j.name == rawId) {
            match = j;
            break;
          }
        }
        if (match == null) {
          return _jsonError(400, 'Unknown soundboard jingle: $rawId');
        }
        final ok = await orchestrator.playSoundboardJingle(
          match,
          brieflyDuck: duck,
        );
        return _jsonOk({'ok': ok, ..._buildHostStateMap()});
      }

      if (req.method == 'POST' &&
          path.startsWith('api/host/photos/') &&
          path.endsWith('/approve')) {
        final parts = path.split('/');
        if (parts.length == 5) {
          final id = Uri.decodeComponent(parts[3]);
          orchestrator.approvePartyPhoto(id);
          return _jsonOk({'ok': true, ..._buildHostStateMap()});
        }
      }

      if (req.method == 'GET' &&
          path.startsWith('api/host/photos/') &&
          path.endsWith('/image')) {
        final parts = path.split('/');
        if (parts.length == 5) {
          final photoId = Uri.decodeComponent(parts[3]);
          final photo = database.getPartyPhotoById(photoId);
          if (photo == null) return Response.notFound('Photo not found');
          final file = File(photo.filePath);
          if (!file.existsSync()) return Response.notFound('Photo missing');
          final ext = p.extension(file.path).toLowerCase();
          final contentType = ext == '.png'
              ? 'image/png'
              : (ext == '.webp' ? 'image/webp' : 'image/jpeg');
          return Response.ok(
            file.readAsBytesSync(),
            headers: {
              'Content-Type': contentType,
              'Cache-Control': 'no-store',
            },
          );
        }
      }

      if (req.method == 'DELETE' && path.startsWith('api/host/photos/')) {
        final id = Uri.decodeComponent(path.substring('api/host/photos/'.length));
        orchestrator.deletePartyPhoto(id);
        return _jsonOk({'ok': true, ..._buildHostStateMap()});
      }

      if (req.method == 'POST' && path == 'api/host/wishlist/search') {
        final body = await _readJsonObject(req);
        final query = (body['query'] as String?)?.trim() ?? '';
        final res = await orchestrator.searchWishListCandidates(query: query);
        return _jsonOk({
          'ok': res.error == null || res.candidates.isNotEmpty,
          'error': res.error,
          'candidates': res.candidates.map((c) => c.toJson()).toList(),
        });
      }

      if (req.method == 'POST' &&
          path.startsWith('api/host/wishlist/') &&
          path.endsWith('/fetch')) {
        final parts = path.split('/');
        if (parts.length == 5) {
          final id = int.tryParse(parts[3]);
          if (id == null) return _jsonError(400, 'Invalid wish list id');
          final body = await _readJsonObject(req, allowEmpty: true);
          final overrideQuery = body['query'] as String?;
          final selectedUrl = body['url'] as String?;
          final selectedTitle = body['title'] as String?;
          final res = await orchestrator.approveAndFetchWishListItem(
            id,
            overrideQuery: overrideQuery,
            selectedUrl: selectedUrl,
            selectedTitle: selectedTitle,
          );
          return _jsonOk({
            'ok': res.ok,
            'error': res.error,
            ..._buildHostStateMap(),
          });
        }
      }

      if (req.method == 'DELETE' && path.startsWith('api/host/wishlist/')) {
        final id = int.tryParse(path.substring('api/host/wishlist/'.length));
        if (id == null) return _jsonError(400, 'Invalid wish list id');
        orchestrator.rejectWishListItem(id);
        return _jsonOk({'ok': true, ..._buildHostStateMap()});
      }

      if (req.method == 'POST' &&
          path.startsWith('api/host/uploads/') &&
          path.endsWith('/approve')) {
        final parts = path.split('/');
        if (parts.length == 5) {
          final id = Uri.decodeComponent(parts[3]);
          final res = await orchestrator.approvePendingUpload(id);
          return _jsonOk({
            'ok': res?.accepted ?? false,
            'error': res?.rejectionReason,
            ..._buildHostStateMap(),
          });
        }
      }

      if (req.method == 'DELETE' && path.startsWith('api/host/uploads/')) {
        final id = Uri.decodeComponent(
          path.substring('api/host/uploads/'.length),
        );
        final ok = orchestrator.rejectPendingUpload(id);
        return _jsonOk({'ok': ok, ..._buildHostStateMap()});
      }

      if (req.method == 'GET' && path == 'api/host/history') {
        return _jsonOk(orchestrator.getPartyRecapStats().toJson());
      }

      if (req.method == 'POST' && path == 'api/host/session/reset') {
        orchestrator.startNewPartySession();
        return _jsonOk(_buildHostStateMap());
      }

      if (req.method == 'GET' && path == 'api/host/export.m3u') {
        final m3u = orchestrator.getPartyRecapStats().toM3u();
        return Response.ok(
          m3u,
          headers: {
            'Content-Type': 'audio/x-mpegurl; charset=utf-8',
            'Content-Disposition': 'attachment; filename="party-playlist.m3u"',
          },
        );
      }

      if (req.method == 'GET' && path == 'api/host/export.csv') {
        final csv = orchestrator.getPartyRecapStats().toCsv();
        return Response.ok(
          csv,
          headers: {
            'Content-Type': 'text/csv; charset=utf-8',
            'Content-Disposition': 'attachment; filename="party-history.csv"',
          },
        );
      }

      if (req.method == 'POST' && path == 'api/host/announce') {
        final body = await _readJsonObject(req);
        final message = (body['message'] as String?)?.trim() ?? '';
        final dur = body['durationSec'] is num
            ? (body['durationSec'] as num).round()
            : 15;
        final duck = body['duckAudio'] == true;
        orchestrator.showStageAnnouncement(
          message,
          durationSec: dur,
          duckAudio: duck,
        );
        return _jsonOk(_buildHostStateMap());
      }

      if (req.method == 'DELETE' && path == 'api/host/announce') {
        orchestrator.clearStageAnnouncement();
        return _jsonOk(_buildHostStateMap());
      }

      return _jsonError(404, 'Unknown host API route');
    }

    if (req.method == 'GET' && path.startsWith('api/artwork/')) {
      final trackId = path.substring('api/artwork/'.length);
      final livePath = _liveArtworkPathForTrackId(trackId);
      if (livePath == null || livePath.isEmpty) {
        return Response.notFound('No artwork');
      }
      final file = File(livePath);
      if (!file.existsSync()) {
        return Response.notFound('No artwork');
      }
      final ext = p.extension(file.path).toLowerCase();
      final contentType = switch (ext) {
        '.png' => 'image/png',
        '.webp' => 'image/webp',
        _ => 'image/jpeg',
      };
      return Response.ok(
        file.readAsBytesSync(),
        headers: {
          'Content-Type': contentType,
          'Cache-Control': 'no-store, no-cache, must-revalidate',
        },
      );
    }

    return Response.notFound('Not found');
  }

  Future<Response> _handleUpload(Request req) async {
    if (!orchestrator.snapshot.guestUploadsEnabled) {
      return _jsonError(403, 'Guest uploads are disabled by the host.');
    }
    if (_activeUploads >= maxConcurrentUploads) {
      return _jsonError(429, 'Too many uploads in progress. Try again shortly.');
    }
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (!_checkAndRecordUploadRate(_remoteIp(req), nowMs)) {
      return _jsonError(429, 'Upload rate limit reached. Wait a minute.');
    }
    if (_directorySizeBytes(uploadsDirectory) >= maxUploadsTotalBytes) {
      return _jsonError(507, 'Guest upload storage quota reached.');
    }

    final rawName = Uri.decodeComponent(
      req.headers['x-file-name'] ?? 'upload.mp3',
    );
    final guestId = Uri.decodeComponent(
      req.headers['x-guest-id'] ?? 'lan_guest',
    );
    final guestName = Uri.decodeComponent(
      req.headers['x-guest-name'] ?? 'Guest',
    );

    final ext = p.extension(rawName).toLowerCase();
    if (!AudioFileValidator.isSupportedFilePath(rawName)) {
      return _jsonError(400, 'Unsupported or hidden audio filename: $rawName');
    }

    if (!uploadsDirectory.existsSync()) {
      uploadsDirectory.createSync(recursive: true);
    }
    final safeBase = p
        .basenameWithoutExtension(rawName)
        .replaceAll(RegExp(r'[^a-zA-Z0-9._ -]'), '_')
        .trim();
    final targetName =
        '${DateTime.now().millisecondsSinceEpoch}_${_secureRandom.nextInt(9999)}_${safeBase.isEmpty ? 'track' : safeBase}$ext';
    final targetFile = File(p.join(uploadsDirectory.path, targetName));
    final tempFile = File('${targetFile.path}.tmp');

    _activeUploads++;
    try {
      final headerBuf = BytesBuilder(copy: false);
      var totalWritten = 0;
      final sink = tempFile.openWrite();
      try {
        await for (final chunk in req.read()) {
          totalWritten += chunk.length;
          if (totalWritten > maxUploadBytes) {
            await sink.close();
            if (tempFile.existsSync()) tempFile.deleteSync();
            return _jsonError(413, 'File exceeds 50 MB limit.');
          }
          if (headerBuf.length < 64) {
            final need = 64 - headerBuf.length;
            headerBuf.add(chunk.length <= need ? chunk : chunk.sublist(0, need));
          }
          sink.add(chunk);
        }
        await sink.flush();
      } finally {
        await sink.close();
      }

      final headerBytes = headerBuf.takeBytes();
      if (totalWritten < AudioFileValidator.minAudioBytes ||
          !AudioFileValidator.hasValidAudioBytes(headerBytes, ext)) {
        if (tempFile.existsSync()) tempFile.deleteSync();
        return _jsonError(400, 'Invalid or corrupted audio file.');
      }
      await tempFile.rename(targetFile.path);
    } catch (_) {
      if (tempFile.existsSync()) {
        try {
          tempFile.deleteSync();
        } catch (_) {}
      }
      return _jsonError(400, 'Could not process uploaded file.');
    } finally {
      _activeUploads = max(0, _activeUploads - 1);
    }

    final track = await scanner.indexSingleFile(
      targetFile,
      sourceType: TrackSourceType.guestSession,
    );
    if (track == null) {
      return _jsonError(500, 'Could not index uploaded track.');
    }

    if (orchestrator.snapshot.requireUploadApproval) {
      orchestrator.addPendingUpload(
        track: track,
        guestId: guestId,
        guestName: guestName,
      );
      return _jsonOk({
        'accepted': true,
        'pendingApproval': true,
        'title': track.title,
        'message': 'Uploaded "${track.title}" — waiting for host approval.',
      });
    }

    final res = await orchestrator.enqueueTrack(
      track: track,
      guestId: guestId,
      guestName: guestName,
    );

    return _jsonOk({
      'accepted': res.accepted,
      'title': track.title,
      'error': res.rejectionReason,
    });
  }

  static bool _hasValidImageMagicBytes(Uint8List bytes, String ext) {
    if (bytes.length < 12) return false;
    if (ext == '.jpg' || ext == '.jpeg') {
      return bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF;
    }
    if (ext == '.png') {
      return bytes[0] == 0x89 &&
          bytes[1] == 0x50 &&
          bytes[2] == 0x4E &&
          bytes[3] == 0x47;
    }
    if (ext == '.webp') {
      return bytes[0] == 0x52 &&
          bytes[1] == 0x49 &&
          bytes[2] == 0x46 &&
          bytes[3] == 0x46 &&
          bytes[8] == 0x57 &&
          bytes[9] == 0x45 &&
          bytes[10] == 0x42 &&
          bytes[11] == 0x50;
    }
    return false;
  }

  Future<Response> _handlePhotoUpload(Request req) async {
    if (!orchestrator.snapshot.photoWallEnabled) {
      return _jsonError(403, 'Party Photo Wall is disabled by the host.');
    }
    if (_activeUploads >= maxConcurrentUploads) {
      return _jsonError(429, 'Too many uploads in progress. Try again shortly.');
    }
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (!_checkAndRecordUploadRate(_remoteIp(req), nowMs)) {
      return _jsonError(429, 'Upload rate limit reached. Wait a minute.');
    }
    if (_directorySizeBytes(photosDirectory) >= maxPhotosTotalBytes) {
      return _jsonError(507, 'Party photo storage quota reached.');
    }
    final rawName = Uri.decodeComponent(
      req.headers['x-file-name'] ?? 'photo.jpg',
    );
    final guestId = Uri.decodeComponent(
      req.headers['x-guest-id'] ?? 'lan_guest',
    );
    final guestName = Uri.decodeComponent(
      req.headers['x-guest-name'] ?? 'Guest',
    );
    final caption = Uri.decodeComponent(
      req.headers['x-photo-caption'] ?? '',
    );
    final ext = p.extension(rawName).toLowerCase();
    if (!const {'.jpg', '.jpeg', '.png', '.webp'}.contains(ext)) {
      return _jsonError(400, 'Unsupported photo format ($ext). Use JPG, PNG, or WebP.');
    }

    if (!photosDirectory.existsSync()) {
      photosDirectory.createSync(recursive: true);
    }
    final targetName =
        'photo_${DateTime.now().millisecondsSinceEpoch}_${_secureRandom.nextInt(9999)}$ext';
    final targetFile = File(p.join(photosDirectory.path, targetName));
    final tempFile = File('${targetFile.path}.tmp');

    _activeUploads++;
    try {
      final headerBuf = BytesBuilder(copy: false);
      var totalWritten = 0;
      final sink = tempFile.openWrite();
      try {
        await for (final chunk in req.read()) {
          totalWritten += chunk.length;
          if (totalWritten > maxPhotoBytes) {
            await sink.close();
            if (tempFile.existsSync()) tempFile.deleteSync();
            return _jsonError(413, 'Photo exceeds 10 MB limit.');
          }
          if (headerBuf.length < 32) {
            final need = 32 - headerBuf.length;
            headerBuf.add(chunk.length <= need ? chunk : chunk.sublist(0, need));
          }
          sink.add(chunk);
        }
        await sink.flush();
      } finally {
        await sink.close();
      }

      final headerBytes = headerBuf.takeBytes();
      if (!_hasValidImageMagicBytes(headerBytes, ext)) {
        if (tempFile.existsSync()) tempFile.deleteSync();
        return _jsonError(400, 'Invalid or corrupted image file.');
      }
      await tempFile.rename(targetFile.path);
    } catch (_) {
      if (tempFile.existsSync()) {
        try {
          tempFile.deleteSync();
        } catch (_) {}
      }
      return _jsonError(400, 'Could not process uploaded photo.');
    } finally {
      _activeUploads = max(0, _activeUploads - 1);
    }

    final photo = orchestrator.addPartyPhoto(
      filePath: targetFile.path,
      caption: caption,
      guestId: guestId,
      guestName: guestName,
    );
    return _jsonOk({
      'ok': true,
      'approved': photo.approved,
      'photo': photo.toJson(),
      'message': photo.approved
          ? 'Photo shared to the TV Stage!'
          : 'Photo uploaded — waiting for host approval.',
    });
  }

  void _broadcastGuestUpdate() {
    if (_guestSockets.isEmpty) return;
    _sendToSockets(_guestSockets, '{"type":"update"}');
  }

  void _broadcastStageState() {
    if (_stageSockets.isEmpty) return;
    _sendToSockets(_stageSockets, _buildStageStateJson());
  }

  String? _liveArtworkPathForTrackId(String trackId) {
    final snap = orchestrator.snapshot;
    if (snap.currentTrack?.id == trackId) {
      return snap.currentTrack?.artworkPath;
    }
    if (snap.nextTrack?.id == trackId) {
      return snap.nextTrack?.artworkPath;
    }
    for (final entry in snap.queue) {
      if (entry.track.id == trackId) {
        return entry.track.artworkPath;
      }
    }
    return database.getTrackById(trackId)?.artworkPath;
  }

  String _artworkVersionForPath(String? path) {
    if (path == null || path.isEmpty) return '';
    try {
      final file = File(path);
      if (!file.existsSync()) return '';
      final stat = file.statSync();
      return '${stat.modified.millisecondsSinceEpoch}_${stat.size}_${path.hashCode.toRadixString(36)}';
    } catch (_) {
      return '';
    }
  }

  List<Map<String, Object?>> _buildUpNextList(PlaybackSnapshot snap) {
    if (snap.queue.isNotEmpty) {
      return snap.queue
          .take(3)
          .map(
            (e) => {
              'id': e.track.id,
              'title': e.track.title,
              'artist': e.track.artist,
              'guestName': e.guestName,
              'isAutoDj': e.isAutoDj,
              'hasArtwork': e.track.artworkPath != null &&
                  e.track.artworkPath!.isNotEmpty &&
                  File(e.track.artworkPath!).existsSync(),
              'artworkKey': _artworkVersionForPath(e.track.artworkPath),
            },
          )
          .toList();
    }
    if (snap.nextTrack != null) {
      final nt = snap.nextTrack!;
      return [
        {
          'id': nt.id,
          'title': nt.title,
          'artist': nt.artist,
          'guestName': 'Auto-DJ',
          'isAutoDj': true,
          'hasArtwork': nt.artworkPath != null &&
              nt.artworkPath!.isNotEmpty &&
              File(nt.artworkPath!).existsSync(),
          'artworkKey': _artworkVersionForPath(nt.artworkPath),
        },
      ];
    }
    return const [];
  }

  Map<String, Object?> _buildHostStateMap() {
    final snap = orchestrator.snapshot;
    final currentJson = snap.currentTrack?.toJson();
    if (currentJson != null) {
      final artPath = snap.currentTrack?.artworkPath;
      currentJson['hasArtwork'] =
          artPath != null && artPath.isNotEmpty && File(artPath).existsSync();
      currentJson['artworkKey'] = _artworkVersionForPath(artPath);
    }
    final genres = database.getGenreCounts(
      excludeHiddenDuplicates: snap.autoFilterDuplicates,
    );
    return {
      'currentTrack': currentJson,
      'requestedBy': snap.currentRequestedBy,
      'isPlaying': snap.isPlaying,
      'canSkipBack': snap.canSkipBack,
      'isDucked': snap.isSpeechDucked,
      'volume': snap.volume,
      'maxVolumeCeiling': snap.maxVolumeCeiling,
      'autoDjEnabled': snap.autoDjEnabled,
      'autoDjPreferredGenre': snap.autoDjPreferredGenre,
      'partyMoods': snap.partyMoods.map((m) => m.toJson()).toList(),
      'activePartyMoodId': snap.activePartyMoodId,
      'maxTrackDurationMinutes': snap.maxTrackDurationMinutes,
      'maxGuestQueueSize': snap.maxGuestQueueSize,
      'voteToSkipThreshold': snap.voteToSkipThreshold,
      'requireUploadApproval': snap.requireUploadApproval,
      'loudnessNormEnabled': snap.loudnessNormEnabled,
      'karaokeEnabled': snap.karaokeEnabled,
      'karaokeProcessing': snap.karaokeProcessing,
      'wishlistEnabled': snap.wishlistEnabled,
      'wishlistAutoFetch': snap.wishlistAutoFetch,
      'reactionsEnabled': snap.reactionsEnabled,
      'photoWallEnabled': snap.photoWallEnabled,
      'partyPhotos': snap.partyPhotos.map((p) => p.toJson()).toList(),
      'wishList': snap.wishList.map((w) => w.toJson()).toList(),
      'pendingUploads': snap.pendingUploads.map((u) => u.toJson()).toList(),
      'sessionPlayedCount': orchestrator.getPartyRecapStats().totalPlayed,
      'guestUploadsEnabled': snap.guestUploadsEnabled,
      'connectedGuests': connectedGuestCount,
      'announcement': snap.activeStageAnnouncement,
      'announcementExpiresAtMs': snap.stageAnnouncementExpiresAtMs,
      'queue': [
        for (var i = 0; i < snap.queue.length; i++)
          {
            ...snap.queue[i].toJson(),
            'isLockedNext': i == 0 && !snap.queue[i].isAutoDj,
          },
      ],
      'genres': genres
          .take(80)
          .map((g) => {'genre': g.genre, 'count': g.count})
          .toList(),
    };
  }

  String _buildStageStateJson() {
    final snap = orchestrator.snapshot;
    final currentJson = snap.currentTrack?.toJson();
    if (currentJson != null) {
      final artPath = snap.currentTrack?.artworkPath;
      currentJson['hasArtwork'] =
          artPath != null && artPath.isNotEmpty && File(artPath).existsSync();
      currentJson['artworkKey'] = _artworkVersionForPath(artPath);
    }
    final nextJson = snap.nextTrack?.toJson();
    if (nextJson != null) {
      final nextPath = snap.nextTrack?.artworkPath;
      nextJson['hasArtwork'] = nextPath != null &&
          nextPath.isNotEmpty &&
          File(nextPath).existsSync();
      nextJson['artworkKey'] = _artworkVersionForPath(nextPath);
    }
    final stageLyrics =
        (snap.currentLyrics?.showInStageView ?? false) ? snap.currentLyrics : null;
    return jsonEncode({
      'type': 'state',
      'currentTrack': currentJson,
      'requestedBy': snap.currentRequestedBy,
      'nextTrack': nextJson,
      'upNext': _buildUpNextList(snap),
      'positionMs': orchestrator.positionNotifier.value,
      'lyricsOffsetMs': orchestrator.lyricsOffsetNotifier.value,
      'durationMs': snap.durationMs,
      'isPlaying': snap.isPlaying,
      'showQrInStageView': snap.showQrInStageView,
      'guestUrl': lanUrl,
      'wifiSsid': snap.wifiSsid.trim(),
      'hasWifiQr': snap.wifiSsid.trim().isNotEmpty,
      'wifiQrKey':
          '${snap.wifiSsid}_${snap.wifiPassword.hashCode}_${snap.wifiSecurity}',
      'isBlending': snap.isBlending,
      'blendProgress': orchestrator.blendProgressNotifier.value,
      'lyrics': stageLyrics?.lines.map((l) => l.toJson()).toList() ?? [],
      'plainLyrics': stageLyrics?.plainText ?? '',
      'announcement': snap.activeStageAnnouncement,
      'announcementExpiresAtMs': snap.stageAnnouncementExpiresAtMs,
      'dedication': snap.currentDedication,
      'reactionsEnabled': snap.reactionsEnabled,
      'photoWallEnabled': snap.photoWallEnabled,
      'photos': snap.partyPhotos
          .where((p) => p.approved)
          .map((p) => p.toJson())
          .toList(),
    });
  }

  void _sendToSockets(Set<WebSocketChannel> sockets, String message) {
    final dead = <WebSocketChannel>[];
    for (final s in sockets) {
      try {
        s.sink.add(message);
      } catch (_) {
        dead.add(s);
      }
    }
    for (final d in dead) {
      sockets.remove(d);
    }
  }

  static Future<String> _detectBestLanIp() async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      String? fallback;
      for (final iface in interfaces) {
        final lowerName = iface.name.toLowerCase();
        if (lowerName.contains('virtual') ||
            lowerName.contains('vmware') ||
            lowerName.contains('hyper-v') ||
            lowerName.contains('wsl')) {
          continue;
        }
        for (final addr in iface.addresses) {
          final ip = addr.address;
          if (ip.startsWith('169.254.')) continue;
          if (ip.startsWith('192.168.') || ip.startsWith('10.')) {
            return ip;
          }
          fallback ??= ip;
        }
      }
      return fallback ?? '127.0.0.1';
    } catch (_) {
      return '127.0.0.1';
    }
  }

  bool _isAllowedOrigin(String? origin) {
    if (origin == null || origin.isEmpty) return false;
    return origin == 'http://$_lanIp:$_port' ||
        origin == 'http://127.0.0.1:$_port' ||
        origin == 'http://localhost:$_port';
  }

  Map<String, String> _securityHeadersForRequest(
    Request request, {
    String? contentType,
  }) {
    final headers = <String, String>{
      'X-Content-Type-Options': 'nosniff',
      'X-Frame-Options': 'DENY',
      'Referrer-Policy': 'no-referrer',
    };
    final origin = request.headers['origin'];
    if (_isAllowedOrigin(origin)) {
      headers['Access-Control-Allow-Origin'] = origin!;
      headers['Vary'] = 'Origin';
      headers['Access-Control-Allow-Methods'] = 'GET, POST, DELETE, OPTIONS';
      headers['Access-Control-Allow-Headers'] =
          'Origin, Content-Type, Authorization, X-File-Name, X-Guest-Id, X-Guest-Name, X-Photo-Caption';
    }
    if (contentType != null && contentType.toLowerCase().contains('text/html')) {
      headers['Content-Security-Policy'] =
          "default-src 'self'; script-src 'self' 'unsafe-inline'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; connect-src 'self' ws: wss:; frame-ancestors 'none'; base-uri 'self'; form-action 'self'";
    }
    return headers;
  }

  Middleware _securityHeadersMiddleware() {
    return (Handler innerHandler) {
      return (Request request) async {
        if (request.method == 'OPTIONS') {
          return Response.ok(
            '',
            headers: _securityHeadersForRequest(request),
          );
        }
        final response = await innerHandler(request);
        return response.change(
          headers: _securityHeadersForRequest(
            request,
            contentType: response.headers['content-type'],
          ),
        );
      };
    };
  }

  static Response _jsonOk(Map<String, Object?> data) => Response.ok(
        jsonEncode(data),
        headers: {'Content-Type': 'application/json; charset=utf-8'},
      );

  static Response _jsonError(int status, String message) => Response(
        status,
        body: jsonEncode({'accepted': false, 'error': message}),
        headers: {'Content-Type': 'application/json; charset=utf-8'},
      );

  Future<void> stop() async {
    _fftTimer?.cancel();
    await _eventSub?.cancel();
    for (final s in _guestSockets) {
      await s.sink.close();
    }
    for (final s in _stageSockets) {
      await s.sink.close();
    }
    _guestSockets.clear();
    _stageSockets.clear();
    await _server?.close(force: true);
    _server = null;
  }
}

class _HttpError implements Exception {
  const _HttpError(this.status, this.message);
  final int status;
  final String message;
}
