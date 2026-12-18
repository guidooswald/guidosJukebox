import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:guidos_jukebox/core/models/track.dart';
import 'package:guidos_jukebox/data/audio_file_validator.dart';
import 'package:guidos_jukebox/data/jukebox_database.dart';
import 'package:path/path.dart' as p;

void main() {
  group('AudioFileValidator.isSupportedFilePath', () {
    test('rejects AppleDouble, hidden dotfiles, ignored folders, and non-audio', () {
      expect(
        AudioFileValidator.isSupportedFilePath(
          r'D:\music\PopularNovember\._004. Little Mix - Black Magic.mp3',
        ),
        isFalse,
      );
      expect(
        AudioFileValidator.isSupportedFilePath('/music/.hidden.mp3'),
        isFalse,
      );
      expect(
        AudioFileValidator.isSupportedFilePath('/music/__MACOSX/song.mp3'),
        isFalse,
      );
      expect(
        AudioFileValidator.isSupportedFilePath(r'D:\music\$RECYCLE.BIN\song.flac'),
        isFalse,
      );
      expect(
        AudioFileValidator.isSupportedFilePath('/music/cover.jpg'),
        isFalse,
      );
      expect(
        AudioFileValidator.isSupportedFilePath('/music/notes.txt'),
        isFalse,
      );
      expect(AudioFileValidator.isSupportedFilePath(''), isFalse);
    });

    test('accepts supported audio extensions in normal folders', () {
      for (final ext in [
        '.mp3',
        '.flac',
        '.m4a',
        '.aac',
        '.ogg',
        '.opus',
        '.wav',
      ]) {
        expect(
          AudioFileValidator.isSupportedFilePath('/music/Album/Track$ext'),
          isTrue,
          reason: 'Expected $ext to be accepted',
        );
      }
      expect(
        AudioFileValidator.isSupportedFilePath(
          r'D:\music\PopularNovember\004. Little Mix - Black Magic.mp3',
        ),
        isTrue,
      );
    });
  });

  group('AudioFileValidator.hasValidAudioBytes', () {
    test('rejects AppleDouble, FairPlay M4P, short headers, and random text', () {
      final appleDouble = Uint8List.fromList([
        0x00, 0x05, 0x16, 0x07, 0x00, 0x02, 0x00, 0x00, //
        0x4D, 0x61, 0x63, 0x20, 0x4F, 0x53, 0x20, 0x58,
      ]);
      expect(AudioFileValidator.hasValidAudioBytes(appleDouble, '.mp3'), isFalse);
      expect(AudioFileValidator.hasValidAudioBytes(appleDouble, '.flac'), isFalse);

      final fairPlay = Uint8List.fromList([
        0x00, 0x00, 0x00, 0x20, 0x66, 0x74, 0x79, 0x70, // ftyp
        0x4D, 0x34, 0x50, 0x20, 0x00, 0x00, 0x00, 0x00, // M4P
      ]);
      expect(AudioFileValidator.hasValidAudioBytes(fairPlay, '.m4a'), isFalse);

      final tooShort = Uint8List.fromList([0x49, 0x44, 0x33, 0x03]);
      expect(AudioFileValidator.hasValidAudioBytes(tooShort, '.mp3'), isFalse);

      final garbage = Uint8List.fromList(
        List<int>.filled(32, 0x41), // "AAA..."
      );
      expect(AudioFileValidator.hasValidAudioBytes(garbage, '.mp3'), isFalse);
      expect(AudioFileValidator.hasValidAudioBytes(garbage, '.wav'), isFalse);
    });

    test('accepts valid container signatures across formats', () {
      final id3Mp3 = Uint8List(32)
        ..setAll(0, [0x49, 0x44, 0x33, 0x03, 0x00, 0x00]);
      expect(AudioFileValidator.hasValidAudioBytes(id3Mp3, '.mp3'), isTrue);

      final rawMpegMp3 = Uint8List(32)..setAll(0, [0xFF, 0xFB, 0x90, 0x64]);
      expect(AudioFileValidator.hasValidAudioBytes(rawMpegMp3, '.mp3'), isTrue);

      final paddedMp3 = Uint8List(256)..setAll(120, [0xFF, 0xFB, 0x90, 0x64]);
      expect(AudioFileValidator.hasValidAudioBytes(paddedMp3, '.mp3'), isTrue);

      final flac = Uint8List(32)..setAll(0, [0x66, 0x4C, 0x61, 0x43]);
      expect(AudioFileValidator.hasValidAudioBytes(flac, '.flac'), isTrue);

      final ogg = Uint8List(32)..setAll(0, [0x4F, 0x67, 0x67, 0x53]);
      expect(AudioFileValidator.hasValidAudioBytes(ogg, '.ogg'), isTrue);
      expect(AudioFileValidator.hasValidAudioBytes(ogg, '.opus'), isTrue);

      final wav = Uint8List(32)
        ..setAll(0, [0x52, 0x49, 0x46, 0x46])
        ..setAll(8, [0x57, 0x41, 0x56, 0x45]);
      expect(AudioFileValidator.hasValidAudioBytes(wav, '.wav'), isTrue);

      final m4a = Uint8List(32)
        ..setAll(4, [0x66, 0x74, 0x79, 0x70, 0x4D, 0x34, 0x41, 0x20]);
      expect(AudioFileValidator.hasValidAudioBytes(m4a, '.m4a'), isTrue);

      final adtsAac = Uint8List(32)..setAll(0, [0xFF, 0xF1, 0x50, 0x80]);
      expect(AudioFileValidator.hasValidAudioBytes(adtsAac, '.aac'), isTrue);
    });
  });

  group('AudioFileValidator.isPlayableAudioFile', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('jukebox_validator_test_');
    });

    tearDown(() {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('distinguishes real files from AppleDouble and tiny stubs', () {
      final goodMp3 = File(p.join(tempDir.path, 'Black Magic.mp3'));
      final goodBytes = Uint8List(512)..setAll(0, [0x49, 0x44, 0x33, 0x03]);
      goodMp3.writeAsBytesSync(goodBytes);

      final appleDoubleFile = File(
        p.join(tempDir.path, '._004. Little Mix - Black Magic.mp3'),
      );
      final adBytes = Uint8List(4096)
        ..setAll(0, [0x00, 0x05, 0x16, 0x07, 0x00, 0x02, 0x00, 0x00]);
      appleDoubleFile.writeAsBytesSync(adBytes);

      final spoofedName = File(p.join(tempDir.path, 'real_name_but_junk.mp3'));
      spoofedName.writeAsBytesSync(adBytes);

      final tinyStub = File(p.join(tempDir.path, 'tiny.mp3'));
      tinyStub.writeAsBytesSync(Uint8List(32)..setAll(0, [0x49, 0x44, 0x33]));

      expect(AudioFileValidator.isPlayableAudioFile(goodMp3), isTrue);
      expect(AudioFileValidator.isPlayableAudioFile(appleDoubleFile), isFalse);
      expect(AudioFileValidator.isPlayableAudioFile(spoofedName), isFalse);
      expect(AudioFileValidator.isPlayableAudioFile(tinyStub), isFalse);
    });
  });

  group('JukeboxDatabase.purgeUnplayableTracks', () {
    late Directory tempDir;
    late JukeboxDatabase db;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('jukebox_db_purge_test_');
      db = JukeboxDatabase.inMemory();
    });

    tearDown(() {
      db.close();
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('removes unplayable entries from tracks and FTS index', () {
      final goodFile = File(p.join(tempDir.path, 'Black Magic.mp3'));
      goodFile.writeAsBytesSync(
        Uint8List(512)..setAll(0, [0x49, 0x44, 0x33, 0x03]),
      );

      final badFile = File(
        p.join(tempDir.path, '._004. Little Mix - Black Magic.mp3'),
      );
      badFile.writeAsBytesSync(
        Uint8List(4096)..setAll(0, [0x00, 0x05, 0x16, 0x07]),
      );

      db.upsertTracks([
        Track(
          id: 'good_1',
          filePath: p.normalize(goodFile.path),
          title: 'Black Magic',
          artist: 'Little Mix',
          album: 'Get Weird',
          genre: 'Pop',
          durationMs: 212000,
          addedAtMs: 1,
        ),
        Track(
          id: 'bad_1',
          filePath: p.normalize(badFile.path),
          title: 'Black Magic',
          artist: '._004. Little Mix',
          album: '',
          genre: '',
          durationMs: 0,
          addedAtMs: 2,
        ),
      ]);

      expect(db.countTracks(), 2);
      final removed = db.purgeUnplayableTracks();
      expect(removed, 1);
      expect(db.countTracks(), 1);

      final search = db.searchTracks('Black Magic');
      expect(search.length, 1);
      expect(search.first.id, 'good_1');
    });
  });
}
