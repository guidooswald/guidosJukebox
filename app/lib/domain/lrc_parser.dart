import 'dart:math' as math;

import '../core/models/lyrics_data.dart';

/// Parses LRC timestamped lyrics (`[mm:ss.xx]` or `[mm:ss.xxx]`), handles `[offset:...]` tags, and resolves active lines.
class LrcParser {
  static final RegExp _tagRegex =
      RegExp(r'\[(\d{1,2}):(\d{2})(?:[.:](\d{1,3}))?\]');
  static final RegExp _offsetRegex =
      RegExp(r'^\[offset:\s*([+-]?\d+)\s*\]$', caseSensitive: false);

  /// Parses raw [rawContent] into a [LyricsData] model.
  static LyricsData parse({
    required String trackId,
    required LyricsSource source,
    required String rawContent,
  }) {
    final trimmed = rawContent.trim();
    if (trimmed.isEmpty) {
      return LyricsData.empty(trackId);
    }

    var offsetMs = 0;
    final rawEntries = <(int, String)>[];
    final plainLines = <String>[];

    for (final rawLine in trimmed.split(RegExp(r'\r?\n'))) {
      final lineTrimmed = rawLine.trim();
      final offsetMatch = _offsetRegex.firstMatch(lineTrimmed);
      if (offsetMatch != null) {
        offsetMs = int.tryParse(offsetMatch.group(1) ?? '0') ?? 0;
        continue;
      }

      final matches = _tagRegex.allMatches(rawLine).toList();
      if (matches.isEmpty) {
        // Ignore LRC metadata headers like [ar:...], [ti:...]
        if (!RegExp(r'^\[[a-zA-Z]+:.*\]$').hasMatch(lineTrimmed)) {
          if (lineTrimmed.isNotEmpty) {
            plainLines.add(lineTrimmed);
          }
        }
        continue;
      }

      final text = rawLine.replaceAll(_tagRegex, '').trim();
      for (final match in matches) {
        final mins = int.parse(match.group(1)!);
        final secs = int.parse(match.group(2)!);
        final fracStr = match.group(3) ?? '0';
        final millis = switch (fracStr.length) {
          1 => int.parse(fracStr) * 100,
          2 => int.parse(fracStr) * 10,
          _ => int.parse(fracStr.substring(0, 3)),
        };
        final timeMs = (mins * 60 + secs) * 1000 + millis;
        rawEntries.add((timeMs, text.isEmpty ? '♪' : text));
      }
      if (text.isNotEmpty) {
        plainLines.add(text);
      }
    }

    // Standard LRC offset spec: positive [offset:+ms] shifts lyrics earlier.
    final sortedLines = rawEntries
        .map(
          (e) => LyricLine(
            timeMs: math.max(0, e.$1 - offsetMs),
            text: e.$2,
          ),
        )
        .toList()
      ..sort((a, b) => a.timeMs.compareTo(b.timeMs));

    // Drop filler '♪' tags appearing immediately (< 500ms) after the previous line
    // so blank LRC timestamps never trigger rapid double-jumps.
    final parsedLines = <LyricLine>[];
    for (final line in sortedLines) {
      if (line.text == '♪' &&
          parsedLines.isNotEmpty &&
          line.timeMs - parsedLines.last.timeMs < 500) {
        continue;
      }
      parsedLines.add(line);
    }

    if (parsedLines.isNotEmpty) {
      return LyricsData(
        trackId: trackId,
        source: source,
        isSynced: true,
        lines: parsedLines,
        plainText: plainLines.join('\n'),
      );
    }

    return LyricsData(
      trackId: trackId,
      source: source,
      isSynced: false,
      lines: const [],
      plainText: plainLines.join('\n'),
    );
  }

  /// Returns `false` when synced LRC timestamps overshoot track duration or
  /// cluster unnaturally tightly (causing rapid out-of-sync jumps).
  static bool isTimingSane(
    List<LyricLine> lines, {
    int? trackDurationMs,
  }) {
    if (lines.isEmpty) return false;
    if (trackDurationMs != null &&
        trackDurationMs > 0 &&
        lines.last.timeMs > trackDurationMs + 5000) {
      return false;
    }

    final textLines = lines.where((l) => l.text.trim() != '♪').toList();
    if (textLines.length >= 4) {
      var tightGaps = 0;
      for (var i = 1; i < textLines.length; i++) {
        if (textLines[i].timeMs - textLines[i - 1].timeMs < 350) {
          tightGaps++;
        }
      }
      if (tightGaps >= 3 && (tightGaps / (textLines.length - 1)) > 0.15) {
        return false;
      }
    }
    return true;
  }

  /// Finds the active synced lyric index for [positionMs], or `-1` before the first line.
  static int activeLineIndex(List<LyricLine> lines, int positionMs) {
    if (lines.isEmpty) return -1;
    var low = 0;
    var high = lines.length - 1;
    var result = -1;

    while (low <= high) {
      final mid = (low + high) >> 1;
      if (lines[mid].timeMs <= positionMs) {
        result = mid;
        low = mid + 1;
      } else {
        high = mid - 1;
      }
    }
    return result;
  }
}
