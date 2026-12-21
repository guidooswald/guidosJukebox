import 'package:flutter_test/flutter_test.dart';
import 'package:guidos_jukebox/core/models/lyrics_data.dart';
import 'package:guidos_jukebox/domain/lrc_parser.dart';

void main() {
  group('LrcParser', () {
    test('parses synced timestamps, multi-tags, and resolves active line', () {
      const raw = '''
[ar:Daft Punk]
[ti:Something About Us]
[00:12.50]It might not be the right time
[00:16.00][01:02.25]I might not be the right one
[00:20.100]But there's something about us
''';
      final data = LrcParser.parse(
        trackId: 't1',
        source: LyricsSource.localLrc,
        rawContent: raw,
      );

      expect(data.isSynced, isTrue);
      expect(data.lines.length, 4);
      expect(data.lines[0].timeMs, 12500);
      expect(data.lines[1].timeMs, 16000);
      expect(data.lines[2].timeMs, 20100);
      expect(data.lines[3].timeMs, 62250);

      expect(LrcParser.activeLineIndex(data.lines, 10000), -1);
      expect(LrcParser.activeLineIndex(data.lines, 16000), 1);
      expect(LrcParser.activeLineIndex(data.lines, 65000), 3);
    });

    test('applies standard [offset:+/-ms] metadata tags', () {
      const raw = '''
[offset:500]
[00:10.00]Line shifted earlier
''';
      final data = LrcParser.parse(
        trackId: 't3',
        source: LyricsSource.lrclib,
        rawContent: raw,
      );
      expect(data.isSynced, isTrue);
      expect(data.lines.single.timeMs, 9500);
    });

    test('falls back cleanly to plain lyrics when no timestamps exist', () {
      final data = LrcParser.parse(
        trackId: 't2',
        source: LyricsSource.embedded,
        rawContent: 'Line one\nLine two',
      );
      expect(data.isSynced, isFalse);
      expect(data.hasLyrics, isTrue);
      expect(data.plainText, 'Line one\nLine two');
    });

    test('isTimingSane rejects rapid bursts and duration overshoot', () {
      const normalLines = [
        LyricLine(timeMs: 4000, text: 'Line one'),
        LyricLine(timeMs: 8000, text: 'Line two'),
        LyricLine(timeMs: 12000, text: 'Line three'),
        LyricLine(timeMs: 16000, text: 'Line four'),
      ];
      expect(LrcParser.isTimingSane(normalLines, trackDurationMs: 20000), isTrue);
      expect(LrcParser.isTimingSane(normalLines, trackDurationMs: 8000), isFalse);

      const burstLines = [
        LyricLine(timeMs: 1000, text: 'Fast 1'),
        LyricLine(timeMs: 1100, text: 'Fast 2'),
        LyricLine(timeMs: 1200, text: 'Fast 3'),
        LyricLine(timeMs: 1300, text: 'Fast 4'),
        LyricLine(timeMs: 1400, text: 'Fast 5'),
      ];
      expect(LrcParser.isTimingSane(burstLines, trackDurationMs: 60000), isFalse);
    });

    test('showInStageView hides embedded lyrics with fewer than 5 non-empty lines', () {
      const shortEmbedded = LyricsData(
        trackId: 'e1',
        source: LyricsSource.embedded,
        isSynced: false,
        lines: [],
        plainText: 'Line 1\n\nLine 2\nLine 3\nLine 4',
      );
      expect(shortEmbedded.lineCount, 4);
      expect(shortEmbedded.showInStageView, isFalse);

      const fullEmbedded = LyricsData(
        trackId: 'e2',
        source: LyricsSource.embedded,
        isSynced: false,
        lines: [],
        plainText: 'Line 1\nLine 2\nLine 3\nLine 4\nLine 5',
      );
      expect(fullEmbedded.lineCount, 5);
      expect(fullEmbedded.showInStageView, isTrue);

      const shortOnline = LyricsData(
        trackId: 'o1',
        source: LyricsSource.lrclib,
        isSynced: true,
        lines: [
          LyricLine(timeMs: 1000, text: 'Online line 1'),
          LyricLine(timeMs: 4000, text: 'Online line 2'),
        ],
        plainText: '',
      );
      expect(shortOnline.showInStageView, isTrue);
    });
  });
}
