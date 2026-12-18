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
