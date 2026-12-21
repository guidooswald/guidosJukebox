import 'package:flutter_test/flutter_test.dart';
import 'package:guidos_jukebox/core/models/queue_entry.dart';
import 'package:guidos_jukebox/core/models/track.dart';
import 'package:guidos_jukebox/ui/core/jukebox_themes.dart';
import 'package:guidos_jukebox/ui/widgets/animated_queue_list.dart';
import 'package:material_ui/material_ui.dart';

QueueEntry _entry(String id, String title, {String guestId = 'alice', int votes = 0}) =>
    QueueEntry(
      id: id,
      track: Track(
        id: 't_$id',
        filePath: 'C:/music/$id.mp3',
        title: title,
        artist: 'Artist',
        album: 'Album',
        genre: 'Pop',
        durationMs: 200000,
        addedAtMs: 1,
      ),
      guestId: guestId,
      guestName: guestId,
      roundIndex: 1,
      voteScore: votes,
      voterIds: const {},
      isAutoDj: false,
      createdAtMs: 1,
    );

void main() {
  testWidgets('AnimatedQueueList locks slot #1, votes on #2+, and animates reorder',
      (tester) async {
    String? votedId;
    var entries = [
      _entry('q1', 'Locked First'),
      _entry('q2', 'Second Song'),
      _entry('q3', 'Third Song'),
    ];

    Widget buildApp() => MaterialApp(
          theme: JukeboxThemes.buildThemeData(JukeboxThemes.byId('obsidian')),
          home: Scaffold(
            body: SizedBox(
              width: 420,
              height: 400,
              child: AnimatedQueueList(
                entries: entries,
                canHostControl: true,
                onToggleVote: (id) => votedId = id,
                onRemove: (_) {},
                onSecondaryTap: (_) {},
              ),
            ),
          ),
        );

    await tester.pumpWidget(buildApp());

    // Slot #1 displays the locked NEXT badge instead of an upvote button.
    expect(find.text('NEXT'), findsOneWidget);
    expect(find.text('▲ 0'), findsNWidgets(2));

    // Upvoting slot #3 triggers callback with q3.
    await tester.tap(find.text('▲ 0').last);
    expect(votedId, 'q3');

    // Reorder q3 ahead of q2 while q1 stays locked at #1.
    entries = [
      _entry('q1', 'Locked First'),
      _entry('q3', 'Third Song', votes: 1),
      _entry('q2', 'Second Song'),
    ];
    await tester.pumpWidget(buildApp());
    // Midway through the 380ms glide, q3 should still be animating vertically.
    await tester.pump(const Duration(milliseconds: 100));
    final midTransform = tester.widget<Transform>(
      find.byKey(const ValueKey('queue_item_q3')),
    );
    expect(midTransform.transform.getTranslation().y, greaterThan(0));

    // After the animation settles, transform returns cleanly to 0.
    await tester.pumpAndSettle();
    final endTransform = tester.widget<Transform>(
      find.byKey(const ValueKey('queue_item_q3')),
    );
    expect(endTransform.transform.getTranslation().y, closeTo(0, 0.01));
  });

  testWidgets('AnimatedQueueList renders artwork, lyrics, and duplicate icons only when available',
      (tester) async {
    final entries = [
      _entry('q_both', 'Has Both'),
      _entry('q_art', 'Art Only'),
      _entry('q_lyrics', 'Lyrics Only'),
      _entry('q_none', 'Neither'),
    ];

    await tester.pumpWidget(
      MaterialApp(
        theme: JukeboxThemes.buildThemeData(JukeboxThemes.byId('obsidian')),
        home: Scaffold(
          body: SizedBox(
            width: 420,
            height: 400,
            child: AnimatedQueueList(
              entries: entries,
              canHostControl: false,
              onToggleVote: (_) {},
              onRemove: (_) {},
              onSecondaryTap: (_) {},
              hasArtwork: (t) => t.id == 't_q_both' || t.id == 't_q_art',
              hasLyrics: (t) => t.id == 't_q_both' || t.id == 't_q_lyrics',
              hasDuplicate: (t) => t.id == 't_q_both',
            ),
          ),
        ),
      ),
    );

    expect(find.byIcon(Icons.image_outlined), findsNWidgets(2));
    expect(find.byIcon(Icons.lyrics_outlined), findsNWidgets(2));
    expect(find.byIcon(Icons.copy_all_outlined), findsOneWidget);
  });
}
