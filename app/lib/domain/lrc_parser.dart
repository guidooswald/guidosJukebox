import '../core/models/lyrics_data.dart';

/// Parses LRC timestamped lyrics (`[mm:ss.xx]` or `[mm:ss.xxx]`) and resolves active lines.
class LrcParser {
  static final RegExp _tagRegex = RegExp(r'\[(\d{1,2}):(\d{2})(?:[.:](\d{1,3}))?\]');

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

    final parsedLines = <LyricLine>[];
    final plainLines = <String>[];

    for (final rawLine in trimmed.split(RegExp(r'\r?\n'))) {
      final matches = _tagRegex.allMatches(rawLine).toList();
      if (matches.isEmpty) {
        // Ignore LRC metadata headers like [ar:...], [ti:...]
        if (!RegExp(r'^\[[a-zA-Z]+:.*\]$').hasMatch(rawLine.trim())) {
          final clean = rawLine.trim();
          if (clean.isNotEmpty) {
            plainLines.add(clean);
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
        parsedLines.add(LyricLine(timeMs: timeMs, text: text.isEmpty ? '♪' : text));
      }
      if (text.isNotEmpty) {
        plainLines.add(text);
      }
    }

    parsedLines.sort((a, b) => a.timeMs.compareTo(b.timeMs));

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
