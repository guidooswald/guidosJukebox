import 'package:flutter_test/flutter_test.dart';
import 'package:guidos_jukebox/core/app_info.dart';
import 'package:guidos_jukebox/ui/core/jukebox_themes.dart';
import 'package:guidos_jukebox/ui/widgets/version_cpu_pill.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('VersionCpuPill renders version, live CPU %, and handles tap',
      (tester) async {
    var tapped = false;
    final samples = <double>[0.18, 0.42, 0.75];
    var idx = 0;

    await tester.pumpWidget(
      MaterialApp(
        theme: JukeboxThemes.buildThemeData(JukeboxThemes.all.first),
        home: Scaffold(
          body: Center(
            child: VersionCpuPill(
              onTap: () => tapped = true,
              sampleInterval: const Duration(milliseconds: 20),
              sampleProvider: () async {
                final v = samples[idx % samples.length];
                idx++;
                return v;
              },
            ),
          ),
        ),
      ),
    );

    await tester.pump();
    await tester.pump(const Duration(milliseconds: 25));

    expect(find.text(AppInfo.displayVersion), findsOneWidget);
    expect(find.text('42%'), findsOneWidget);

    await tester.tap(find.byType(VersionCpuPill));
    expect(tapped, isTrue);

    await tester.pump(const Duration(milliseconds: 25));
    expect(find.text('75%'), findsOneWidget);
  });
}
