import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:path/path.dart' as p;

import '../core/models/track.dart';
import '../data/jukebox_database.dart';

/// A track belonging to a detected duplicate group with quality metadata.
class DuplicateTrackInfo {
  const DuplicateTrackInfo({
    required this.track,
    required this.groupKey,
    required this.isPrimary,
    required this.isManualOverride,
    required this.fileSizeBytes,
    required this.bitrateKbps,
    required this.qualityScore,
  });

  final Track track;
  final String groupKey;
  final bool isPrimary;
  final bool isManualOverride;
  final int fileSizeBytes;
  final int bitrateKbps;
  final double qualityScore;
}

/// A group of duplicate tracks sharing the same normalized recording key.
class DuplicateGroup {
  const DuplicateGroup({
    required this.groupKey,
    required this.tracks,
  });

  final String groupKey;

  /// Ordered with the primary (active) version first, followed by alternates.
  final List<DuplicateTrackInfo> tracks;

  DuplicateTrackInfo get primary =>
      tracks.firstWhere((t) => t.isPrimary, orElse: () => tracks.first);
}

/// Progress snapshot emitted during a background duplicate scan.
class DuplicateScanProgress {
  const DuplicateScanProgress({
    required this.scannedTracks,
    required this.totalCandidates,
    required this.duplicateGroups,
  });

  final int scannedTracks;
  final int totalCandidates;
  final int duplicateGroups;
}

/// Summary returned when a duplicate scan completes.
class DuplicateScanResult {
  const DuplicateScanResult({
    required this.groupsFound,
    required this.duplicateFiles,
  });

  final int groupsFound;
  final int duplicateFiles;
}

/// Lightweight track projection passed to the duplicate-scan worker isolate.
typedef TrackDuplicateStub = ({
  String id,
  String title,
  String artist,
  String filePath,
  int durationMs,
  int fileMtimeMs,
  bool hasEmbeddedLyrics,
  bool hasArtwork,
});

/// Row tuple persisted into `track_duplicates`.
typedef DuplicateEntryRecord = ({
  String trackId,
  String groupKey,
  bool isPrimary,
  bool isManualOverride,
  int fileSizeBytes,
  int bitrateKbps,
  double qualityScore,
});

class _DuplicateWorkerRequest {
  const _DuplicateWorkerRequest({
    required this.sendPort,
    required this.groups,
    required this.manualOverrides,
  });

  final SendPort sendPort;
  final Map<String, List<TrackDuplicateStub>> groups;
  final Map<String, String> manualOverrides;
}

typedef _GetCurrentThreadNative = IntPtr Function();
typedef _GetCurrentThreadDart = int Function();
typedef _SetThreadPriorityNative = Int32 Function(
  IntPtr hThread,
  Int32 nPriority,
);
typedef _SetThreadPriorityDart = int Function(int hThread, int nPriority);

void _lowerWorkerPriorityOnWindows() {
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
    setThreadPriority(getCurrentThread(), -1); // THREAD_PRIORITY_BELOW_NORMAL
  } catch (_) {
    // Best-effort OS priority hint.
  }
}

