import 'dart:io';

import 'package:flutter/services.dart';

/// Native Windows borderless window controls & safe external URL launcher.
class WindowControls {
  static const MethodChannel _channel = MethodChannel('guidos_jukebox/window');

  static bool get isSupported => Platform.isWindows;

  static Future<void> startDrag() async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<void>('startDrag');
    } catch (_) {}
  }

  static Future<void> minimize() async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<void>('minimize');
    } catch (_) {}
  }

  static Future<bool> toggleMaximize() async {
    if (!isSupported) return false;
    try {
      final res = await _channel.invokeMethod<bool>('toggleMaximize');
      return res ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> isMaximized() async {
    if (!isSupported) return false;
    try {
      final res = await _channel.invokeMethod<bool>('isMaximized');
      return res ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> close() async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<void>('close');
    } catch (_) {}
  }

  /// Prevents Windows from sleeping or turning off the display while music plays.
  static Future<void> setKeepAwake(bool enabled) async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<bool>('setKeepAwake', enabled);
    } catch (_) {}
  }

  static Future<void> openUrl(String url) async {
    if (isSupported) {
      try {
        await _channel.invokeMethod<void>('openUrl', url);
      } catch (_) {}
    }
  }

  static Future<bool> copyImageToClipboard({
    required Uint8List rgba,
    required int width,
    required int height,
  }) async {
    if (!isSupported) return false;
    try {
      final res = await _channel.invokeMethod<bool>('copyImageToClipboard', {
        'width': width,
        'height': height,
        'rgba': rgba,
      });
      return res ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<double?> getSystemCpuUsage() async {
    if (!isSupported) return null;
    try {
      final res = await _channel.invokeMethod<double>('getSystemCpuUsage');
      if (res == null || res.isNaN) return null;
      return res.clamp(0.0, 1.0);
    } catch (_) {
      return null;
    }
  }

  /// Opens the platform file manager with [filePath] selected when supported.
  static Future<bool> revealInExplorer(String filePath) async {
    try {
      if (Platform.isWindows) {
        final res = await _channel.invokeMethod<bool>(
          'revealInExplorer',
          filePath,
        );
        return res ?? false;
      }
      if (Platform.isMacOS) {
        final result = await Process.run('open', ['-R', filePath]);
        return result.exitCode == 0;
      }
      if (Platform.isLinux) {
        final result = await Process.run(
          'xdg-open',
          [File(filePath).parent.path],
        );
        return result.exitCode == 0;
      }
    } catch (_) {}
    return false;
  }
}
