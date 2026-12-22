import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../core/models/track.dart';
import 'audio_file_validator.dart';
import 'jukebox_database.dart';

/// Progress payload emitted during library folder scanning.
class ScanProgress {
  const ScanProgress({
    required this.scannedFiles,
    required this.totalFiles,
    required this.indexedTracks,
  });

  final int scannedFiles;
  final int totalFiles;
  final int indexedTracks;
}

class _ScanWorkerRequest {
  const _ScanWorkerRequest({
    required this.sendPort,
    required this.folderPaths,
    required this.artworkDirPath,
    required this.existingIndex,
    required this.allExistingTracks,
  });

  final SendPort sendPort;
  final List<String> folderPaths;
  final String artworkDirPath;
  final Map<String, ({int mtimeMs, String sourceTypeName})> existingIndex;
  final List<({String id, String filePath})> allExistingTracks;
}

typedef _GetCurrentThreadNative = IntPtr Function();
typedef _GetCurrentThreadDart = int Function();
typedef _SetThreadPriorityNative = Int32 Function(IntPtr hThread, Int32 nPriority);
typedef _SetThreadPriorityDart = int Function(int hThread, int nPriority);

/// Lowers the current worker thread priority on Windows (`THREAD_PRIORITY_BELOW_NORMAL = -1`)
/// so heavy folder scans never starve audio playback or the UI thread.
void _lowerCurrentThreadPriorityOnWindows() {
  if (!Platform.isWindows) return;
  try {
    final kernel32 = DynamicLibrary.open('kernel32.dll');
    final getCurrentThread = kernel32
        .lookupFunction<_GetCurrentThreadNative, _GetCurrentThreadDart>(
      'GetCurrentThread',
    );
    final setThreadPriority = kernel32
        .lookupFunction<_SetThreadPriorityNative, _SetThreadPriorityDart>(
      'SetThreadPriority',
    );
    setThreadPriority(getCurrentThread(), -1);
  } catch (_) {
    // Best-effort OS priority hint; safe to ignore if unavailable.
  }
}