Future<void> _duplicateWorkerEntry(_DuplicateWorkerRequest req) async {
  _lowerWorkerPriorityOnWindows();

  final totalCandidates = req.groups.values.fold<int>(
    0,
    (sum, list) => sum + list.length,
  );
  final groupCount = req.groups.length;
  final entries = <DuplicateEntryRecord>[];
  var scanned = 0;

  for (final mapEntry in req.groups.entries) {
    final groupKey = mapEntry.key;
    final stubs = mapEntry.value;
    if (stubs.length < 2) continue;

    final inspected = <({
      TrackDuplicateStub stub,
      int fileSizeBytes,
      int bitrateKbps,
      double qualityScore,
    })>[];

    for (final stub in stubs) {
      var fileSize = 0;
      var bitrateKbps = 0;
      final file = File(stub.filePath);
      try {
        if (file.existsSync()) {
          fileSize = file.lengthSync();
          try {
            final meta = readMetadata(file, getImage: false);
            final rawBitrate = meta.bitrate;
            if (rawBitrate != null && rawBitrate > 0) {
              bitrateKbps =
                  rawBitrate >= 10000 ? (rawBitrate / 1000).round() : rawBitrate;
            }
          } catch (_) {
            // Keep size-based quality estimate when tag parsing fails.
          }
        }
      } catch (_) {
        // Unreadable or unavailable file keeps 0 size/bitrate.
      }

      final score = DuplicateFinder.computeQualityScore(
        filePath: stub.filePath,
        fileSizeBytes: fileSize,
        bitrateKbps: bitrateKbps,
        durationMs: stub.durationMs,
      );
      inspected.add((
        stub: stub,
        fileSizeBytes: fileSize,
        bitrateKbps: bitrateKbps,
        qualityScore: score,
      ));

      scanned++;
      if (scanned % 25 == 0) {
        req.sendPort.send({
          'type': 'progress',
          'scanned': scanned,
          'total': totalCandidates,
          'groups': groupCount,
        });
        await Future<void>.delayed(const Duration(milliseconds: 4));
      }
    }

    inspected.sort((a, b) => DuplicateFinder.compareStubQuality(
          qualityScoreA: a.qualityScore,
          fileSizeA: a.fileSizeBytes,
          bitrateKbpsA: a.bitrateKbps,
          hasLyricsA: a.stub.hasEmbeddedLyrics,
          hasArtworkA: a.stub.hasArtwork,
          mtimeMsA: a.stub.fileMtimeMs,
          filePathA: a.stub.filePath,
          qualityScoreB: b.qualityScore,
          fileSizeB: b.fileSizeBytes,
          bitrateKbpsB: b.bitrateKbps,
          hasLyricsB: b.stub.hasEmbeddedLyrics,
          hasArtworkB: b.stub.hasArtwork,
          mtimeMsB: b.stub.fileMtimeMs,
          filePathB: b.stub.filePath,
        ));

    final overrideTrackId = req.manualOverrides[groupKey];
    final hasValidOverride = overrideTrackId != null &&
        inspected.any((item) => item.stub.id == overrideTrackId);
    final primaryId = hasValidOverride ? overrideTrackId : inspected.first.stub.id;

    for (final item in inspected) {
      entries.add((
        trackId: item.stub.id,
        groupKey: groupKey,
        isPrimary: item.stub.id == primaryId,
        isManualOverride: hasValidOverride,
        fileSizeBytes: item.fileSizeBytes,
        bitrateKbps: item.bitrateKbps,
        qualityScore: item.qualityScore,
      ));
    }
  }

  req.sendPort.send({
    'type': 'done',
    'entries': entries,
    'scanned': scanned,
    'total': totalCandidates,
    'groups': groupCount,
  });
}

/// Identifies duplicate recordings across the library and ranks copies by audio quality & file size.
class DuplicateFinder {
  static const Map<String, String> _diacriticMap = {
    'á': 'a',
    'à': 'a',
    'â': 'a',
    'ä': 'a',
    'ã': 'a',
    'å': 'a',
    'ā': 'a',
    'ă': 'a',
    'ą': 'a',
    'æ': 'ae',
    'ç': 'c',
    'ć': 'c',
    'č': 'c',
    'ď': 'd',
    'đ': 'd',
    'é': 'e',
    'è': 'e',
    'ê': 'e',
    'ë': 'e',
    'ē': 'e',
    'ė': 'e',
    'ę': 'e',
    'ě': 'e',
    'í': 'i',
    'ì': 'i',
    'î': 'i',
    'ï': 'i',
    'ī': 'i',
    'į': 'i',
    'ł': 'l',
    'ñ': 'n',
    'ń': 'n',
    'ň': 'n',
    'ó': 'o',
    'ò': 'o',
    'ô': 'o',
    'ö': 'o',
    'õ': 'o',
    'ø': 'o',
    'ō': 'o',
    'ő': 'o',
    'œ': 'oe',
    'ř': 'r',
    'ś': 's',
    'š': 's',
    'ş': 's',
    'ß': 'ss',
    'ť': 't',
    'ú': 'u',
    'ù': 'u',
    'û': 'u',
    'ü': 'u',
    'ū': 'u',
    'ů': 'u',
    'ű': 'u',
    'ý': 'y',
    'ÿ': 'y',
    'ź': 'z',
    'ż': 'z',
    'ž': 'z',
  };

  static const List<String> _distinctVariantMarkers = [
    'club mix',
    'instrumental',
    'unplugged',
    'acoustic',
    'extended',
    'karaoke',
    'remix',
    'live',
    'demo',
    'dub',
  ];

  static const Set<String> _losslessExtensions = {
    '.flac',
    '.wav',
    '.aiff',
    '.aif',
    '.alac',
  };

  static const Set<String> _efficientLossyExtensions = {
    '.opus',
    '.m4a',
    '.aac',
    '.ogg',
  };

  static String _foldDiacritics(String input) {
    final lower = input.toLowerCase();
    final buf = StringBuffer();
    for (var i = 0; i < lower.length; i++) {
      final ch = lower[i];
      buf.write(_diacriticMap[ch] ?? ch);
    }
    return buf.toString();
  }

