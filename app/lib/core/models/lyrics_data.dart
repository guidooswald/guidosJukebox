/// A single timestamped line in synced LRC lyrics.
class LyricLine {
  const LyricLine({
    required this.timeMs,
    required this.text,
  });

  final int timeMs;
  final String text;

  Map<String, Object?> toJson() => {
        'timeMs': timeMs,
        'text': text,
      };
}

/// Source from which lyrics were resolved.
enum LyricsSource {
  embedded,
  localLrc,
  lrclib,
  none,
}

/// Resolved lyrics payload for a track.
class LyricsData {
  const LyricsData({
    required this.trackId,
    required this.source,
    required this.isSynced,
    required this.lines,
    required this.plainText,
  });

  const LyricsData.empty(this.trackId)
      : source = LyricsSource.none,
        isSynced = false,
        lines = const [],
        plainText = '';

  final String trackId;
  final LyricsSource source;
  final bool isSynced;
  final List<LyricLine> lines;
  final String plainText;

  bool get hasLyrics => lines.isNotEmpty || plainText.trim().isNotEmpty;

  /// Number of non-empty lyric lines (synced lines when available, else plain lines).
  int get lineCount {
    if (isSynced && lines.isNotEmpty) {
      return lines.where((l) => l.text.trim().isNotEmpty).length;
    }
    return plainText
        .split(RegExp(r'\r?\n'))
        .where((l) => l.trim().isNotEmpty)
        .length;
  }

  /// Hides embedded lyrics with fewer than 5 lines from Stage View so short tags/credits
  /// don't clutter the TV/stage display.
  bool get showInStageView {
    if (!hasLyrics) return false;
    if (source == LyricsSource.embedded && lineCount < 5) return false;
    return true;
  }

  String get sourceLabel => switch (source) {
        LyricsSource.embedded => isSynced ? 'Embedded (Synced)' : 'Embedded',
        LyricsSource.localLrc => isSynced ? 'Local .lrc (Synced)' : 'Local file',
        LyricsSource.lrclib =>
          isSynced ? 'Online • LRCLIB (Synced)' : 'Online • LRCLIB',
        LyricsSource.none => 'No lyrics found',
      };

  Map<String, Object?> toJson() => {
        'trackId': trackId,
        'source': source.name,
        'isSynced': isSynced,
        'lines': lines.map((l) => l.toJson()).toList(),
        'plainText': plainText,
      };
}
