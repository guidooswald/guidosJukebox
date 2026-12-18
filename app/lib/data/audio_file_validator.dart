import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:path/path.dart' as p;

/// Validates audio file paths, directory names, and container magic bytes.
///
/// Centralizes playability checks for `LibraryScanner`, `JukeboxDatabase`,
/// `LanServer`, and `DualDeckOrchestrator` so macOS AppleDouble sidecars
/// (`._*`), hidden junk, DRM-protected files, and corrupted payloads never
/// enter or remain in the library.
class AudioFileValidator {
  AudioFileValidator._();

  static const Set<String> supportedExtensions = {
    '.mp3',
    '.flac',
    '.m4a',
    '.aac',
    '.ogg',
    '.opus',
    '.wav',
  };

  static const Set<String> ignoredDirectoryNames = {
    '__macosx',
    '.trash',
    '.trashes',
    '.spotlight-v100',
    '.fseventsd',
    r'$recycle.bin',
    'system volume information',
  };

  static const int minAudioBytes = 128;

  static bool isIgnoredDirectoryName(String dirName) {
    if (dirName.isEmpty) return false;
    return dirName.startsWith('.') ||
        ignoredDirectoryNames.contains(dirName.toLowerCase());
  }

  static bool isSupportedFilePath(String filePath) {
    if (filePath.trim().isEmpty) return false;

    final normalized = filePath.replaceAll('\\', '/');
    final segments = normalized.split('/');
    final baseName = segments.isNotEmpty ? segments.last : '';
    if (baseName.isEmpty || baseName.startsWith('.')) {
      return false;
    }

    for (var i = 0; i < segments.length - 1; i++) {
      final seg = segments[i].toLowerCase();
      if (ignoredDirectoryNames.contains(seg)) {
        return false;
      }
    }

    final ext = p.extension(baseName).toLowerCase();
    return supportedExtensions.contains(ext);
  }

  static bool hasValidAudioBytes(Uint8List bytes, String ext) {
    if (bytes.length < 16) return false;

    // Reject macOS AppleDouble sidecar files (`00 05 16 07`).
    if (bytes[0] == 0x00 &&
        bytes[1] == 0x05 &&
        bytes[2] == 0x16 &&
        bytes[3] == 0x07) {
      return false;
    }

    final normalizedExt = ext.toLowerCase();
    switch (normalizedExt) {
      case '.mp3':
        if (_isId3(bytes)) return true;
        if (_isValidMpegFrameSync(bytes, 0)) return true;
        if (_isRiffWave(bytes)) return true;
        final limit = math.min(bytes.length - 1, 4096);
        for (var i = 1; i < limit; i++) {
          if (_isValidMpegFrameSync(bytes, i)) {
            return true;
          }
        }
        return false;

      case '.flac':
        final isFlac = bytes[0] == 0x66 &&
            bytes[1] == 0x4C &&
            bytes[2] == 0x61 &&
            bytes[3] == 0x43;
        return isFlac || _isId3(bytes);

      case '.ogg':
      case '.opus':
        return bytes[0] == 0x4F &&
            bytes[1] == 0x67 &&
            bytes[2] == 0x67 &&
            bytes[3] == 0x53;

      case '.wav':
        return _isRiffWave(bytes);

      case '.m4a':
      case '.aac':
        final isFtyp = bytes[4] == 0x66 &&
            bytes[5] == 0x74 &&
            bytes[6] == 0x79 &&
            bytes[7] == 0x70;
        if (isFtyp) {
          // Reject Apple FairPlay DRM brand `M4P ` at bytes 8..11.
          final isFairPlay = bytes[8] == 0x4D &&
              bytes[9] == 0x34 &&
              bytes[10] == 0x50 &&
              bytes[11] == 0x20;
          return !isFairPlay;
        }
        final isAdts = bytes[0] == 0xFF && (bytes[1] & 0xF6) == 0xF0;
        if (isAdts) return true;
        return normalizedExt == '.aac' && _isId3(bytes);

      default:
        return false;
    }
  }

  static bool isPlayableAudioFile(File file) {
    if (!isSupportedFilePath(file.path)) return false;

    RandomAccessFile? raf;
    try {
      if (!file.existsSync()) return false;
      final stat = file.statSync();
      if (stat.type != FileSystemEntityType.file || stat.size < minAudioBytes) {
        return false;
      }

      final ext = p.extension(file.path).toLowerCase();
      raf = file.openSync(mode: FileMode.read);
      final header16 = raf.readSync(16);
      if (hasValidAudioBytes(header16, ext)) {
        return true;
      }

      // Some MP3 files have leading zero padding or garbage before the first frame sync.
      if (ext == '.mp3') {
        raf.setPositionSync(0);
        final chunkSize = math.min(stat.size, 4096);
        final headerChunk = raf.readSync(chunkSize);
        return hasValidAudioBytes(headerChunk, ext);
      }

      return false;
    } catch (_) {
      return false;
    } finally {
      try {
        raf?.closeSync();
      } catch (_) {}
    }
  }

  static bool _isId3(Uint8List b) =>
      b.length >= 3 && b[0] == 0x49 && b[1] == 0x44 && b[2] == 0x33;

  static bool _isRiffWave(Uint8List b) =>
      b.length >= 12 &&
      b[0] == 0x52 &&
      b[1] == 0x49 &&
      b[2] == 0x46 &&
      b[3] == 0x46 &&
      b[8] == 0x57 &&
      b[9] == 0x41 &&
      b[10] == 0x56 &&
      b[11] == 0x45;

  static bool _isValidMpegFrameSync(Uint8List b, int offset) {
    if (offset + 1 >= b.length) return false;
    final b0 = b[offset];
    final b1 = b[offset + 1];
    return b0 == 0xFF &&
        (b1 & 0xE0) == 0xE0 &&
        (b1 & 0x18) != 0x08 &&
        (b1 & 0x06) != 0x00;
  }
}
