import 'package:flutter_test/flutter_test.dart';
import 'package:guidos_jukebox/core/models/playback_state.dart';
import 'package:guidos_jukebox/ui/core/jukebox_themes.dart';
import 'package:guidos_jukebox/ui/widgets/visualizer_header_bar.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Widget buildBar({
    required double width,
    required VisualizerPreset activePreset,
    required ValueChanged<VisualizerPreset> onSelectPreset,
    bool compact = false,
    bool showLyrics = false,
    bool autoHiddenNoLyrics = true,
    bool hasCurrentTrack = true,
  }) {
    return MaterialApp(
      theme: JukeboxThemes.buildThemeData(JukeboxThemes.byId('obsidian')),
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: width,
            child: VisualizerHeaderBar(
              activePreset: activePreset,
              onSelectPreset: onSelectPreset,
              onToggleLyrics: () {},
              onSearchLyrics: () {},
              compact: compact,
              showLyrics: showLyrics,
              autoHiddenNoLyrics: autoHiddenNoLyrics,
              hasCurrentTrack: hasCurrentTrack,
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('shows full text labels when wide', (tester) async {
    tester.view.physicalSize = const Size(1400, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    VisualizerPreset selected = VisualizerPreset.studioSpectrum;
    await tester.pumpWidget(
      buildBar(
        width: 1200,
        activePreset: selected,
        onSelectPreset: (p) => selected = p,
      ),
    );

    expect(find.text('AUDIO VISUALIZER'), findsOneWidget);
    expect(find.text('Search Lyrics'), findsOneWidget);
    expect(find.text('No Lyrics'), findsOneWidget);
    expect(find.text('Studio Spectrum'), findsOneWidget);
    expect(find.text('Oscilloscope'), findsOneWidget);
    expect(find.text('Turntable Halo'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'switches to icon-only presets and lyrics controls at narrow width without overflow',
      (tester) async {
    VisualizerPreset selected = VisualizerPreset.studioSpectrum;
    await tester.pumpWidget(
      buildBar(
        width: 340,
        compact: true,
        activePreset: selected,
        onSelectPreset: (p) => selected = p,
      ),
    );

    expect(find.text('Studio Spectrum'), findsNothing);
    expect(find.text('Oscilloscope'), findsNothing);
    expect(find.text('Turntable Halo'), findsNothing);
    expect(find.byIcon(Icons.equalizer), findsOneWidget);
    expect(find.byIcon(Icons.show_chart), findsOneWidget);
    expect(find.byIcon(Icons.album_outlined), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byIcon(Icons.show_chart));
    expect(selected, VisualizerPreset.oscilloscopeWave);
  });

  testWidgets('fits cleanly at ultra-narrow width (230px) with no overflow',
      (tester) async {
    await tester.pumpWidget(
      buildBar(
        width: 230,
        compact: true,
        activePreset: VisualizerPreset.turntableHalo,
        onSelectPreset: (_) {},
      ),
    );

    expect(find.text('Search Lyrics'), findsNothing);
    expect(find.text('No Lyrics'), findsNothing);
    expect(find.byIcon(Icons.lyrics_outlined), findsOneWidget);
    expect(find.byIcon(Icons.subtitles_off_outlined), findsOneWidget);
    expect(find.byIcon(Icons.equalizer), findsOneWidget);
    expect(find.byIcon(Icons.show_chart), findsOneWidget);
    expect(find.byIcon(Icons.album_outlined), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
