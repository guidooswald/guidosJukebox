import 'dart:convert';
import 'dart:io';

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

/// Recursively scans music folders, extracts metadata & cover artwork, and indexes into SQLite.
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

    final audioFiles = <File>[];
    for (final rawPath in folderPaths) {
      final dir = Directory(rawPath);
      if (dir.existsSync()) {
        database.recordScannedFolder(rawPath);
      }
      await _collectAudioFiles(dir, audioFiles);
    }

    var scanned = 0;
    final batch = <Track>[];
    final seenPaths = <String>{};

    for (final file in audioFiles) {
      final normalizedPath = p.normalize(file.path);
      seenPaths.add(normalizedPath);

      final stat = file.statSync();
      final mtimeMs = stat.modified.millisecondsSinceEpoch;
      final existing = database.getTrackByPath(normalizedPath);

      if (existing == null || existing.fileMtimeMs != mtimeMs) {
        final track = await indexSingleFile(
          file,
          sourceType: existing?.sourceType ?? TrackSourceType.local,
          persist: false,
        );
        if (track != null) {
          batch.add(track);
        }
      }

      scanned++;
      if (batch.length >= 25) {
        database.upsertTracks(batch);
        batch.clear();
      }
      if (scanned % 10 == 0 || scanned == audioFiles.length) {
        onProgress?.call(
          ScanProgress(
            scannedFiles: scanned,
            totalFiles: audioFiles.length,
            indexedTracks: database.countTracks(),
          ),
        );
        // Yield briefly so UI remains responsive on large scans.
        await Future<void>.delayed(Duration.zero);
      }
    }

    if (batch.isNotEmpty) {
      database.upsertTracks(batch);
      batch.clear();
    }

    database.purgeUnplayableTracks();
    return database.countTracks();
  }

  /// Indexes a single audio file (used both by folder scan and guest uploads).
  Future<Track?> indexSingleFile(
    File file, {
    TrackSourceType sourceType = TrackSourceType.local,
    bool persist = true,
  }) async {
    if (!AudioFileValidator.isPlayableAudioFile(file)) return null;
    if (!artworkDirectory.existsSync()) {
      artworkDirectory.createSync(recursive: true);
    }

    final normalizedPath = p.normalize(file.path);
    final trackId = _hashId(normalizedPath);
    final stat = file.statSync();
    final mtimeMs = stat.modified.millisecondsSinceEpoch;

    String title = _fallbackTitle(file.path);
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
        final parsed = _parseArtistTitleFromFilename(file.path);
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
      final parsed = _parseArtistTitleFromFilename(file.path);
      if (parsed != null) {
        artist = parsed.$1;
        title = parsed.$2;
      }
    }

    final track = Track(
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

    if (persist) {
      database.upsertTrack(track);
    }
    return track;
  }

  Future<void> _collectAudioFiles(Directory root, List<File> out) async {
    if (!root.existsSync()) return;
    final stack = <Directory>[root];
    while (stack.isNotEmpty) {
      final dir = stack.removeLast();
      try {
        await for (final entity in dir.list(followLinks: false)) {
          if (entity is File) {
            if (AudioFileValidator.isPlayableAudioFile(entity)) {
              out.add(entity);
            }
          } else if (entity is Directory) {
            if (!AudioFileValidator.isIgnoredDirectoryName(
              p.basename(entity.path),
            )) {
              stack.add(entity);
            }
          }
        }
      } on FileSystemException {
        // Skip protected or inaccessible directories (e.g., Windows junctions).
      }
    }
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
