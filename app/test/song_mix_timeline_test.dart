import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:guidos_jukebox/audio/blendover_curve.dart';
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
              nextTrack: null,
              currentAnalysis: analysis,
              nextAnalysis: null,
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
              onSeek: (_) {},
            ),
          ),
        ),
      ),
    );

    // Starts at 5.0m window.
    expect(find.text('5.0m'), findsOneWidget);

    final center = tester.getCenter(find.byType(SongMixTimeline));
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
}
