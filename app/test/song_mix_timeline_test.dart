import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:guidos_jukebox/audio/blendover_curve.dart';
import 'package:guidos_jukebox/audio/silence_detector.dart';
import 'package:guidos_jukebox/core/models/track.dart';
import 'package:guidos_jukebox/core/models/track_analysis.dart';
import 'package:guidos_jukebox/ui/core/jukebox_themes.dart';
import 'package:guidos_jukebox/ui/widgets/song_mix_timeline.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('SongMixTimeline starts at 5.0m, zooms on scroll, and resets',
      (tester) async {
    final posNotifier = ValueNotifier<int>(30000);
    final blendNotifier = ValueNotifier<double>(0.0);
    addTearDown(posNotifier.dispose);
    addTearDown(blendNotifier.dispose);

    final track = Track(
      id: 't1',
      filePath: 'C:/music/t1.mp3',
      title: 'Test Track',
      artist: 'Artist',
      album: 'Album',
      genre: 'Electronic',
      durationMs: 240000,
      addedAtMs: 1,
    );
    final analysis = TrackAnalysis(
      trackId: 't1',
      fileMtimeMs: 1,
      durationMs: 240000,
      bpm: 120,
      beatStartMs: 4000,
      beatEndMs: 230000,
      bassBins: Uint8List.fromList(List<int>.filled(100, 180)),
      vocalBins: Uint8List.fromList(List<int>.filled(100, 120)),
      instrumentBins: Uint8List.fromList(List<int>.filled(100, 90)),
      beatTimesMs: const [],
    );

    final prevTrack = Track(
      id: 't0',
      filePath: 'C:/music/t0.mp3',
      title: 'Previous Track',
      artist: 'Prev Artist',
      album: 'Album',
      genre: 'Electronic',
      durationMs: 200000,
      addedAtMs: 0,
    );
    final nextTrack = Track(
      id: 't2',
      filePath: 'C:/music/t2.mp3',
      title: 'Next Track',
      artist: 'Next Artist',
      album: 'Album',
      genre: 'Electronic',
      durationMs: 210000,
      addedAtMs: 2,
    );

    var schemeTaps = 0;
    int? lastSeekMs;

    await tester.pumpWidget(
      MaterialApp(
        theme: JukeboxThemes.buildThemeData(JukeboxThemes.byId('obsidian')),
        home: Scaffold(
          body: SizedBox(
            width: 800,
            height: 120,
            child: SongMixTimeline(
              positionListenable: posNotifier,
              blendProgressListenable: blendNotifier,
              currentTrack: track,
              previousTrack: prevTrack,
              nextTrack: nextTrack,
              currentAnalysis: analysis,
              previousAnalysis: TrackAnalysis(
                trackId: 't0',
                fileMtimeMs: 1,
                durationMs: 200000,
                bpm: 120,
                beatStartMs: 2000,
                beatEndMs: 194000,
                bassBins: Uint8List.fromList(List<int>.filled(80, 160)),
                vocalBins: Uint8List.fromList(List<int>.filled(80, 110)),
                instrumentBins: Uint8List.fromList(List<int>.filled(80, 80)),
                beatTimesMs: const [],
              ),
              nextAnalysis: TrackAnalysis(
                trackId: 't2',
                fileMtimeMs: 1,
                durationMs: 210000,
                bpm: 124,
                beatStartMs: 5000,
                beatEndMs: 205000,
                bassBins: Uint8List.fromList(List<int>.filled(80, 190)),
                vocalBins: Uint8List.fromList(List<int>.filled(80, 130)),
                instrumentBins: Uint8List.fromList(List<int>.filled(80, 100)),
                beatTimesMs: const [],
              ),
              previousEndedAtPosMs: 200000,
              previousEndOffsetInCurrentMs: 8000,
              previousBlendDurationMs: 8000,
              onTapColorScheme: () => schemeTaps++,
              blendoverPlan: const BlendoverPlan(
                triggerPositionMs: 234000,
                blendDurationMs: 6000,
                isBeatAware: true,
                outgoingBeatEndMs: 230000,
                summary: 'Beat-Safe 6.0s',
              ),
              durationMs: 240000,
              isPlaying: false,
              isBlending: false,
              onSeek: (ms) => lastSeekMs = ms,
            ),
          ),
        ),
      ),
    );

    // Starts at 5.0m window.
    expect(find.text('5.0m'), findsOneWidget);

    final center = tester.getCenter(find.byType(SongMixTimeline));
    // Left-clicking the waveform seeks to that timeline position.
    await tester.tapAt(Offset(center.dx, center.dy + 20));
    await tester.pump();
    expect(lastSeekMs, isNotNull);
    expect(schemeTaps, 0);

    // Right-clicking the waveform invokes color-scheme cycling callback.
    await tester.tapAt(
      Offset(center.dx, center.dy + 20),
      buttons: kSecondaryMouseButton,
    );
    await tester.pump();
    expect(schemeTaps, 1);
    final pointer = TestPointer(1, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(pointer.hover(center));

    // Scroll up zooms in (smaller window than 5.0m).
    await tester.sendEventToBinding(pointer.scroll(const Offset(0, -300)));
    await tester.pump();
    expect(find.text('5.0m'), findsNothing);

    // Large scroll up clamps at 20s minimum.
    for (var i = 0; i < 12; i++) {
      await tester.sendEventToBinding(pointer.scroll(const Offset(0, -400)));
    }
    await tester.pump();
    expect(find.text('20s'), findsOneWidget);

    // Large scroll down clamps at 20.0m maximum.
    for (var i = 0; i < 20; i++) {
      await tester.sendEventToBinding(pointer.scroll(const Offset(0, 400)));
    }
    await tester.pump();
    expect(find.text('20.0m'), findsOneWidget);

    // Clicking the zoom badge resets cleanly back to 5.0m.
    await tester.tap(find.text('20.0m'));
    await tester.pump();
    expect(find.text('5.0m'), findsOneWidget);
  });

  testWidgets('SongMixTimeline renders short-song following track lookahead and silence spans',
      (tester) async {
    final posNotifier = ValueNotifier<int>(2000);
    final blendNotifier = ValueNotifier<double>(0.0);
    addTearDown(posNotifier.dispose);
    addTearDown(blendNotifier.dispose);

    Track makeTrack(String id, String title, int durMs) => Track(
          id: id,
          filePath: 'C:/music/$id.mp3',
          title: title,
          artist: 'Artist',
          album: 'Album',
          genre: 'Pop',
          durationMs: durMs,
          addedAtMs: 1,
        );

    TrackAnalysis makeAnalysis(String id, int durMs) => TrackAnalysis(
          trackId: id,
          fileMtimeMs: 1,
          durationMs: durMs,
          bpm: 120,
          beatStartMs: 1000,
          beatEndMs: durMs - 1000,
          bassBins: Uint8List.fromList(List<int>.filled(40, 170)),
          vocalBins: Uint8List.fromList(List<int>.filled(40, 120)),
          instrumentBins: Uint8List.fromList(List<int>.filled(40, 90)),
          beatTimesMs: const [],
        );

    await tester.pumpWidget(
      MaterialApp(
        theme: JukeboxThemes.buildThemeData(JukeboxThemes.byId('obsidian')),
        home: Scaffold(
          body: SizedBox(
            width: 800,
            height: 120,
            child: SongMixTimeline(
              positionListenable: posNotifier,
              blendProgressListenable: blendNotifier,
              currentTrack: makeTrack('short1', 'Jingle', 18000),
              nextTrack: makeTrack('next1', 'Intro', 20000),
              followingTrack: makeTrack('fol1', 'Main Anthem', 180000),
              currentAnalysis: makeAnalysis('short1', 18000),
              nextAnalysis: makeAnalysis('next1', 20000),
              followingAnalysis: makeAnalysis('fol1', 180000),
              blendoverPlan: const BlendoverPlan(
                triggerPositionMs: 12000,
                blendDurationMs: 6000,
                isBeatAware: false,
                summary: 'Standard 6.0s',
              ),
              followingBlendoverPlan: const BlendoverPlan(
                triggerPositionMs: 14000,
                blendDurationMs: 6000,
                isBeatAware: false,
                summary: 'Standard 6.0s',
              ),
              currentSilenceSpans: const [
                SilenceSpan(
                  startMs: 15000,
                  endMs: 18000,
                  kind: SilenceSpanKind.trailing,
                ),
              ],
              durationMs: 18000,
              isPlaying: false,
              isBlending: false,
            ),
          ),
        ),
      ),
    );

    expect(find.text('NEXT → Intro  ▸  Main Anthem'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