  static String _normalizePlain(String input) {
    return _foldDiacritics(input)
        .replaceAll(RegExp(r'\([^)]*\)'), ' ')
        .replaceAll(RegExp(r'\[[^\]]*\]'), ' ')
        .replaceAll(RegExp(r'[&+]'), ' and ')
        .replaceAll(RegExp(r'[^a-z0-9\s]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  static List<String> _extractVariantMarkers(String rawTitle) {
    final folded = _foldDiacritics(rawTitle);
    final found = <String>[];
    for (final marker in _distinctVariantMarkers) {
      final pattern = RegExp('(^|[^a-z0-9])${RegExp.escape(marker)}([^a-z0-9]|\$)');
      if (pattern.hasMatch(folded)) {
        found.add(marker);
      }
    }
    found.sort();
    return found;
  }

  /// Computes a canonical duplicate key combining normalized artist, title, and
  /// distinct recording variants (e.g., `live`, `remix`, `acoustic`).
  /// Returns `''` when artist or title is missing/unknown.
  static String computeDuplicateKey({
    required String title,
    required String artist,
  }) {
    var cleanArtist = artist.trim();
    if (cleanArtist.toLowerCase() == 'unknown artist') {
      cleanArtist = '';
    }
    var cleanTitle = title
        .trim()
        .replaceFirst(RegExp(r'^\s*\d{1,3}\s*[\.\-_]+\s*'), '')
        .trim();

    final variants = _extractVariantMarkers(cleanTitle);

    final coreTitle = cleanTitle
        .replaceAll(RegExp(r'\([^)]*\)'), ' ')
        .replaceAll(RegExp(r'\[[^\]]*\]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

    final dashMatch = RegExp(r'^(.+?)\s+[-–—]\s+(.+)$').firstMatch(coreTitle);
    if (dashMatch != null) {
      final left = dashMatch.group(1)!.trim();
      final right = dashMatch.group(2)!.trim();
      if (left.isNotEmpty && right.isNotEmpty) {
        final normLeft = _normalizePlain(left);
        final normArtistSoFar = _normalizePlain(cleanArtist);
        if (cleanArtist.isEmpty) {
          cleanArtist = left;
          cleanTitle = right;
        } else if (normLeft.isNotEmpty &&
            normArtistSoFar.isNotEmpty &&
            (normLeft == normArtistSoFar ||
                normLeft.contains(normArtistSoFar) ||
                normArtistSoFar.contains(normLeft))) {
          cleanTitle = right;
        }
      }
    }

    cleanArtist = cleanArtist
        .replaceAll(
          RegExp(r'\s+(feat\.?|ft\.?|featuring)\s+.*$', caseSensitive: false),
          '',
        )
        .trim();

    final normArtist = _normalizePlain(cleanArtist);
    final normTitle = _normalizePlain(cleanTitle);
    if (normArtist.isEmpty || normTitle.isEmpty) {
      return '';
    }
    return variants.isEmpty
        ? '$normArtist::$normTitle'
        : '$normArtist::$normTitle|${variants.join(',')}';
  }

  /// Scores audio quality so lossless > higher bitrate / better codec > larger file size.
  static double computeQualityScore({
    required String filePath,
    required int fileSizeBytes,
    required int bitrateKbps,
    required int durationMs,
  }) {
    final ext = p.extension(filePath).toLowerCase();
    final effectiveBitrate = bitrateKbps > 0
        ? bitrateKbps.toDouble()
        : (durationMs > 0 && fileSizeBytes > 0
            ? (fileSizeBytes * 8.0) / durationMs
            : 0.0);

    if (_losslessExtensions.contains(ext)) {
      return 100000.0 + effectiveBitrate * 10.0 + fileSizeBytes / 100000.0;
    }
    final codecMult = _efficientLossyExtensions.contains(ext) ? 1.15 : 1.0;
    return effectiveBitrate * codecMult * 10.0 + fileSizeBytes / 500000.0;
  }

  /// Descending comparator placing the best-quality / largest copy first.
  static int compareTrackQuality(DuplicateTrackInfo a, DuplicateTrackInfo b) {
    return compareStubQuality(
      qualityScoreA: a.qualityScore,
      fileSizeA: a.fileSizeBytes,
      bitrateKbpsA: a.bitrateKbps,
      hasLyricsA: a.track.hasEmbeddedLyrics,
      hasArtworkA: a.track.artworkPath != null && a.track.artworkPath!.isNotEmpty,
      mtimeMsA: a.track.fileMtimeMs,
      filePathA: a.track.filePath,
      qualityScoreB: b.qualityScore,
      fileSizeB: b.fileSizeBytes,
      bitrateKbpsB: b.bitrateKbps,
      hasLyricsB: b.track.hasEmbeddedLyrics,
      hasArtworkB: b.track.artworkPath != null && b.track.artworkPath!.isNotEmpty,
      mtimeMsB: b.track.fileMtimeMs,
      filePathB: b.track.filePath,
    );
  }

  /// Descending field-level comparator shared by worker isolate and unit tests.
  static int compareStubQuality({
    required double qualityScoreA,
    required int fileSizeA,
    required int bitrateKbpsA,
    required bool hasLyricsA,
    required bool hasArtworkA,
    required int mtimeMsA,
    required String filePathA,
    required double qualityScoreB,
    required int fileSizeB,
    required int bitrateKbpsB,
    required bool hasLyricsB,
    required bool hasArtworkB,
    required int mtimeMsB,
    required String filePathB,
  }) {
    if ((qualityScoreA - qualityScoreB).abs() > 15.0) {
      return qualityScoreB.compareTo(qualityScoreA);
    }
    if (fileSizeA != fileSizeB) {
      return fileSizeB.compareTo(fileSizeA);
    }
    if (bitrateKbpsA != bitrateKbpsB) {
      return bitrateKbpsB.compareTo(bitrateKbpsA);
    }
    final richA = (hasLyricsA ? 1 : 0) + (hasArtworkA ? 1 : 0);
    final richB = (hasLyricsB ? 1 : 0) + (hasArtworkB ? 1 : 0);
    if (richA != richB) {
      return richB.compareTo(richA);
    }
    if (mtimeMsA != mtimeMsB) {
      return mtimeMsB.compareTo(mtimeMsA);
    }
    return filePathA.compareTo(filePathB);
  }

  /// Scans all tracks in [database] for duplicate groups, inspects file sizes & bitrates
  /// only for candidate duplicates in a below-normal background isolate, and persists results.
  static Future<DuplicateScanResult> scanAndPersist(
    JukeboxDatabase database, {
    void Function(DuplicateScanProgress progress)? onProgress,
  }) async {
    final stubs = database.getAllTrackStubsForDuplicates();
    final buckets = <String, List<TrackDuplicateStub>>{};
    for (final stub in stubs) {
      final key = computeDuplicateKey(title: stub.title, artist: stub.artist);
      if (key.isEmpty) continue;
      buckets.putIfAbsent(key, () => <TrackDuplicateStub>[]).add(stub);
    }

    final duplicateGroups = <String, List<TrackDuplicateStub>>{};
    for (final entry in buckets.entries) {
      if (entry.value.length >= 2) {
        duplicateGroups[entry.key] = entry.value;
      }
    }

    if (duplicateGroups.isEmpty) {
      database.replaceDuplicateEntries(const []);
      onProgress?.call(
        const DuplicateScanProgress(
          scannedTracks: 0,
          totalCandidates: 0,
          duplicateGroups: 0,
        ),
      );
      return const DuplicateScanResult(groupsFound: 0, duplicateFiles: 0);
    }

    final manualOverrides = database.getManualDuplicateOverrides();
    final receivePort = ReceivePort();
    final completer = Completer<DuplicateScanResult>();

    final sub = receivePort.listen((message) {
      if (message is! Map) return;
      final type = message['type'] as String?;
      if (type == 'progress') {
        onProgress?.call(
          DuplicateScanProgress(
            scannedTracks: message['scanned'] as int,
            totalCandidates: message['total'] as int,
            duplicateGroups: message['groups'] as int,
          ),
        );
      } else if (type == 'done') {
        final rawEntries = message['entries'] as List<dynamic>;
        final entries = rawEntries.cast<DuplicateEntryRecord>();
        database.replaceDuplicateEntries(entries);
        final groupsFound = message['groups'] as int;
        final duplicateFiles = entries.length - groupsFound;
        onProgress?.call(
          DuplicateScanProgress(
            scannedTracks: message['scanned'] as int,
            totalCandidates: message['total'] as int,
            duplicateGroups: groupsFound,
          ),
        );
        if (!completer.isCompleted) {
          completer.complete(
            DuplicateScanResult(
              groupsFound: groupsFound,
              duplicateFiles: duplicateFiles < 0 ? 0 : duplicateFiles,
            ),
          );
        }
      }
    });

    final errorPort = ReceivePort();
    final errorSub = errorPort.listen((err) {
      if (!completer.isCompleted) {
        completer.completeError(
          StateError('Duplicate scan isolate failed: $err'),
        );
      }
    });

    try {
      await Isolate.spawn(
        _duplicateWorkerEntry,
        _DuplicateWorkerRequest(
          sendPort: receivePort.sendPort,
          groups: duplicateGroups,
          manualOverrides: manualOverrides,
        ),
        onError: errorPort.sendPort,
      );
      return await completer.future;
    } finally {
      await sub.cancel();
      await errorSub.cancel();
      receivePort.close();
      errorPort.close();
    }
  }
}