Future<void> _scanWorkerEntry(_ScanWorkerRequest request) async {
  _lowerCurrentThreadPriorityOnWindows();

  final artworkDir = Directory(request.artworkDirPath);
  if (!artworkDir.existsSync()) {
    artworkDir.createSync(recursive: true);
  }

  final audioFiles = <File>[];
  var dirEntriesSeen = 0;
  for (final rawPath in request.folderPaths) {
    final root = Directory(rawPath);
    if (!root.existsSync()) continue;
    final stack = <Directory>[root];
    while (stack.isNotEmpty) {
      final dir = stack.removeLast();
      try {
        await for (final entity in dir.list(followLinks: false)) {
          if (entity is File) {
            if (AudioFileValidator.isPlayableAudioFile(entity)) {
              audioFiles.add(entity);
            }
          } else if (entity is Directory) {
            if (!AudioFileValidator.isIgnoredDirectoryName(
              p.basename(entity.path),
            )) {
              stack.add(entity);
            }
          }
          dirEntriesSeen++;
          if (dirEntriesSeen % 80 == 0) {
            await Future<void>.delayed(const Duration(milliseconds: 2));
          }
        }
      } on FileSystemException {
        // Skip protected or inaccessible directories (e.g., Windows junctions).
      }
    }
  }

  final total = audioFiles.length;
  request.sendPort.send({
    'type': 'discovered',
    'total': total,
  });

  var scanned = 0;
  final batch = <Track>[];

  for (final file in audioFiles) {
    try {
      final normalizedPath = p.normalize(file.path);
      final stat = file.statSync();
      final mtimeMs = stat.modified.millisecondsSinceEpoch;
      final existing = request.existingIndex[normalizedPath];

      if (existing == null || existing.mtimeMs != mtimeMs) {
        final sourceType = existing != null
            ? TrackSourceType.values.firstWhere(
                (s) => s.name == existing.sourceTypeName,
                orElse: () => TrackSourceType.local,
              )
            : TrackSourceType.local;
        final track = await _extractTrackFromFile(
          file,
          artworkDirectory: artworkDir,
          sourceType: sourceType,
        );
        if (track != null) {
          batch.add(track);
        }
      }
    } catch (_) {
      // Skip unreadable or vanished files without aborting the entire scan.
    }

    scanned++;
    if (batch.length >= 15 || (scanned % 15 == 0 && scanned < total)) {
      request.sendPort.send({
        'type': 'batch',
        'tracks': List<Track>.from(batch),
        'scanned': scanned,
        'total': total,
      });
      batch.clear();
      // Keep CPU and disk I/O gentle so playback and UI remain smooth.
      await Future<void>.delayed(const Duration(milliseconds: 8));
    }
  }

  final unplayableIds = <String>[];
  var checkedExisting = 0;
  for (final entry in request.allExistingTracks) {
    if (!AudioFileValidator.isPlayableAudioFile(File(entry.filePath))) {
      unplayableIds.add(entry.id);
    }
    checkedExisting++;
    if (checkedExisting % 100 == 0) {
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
  }

  request.sendPort.send({
    'type': 'done',
    'tracks': batch,
    'scanned': scanned,
    'total': total,
    'unplayableIds': unplayableIds,
  });
}

Future<Track?> _extractTrackFromFile(
  File file, {
  required Directory artworkDirectory,
  TrackSourceType sourceType = TrackSourceType.local,
}) async {
  if (!AudioFileValidator.isPlayableAudioFile(file)) return null;
  if (!artworkDirectory.existsSync()) {
    artworkDirectory.createSync(recursive: true);
  }

  final normalizedPath = p.normalize(file.path);
  final trackId = LibraryScanner._hashId(normalizedPath);
  final stat = file.statSync();
  final mtimeMs = stat.modified.millisecondsSinceEpoch;

  String title = LibraryScanner._fallbackTitle(file.path);
  String artist = 'Unknown Artist';
  String album = '';
  String genre = '';
  int durationMs = 0;
  String? artworkPath;
  String? embeddedLyrics;

  try {
    final meta = readMetadata(file, getImage: true);
    if (meta.title != null && meta.title!.trim().isNotEmpty) {
      title = meta.title!.trim();
    } else {
      final parsed = LibraryScanner._parseArtistTitleFromFilename(file.path);
      if (parsed != null) {
        artist = parsed.$1;
        title = parsed.$2;
      }
    }
    if (meta.artist != null && meta.artist!.trim().isNotEmpty) {
      artist = meta.artist!.trim();
    }
    if (meta.album != null && meta.album!.trim().isNotEmpty) {
      album = meta.album!.trim();
    }
    if (meta.genres.isNotEmpty) {
      genre = meta.genres.first.trim();
    }
    if (meta.duration != null) {
      durationMs = meta.duration!.inMilliseconds;
    }
    if (meta.lyrics != null && meta.lyrics!.trim().isNotEmpty) {
      embeddedLyrics = meta.lyrics!.trim();
    }
    if (meta.pictures.isNotEmpty) {
      final pic = meta.pictures.first;
      if (pic.bytes.isNotEmpty) {
        final ext = pic.mimetype.contains('png') ? '.png' : '.jpg';
        final out = File(p.join(artworkDirectory.path, '$trackId$ext'));
        await out.writeAsBytes(pic.bytes, flush: true);
        artworkPath = out.path;
      }
    }
  } catch (_) {
    final parsed = LibraryScanner._parseArtistTitleFromFilename(file.path);
    if (parsed != null) {
      artist = parsed.$1;
      title = parsed.$2;
    }
  }

  return Track(
    id: trackId,
    filePath: normalizedPath,
    title: title,
    artist: artist,
    album: album,
    genre: genre,
    durationMs: durationMs,
    artworkPath: artworkPath,
    embeddedLyrics: embeddedLyrics,
    sourceType: sourceType,
    fileMtimeMs: mtimeMs,
    addedAtMs: DateTime.now().millisecondsSinceEpoch,
  );
}

class _PurgeUnplayableWorkerRequest {
  const _PurgeUnplayableWorkerRequest({
    required this.sendPort,
    required this.tracks,
  });

  final SendPort sendPort;
  final List<({String id, String filePath})> tracks;
}

Future<void> _purgeUnplayableWorkerEntry(
  _PurgeUnplayableWorkerRequest request,
) async {
  _lowerCurrentThreadPriorityOnWindows();

  final total = request.tracks.length;
  final unplayableIds = <String>[];
  var checked = 0;

  for (final entry in request.tracks) {
    if (!AudioFileValidator.isPlayableAudioFile(File(entry.filePath))) {
      unplayableIds.add(entry.id);
    }
    checked++;
    if (checked % 200 == 0) {
      request.sendPort.send({
        'type': 'progress',
        'checked': checked,
        'total': total,
      });
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
  }

  request.sendPort.send({
    'type': 'done',
    'checked': total,
    'total': total,
    'unplayableIds': unplayableIds,
  });
}

/// Recursively scans music folders on a low-priority background Isolate,
/// extracts metadata & cover artwork, and indexes into SQLite without stalling audio or UI.
class LibraryScanner {
  LibraryScanner({
    required this.database,
    required this.artworkDirectory,
  });

  final JukeboxDatabase database;
  final Directory artworkDirectory;

  static const Set<String> supportedExtensions =
      AudioFileValidator.supportedExtensions;

  Future<int> scanFolders(
    List<String> folderPaths, {
    void Function(ScanProgress progress)? onProgress,
  }) async {
    if (!artworkDirectory.existsSync()) {
      artworkDirectory.createSync(recursive: true);
    }

    for (final rawPath in folderPaths) {
      if (Directory(rawPath).existsSync()) {
        database.recordScannedFolder(rawPath);
      }
    }

    final existingIndex = database.getTrackMetadataIndex();
    final allExistingTracks = database.getAllTrackIdAndPaths();

    final receivePort = ReceivePort();
    final errorPort = ReceivePort();
    final completer = Completer<int>();

    StreamSubscription<dynamic>? sub;
    StreamSubscription<dynamic>? errSub;

    void cleanup() {
      sub?.cancel();
      errSub?.cancel();
      receivePort.close();
      errorPort.close();
    }

    errSub = errorPort.listen((dynamic errorPayload) {
      if (!completer.isCompleted) {
        cleanup();
        if (errorPayload is List && errorPayload.isNotEmpty) {
          completer.completeError(
            StateError('Background scan failed: ${errorPayload.first}'),
          );
        } else {
          completer.completeError(
            StateError('Background scan failed: $errorPayload'),
          );
        }
      }
    });

    sub = receivePort.listen((dynamic message) {
      if (message is! Map<Object?, Object?>) return;
      final type = message['type'] as String?;
      if (type == 'discovered') {
        final total = (message['total'] as int?) ?? 0;
        onProgress?.call(
          ScanProgress(
            scannedFiles: 0,
            totalFiles: total,
            indexedTracks: database.countTracks(),
          ),
        );
      } else if (type == 'batch') {
        final tracks = (message['tracks'] as List<dynamic>?)
                ?.whereType<Track>()
                .toList() ??
            const <Track>[];
        if (tracks.isNotEmpty) {
          database.upsertTracks(tracks);
        }
        onProgress?.call(
          ScanProgress(
            scannedFiles: (message['scanned'] as int?) ?? 0,
            totalFiles: (message['total'] as int?) ?? 0,
            indexedTracks: database.countTracks(),
          ),
        );
      } else if (type == 'done') {
        try {
          final tracks = (message['tracks'] as List<dynamic>?)
                  ?.whereType<Track>()
                  .toList() ??
              const <Track>[];
          if (tracks.isNotEmpty) {
            database.upsertTracks(tracks);
          }
          final unplayableIds = (message['unplayableIds'] as List<dynamic>?)
                  ?.whereType<String>()
                  .toList() ??
              const <String>[];
          if (unplayableIds.isNotEmpty) {
            database.deleteTracksByIds(unplayableIds);
          }
          final count = database.countTracks();
          onProgress?.call(
            ScanProgress(
              scannedFiles: (message['scanned'] as int?) ?? 0,
              totalFiles: (message['total'] as int?) ?? 0,
              indexedTracks: count,
            ),
          );
          cleanup();
          if (!completer.isCompleted) {
            completer.complete(count);
          }
        } catch (e, st) {
          cleanup();
          if (!completer.isCompleted) {
            completer.completeError(e, st);
          }
        }
      }
    });

    try {
      await Isolate.spawn<_ScanWorkerRequest>(
        _scanWorkerEntry,
        _ScanWorkerRequest(
          sendPort: receivePort.sendPort,
          folderPaths: List<String>.from(folderPaths),
          artworkDirPath: artworkDirectory.path,
          existingIndex: existingIndex,
          allExistingTracks: allExistingTracks,
        ),
        onError: errorPort.sendPort,
        debugName: 'jukebox_library_scanner',
      );
    } catch (e, st) {
      cleanup();
      completer.completeError(e, st);
    }

    return completer.future;
  }

  /// Validates all indexed tracks on disk in a low-priority background isolate
  /// and removes missing or unplayable rows from SQLite without blocking the UI.
  Future<List<String>> purgeUnplayableTracksInBackground({
    void Function(int checked, int total)? onProgress,
  }) async {
    final allTracks = database.getAllTrackIdAndPaths();
    if (allTracks.isEmpty) {
      onProgress?.call(0, 0);
      return const <String>[];
    }

    final receivePort = ReceivePort();
    final errorPort = ReceivePort();
    final completer = Completer<List<String>>();

    StreamSubscription<dynamic>? sub;
    StreamSubscription<dynamic>? errSub;

    void cleanup() {
      sub?.cancel();
      errSub?.cancel();
      receivePort.close();
      errorPort.close();
    }

    errSub = errorPort.listen((dynamic errorPayload) {
      if (!completer.isCompleted) {
        cleanup();
        if (errorPayload is List && errorPayload.isNotEmpty) {
          completer.completeError(
            StateError('Background cleanup failed: ${errorPayload.first}'),
          );
        } else {
          completer.completeError(
            StateError('Background cleanup failed: $errorPayload'),
          );
        }
      }
    });

    sub = receivePort.listen((dynamic message) {
      if (message is! Map<Object?, Object?>) return;
      final type = message['type'] as String?;
      if (type == 'progress') {
        final checked = (message['checked'] as int?) ?? 0;
        final total = (message['total'] as int?) ?? allTracks.length;
        onProgress?.call(checked, total);
      } else if (type == 'done') {
        try {
          final unplayableIds = (message['unplayableIds'] as List<dynamic>?)
                  ?.whereType<String>()
                  .toList() ??
              const <String>[];
          if (unplayableIds.isNotEmpty) {
            database.deleteTracksByIds(unplayableIds);
          }
          final checked = (message['checked'] as int?) ?? allTracks.length;
          final total = (message['total'] as int?) ?? allTracks.length;
          onProgress?.call(checked, total);
          cleanup();
          if (!completer.isCompleted) {
            completer.complete(unplayableIds);
          }
        } catch (e, st) {
          cleanup();
          if (!completer.isCompleted) {
            completer.completeError(e, st);
          }
        }
      }
    });

    try {
      await Isolate.spawn<_PurgeUnplayableWorkerRequest>(
        _purgeUnplayableWorkerEntry,
        _PurgeUnplayableWorkerRequest(
          sendPort: receivePort.sendPort,
          tracks: allTracks,
        ),
        onError: errorPort.sendPort,
        debugName: 'jukebox_unplayable_purge',
      );
    } catch (e, st) {
      cleanup();
      completer.completeError(e, st);
    }

    return completer.future;
  }

  /// Indexes a single audio file (used for guest uploads).
  Future<Track?> indexSingleFile(
    File file, {
    TrackSourceType sourceType = TrackSourceType.local,
    bool persist = true,
  }) async {
    final track = await _extractTrackFromFile(
      file,
      artworkDirectory: artworkDirectory,
      sourceType: sourceType,
    );
    if (track != null && persist) {
      database.upsertTrack(track);
    }
    return track;
  }

  static String _hashId(String input) {
    final digest = sha1.convert(utf8.encode(input.toLowerCase()));
    return digest.toString().substring(0, 16);
  }

  static String _fallbackTitle(String filePath) {
    return p.basenameWithoutExtension(filePath).replaceAll('_', ' ').trim();
  }

  static (String, String)? _parseArtistTitleFromFilename(String filePath) {
    final base = p.basenameWithoutExtension(filePath);
    final idx = base.indexOf(' - ');
    if (idx <= 0 || idx + 3 >= base.length) return null;
    final artist = base.substring(0, idx).trim();
    final title = base.substring(idx + 3).trim();
    if (artist.isEmpty || title.isEmpty) return null;
    return (artist, title);
  }
}
