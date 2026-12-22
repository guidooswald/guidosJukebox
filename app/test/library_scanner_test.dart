import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:guidos_jukebox/core/models/track.dart';
import 'package:guidos_jukebox/data/jukebox_database.dart';
import 'package:guidos_jukebox/data/library_scanner.dart';
import 'package:path/path.dart' as p;

/// Writes a tiny valid 44-byte WAV header + 256 bytes of silent PCM (>128B playable).
void _writeTinyWav(File file) {
  final dataLen = 256;
  final bd = ByteData(44 + dataLen);
  // RIFF
  bd.setUint8(0, 0x52);
  bd.setUint8(1, 0x49);
  bd.setUint8(2, 0x46);
  bd.setUint8(3, 0x46);
  bd.setUint32(4, 36 + dataLen, Endian.little);
  // WAVE
  bd.setUint8(8, 0x57);
  bd.setUint8(9, 0x41);
  bd.setUint8(10, 0x56);
  bd.setUint8(11, 0x45);
  // fmt 
  bd.setUint8(12, 0x66);
  bd.setUint8(13, 0x6D);
  bd.setUint8(14, 0x74);
  bd.setUint8(15, 0x20);
  bd.setUint32(16, 16, Endian.little);
  bd.setUint16(20, 1, Endian.little); // PCM
  bd.setUint16(22, 1, Endian.little); // mono
  bd.setUint32(24, 8000, Endian.little);
  bd.setUint32(28, 16000, Endian.little);
  bd.setUint16(32, 2, Endian.little);
  bd.setUint16(34, 16, Endian.little);
  // data
  bd.setUint8(36, 0x64);
  bd.setUint8(37, 0x61);
  bd.setUint8(38, 0x74);
  bd.setUint8(39, 0x61);
  bd.setUint32(40, dataLen, Endian.little);
  file.writeAsBytesSync(bd.buffer.asUint8List());
}

void main() {
  test('LibraryScanner scans folders on a background Isolate with progress',
      () async {
    final tempDir = Directory.systemTemp.createTempSync('jukebox_scan_test_');
    final musicDir = Directory(p.join(tempDir.path, 'music'))..createSync();
    final artDir = Directory(p.join(tempDir.path, 'art'))..createSync();
    final db = await JukeboxDatabase.open(p.join(tempDir.path, 'jukebox.db'));

    try {
      _writeTinyWav(File(p.join(musicDir.path, 'Artist A - Song One.wav')));
      _writeTinyWav(File(p.join(musicDir.path, 'Artist B - Song Two.wav')));
      // AppleDouble file must be ignored.
      _writeTinyWav(File(p.join(musicDir.path, '._Song Hidden.wav')));

      final scanner = LibraryScanner(
        database: db,
        artworkDirectory: artDir,
      );

      final progressEvents = <ScanProgress>[];
      final total = await scanner.scanFolders(
        [musicDir.path],
        onProgress: progressEvents.add,
      );

      expect(total, 2);
      expect(db.countTracks(), 2);
      expect(db.getScannedFolders(), [p.normalize(musicDir.path)]);
      expect(progressEvents, isNotEmpty);
      expect(progressEvents.last.totalFiles, 2);
      expect(progressEvents.last.scannedFiles, 2);

      // Rescan skips unchanged files cleanly and retains count.
      final rescanTotal = await scanner.scanFolders([musicDir.path]);
      expect(rescanTotal, 2);

      // Deleting a file on disk causes background scan to prune it.
      File(p.join(musicDir.path, 'Artist B - Song Two.wav')).deleteSync();
      final afterDelete = await scanner.scanFolders([musicDir.path]);
      expect(afterDelete, 1);
    } finally {
      db.close();
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    }
  });

  test(
      'LibraryScanner.purgeUnplayableTracksInBackground removes missing and corrupt files',
      () async {
    final tempDir = Directory.systemTemp.createTempSync('jukebox_purge_test_');
    final musicDir = Directory(p.join(tempDir.path, 'music'))..createSync();
    final artDir = Directory(p.join(tempDir.path, 'art'))..createSync();
    final db = await JukeboxDatabase.open(p.join(tempDir.path, 'jukebox.db'));

    try {
      final goodFile = File(p.join(musicDir.path, 'valid.wav'));
      _writeTinyWav(goodFile);

      final corruptFile = File(p.join(musicDir.path, 'corrupt.mp3'))
        ..writeAsBytesSync(
          Uint8List(512)
            ..setAll(0, [0x00, 0x05, 0x16, 0x07, 0x00, 0x02, 0x00, 0x00]),
        );
      final missingPath = p.join(musicDir.path, 'missing.mp3');

      db.upsertTracks([
        Track(
          id: 'good',
          filePath: goodFile.path,
          title: 'Good',
          artist: 'A',
          album: '',
          genre: '',
          durationMs: 1000,
          addedAtMs: 1,
        ),
        Track(
          id: 'corrupt',
          filePath: corruptFile.path,
          title: 'Corrupt',
          artist: 'B',
          album: '',
          genre: '',
          durationMs: 1000,
          addedAtMs: 2,
        ),
        Track(
          id: 'missing',
          filePath: missingPath,
          title: 'Missing',
          artist: 'C',
          album: '',
          genre: '',
          durationMs: 1000,
          addedAtMs: 3,
        ),
      ]);

      final scanner = LibraryScanner(
        database: db,
        artworkDirectory: artDir,
      );

      final progressCalls = <(int, int)>[];
      final removedIds = await scanner.purgeUnplayableTracksInBackground(
        onProgress: (checked, total) => progressCalls.add((checked, total)),
      );

      expect(removedIds.toSet(), {'corrupt', 'missing'});
      expect(db.countTracks(), 1);
      expect(db.getTrackById('good'), isNotNull);
      expect(db.getTrackById('corrupt'), isNull);
      expect(db.getTrackById('missing'), isNull);
      expect(progressCalls, isNotEmpty);
      expect(progressCalls.last, (3, 3));
    } finally {
      db.close();
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    }
  });
}
