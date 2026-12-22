import 'package:flutter_test/flutter_test.dart';
import 'package:guidos_jukebox/core/models/track.dart';
import 'package:guidos_jukebox/domain/queue_governance_engine.dart';

Track _track(String id, String title, {String genre = 'Electronic'}) => Track(
      id: id,
      filePath: 'C:/music/$id.mp3',
      title: title,
      artist: 'Artist',
      album: 'Album',
      genre: genre,
      durationMs: 200000,
      addedAtMs: 1000,
    );

void main() {
  group('QueueGovernanceEngine', () {
    test('interleaves requests fairly per guest via round-robin', () {
      final engine = QueueGovernanceEngine();
      final t1 = _track('t1', 'Alice 1');
      final t2 = _track('t2', 'Alice 2');
      final t3 = _track('t3', 'Alice 3');
      final t4 = _track('t4', 'Bob 1');

      engine.enqueue(track: t1, guestId: 'alice', guestName: 'Alice', nowMs: 100);
      engine.enqueue(track: t2, guestId: 'alice', guestName: 'Alice', nowMs: 200);
      engine.enqueue(track: t3, guestId: 'alice', guestName: 'Alice', nowMs: 300);
      engine.enqueue(track: t4, guestId: 'bob', guestName: 'Bob', nowMs: 400);

      final orderedTitles = engine.entries.map((e) => e.track.title).toList();
      expect(orderedTitles, ['Alice 1', 'Bob 1', 'Alice 2', 'Alice 3']);
    });

    test('locks slot #1 so higher-voted tracks move to slot #2 max', () {
      final engine = QueueGovernanceEngine();
      final t1 = _track('t1', 'Song A');
      final t2 = _track('t2', 'Song B');
      final t3 = _track('t3', 'Song C');

      final resA = engine.enqueue(
        track: t1,
        guestId: 'alice',
        guestName: 'Alice',
        nowMs: 100,
      );
      engine.enqueue(track: t2, guestId: 'bob', guestName: 'Bob', nowMs: 200);
      final resC = engine.enqueue(
        track: t3,
        guestId: 'charlie',
        guestName: 'Charlie',
        nowMs: 300,
      );

      expect(engine.isLockedNext(resA.entry!.id), isTrue);
      expect(engine.isLockedNext(resC.entry!.id), isFalse);
      expect(
        engine.toggleVote(entryId: resA.entry!.id, guestId: 'dave'),
        isFalse,
      );

      engine.toggleVote(entryId: resC.entry!.id, guestId: 'dave');
      expect(
        engine.entries.map((e) => e.track.title).toList(),
        ['Song A', 'Song C', 'Song B'],
      );
      expect(engine.entries[1].voteScore, 1);

      // Even with multiple upvotes, Song C cannot overtake locked slot #1.
      engine.toggleVote(entryId: resC.entry!.id, guestId: 'eve');
      expect(engine.entries.first.track.title, 'Song A');
      expect(engine.entries[1].track.title, 'Song C');
    });

    test('upvoting an R2/R3 song promotes it to slot #2 max behind locked R1', () {
      final engine = QueueGovernanceEngine();
      final r1 = engine.enqueue(
        track: _track('t1', 'Alice R1'),
        guestId: 'alice',
        guestName: 'Alice',
        nowMs: 100,
      );
      final r2 = engine.enqueue(
        track: _track('t2', 'Alice R2'),
        guestId: 'alice',
        guestName: 'Alice',
        nowMs: 200,
      );
      final r3 = engine.enqueue(
        track: _track('t3', 'Alice R3'),
        guestId: 'alice',
        guestName: 'Alice',
        nowMs: 300,
      );

      expect(r1.accepted && r2.accepted && r3.accepted, isTrue);
      expect(
        engine.entries.map((e) => e.track.title).toList(),
        ['Alice R1', 'Alice R2', 'Alice R3'],
      );

      // Upvoting R3 (round 3 -> effectiveRound 2) moves it ahead of 0-vote R2.
      expect(engine.toggleVote(entryId: r3.entry!.id, guestId: 'bob'), isTrue);
      expect(
        engine.entries.map((e) => e.track.title).toList(),
        ['Alice R1', 'Alice R3', 'Alice R2'],
      );

      // A second upvote on R3 (effectiveRound 1) still keeps locked R1 at slot #1.
      expect(engine.toggleVote(entryId: r3.entry!.id, guestId: 'charlie'), isTrue);
      expect(
        engine.entries.map((e) => e.track.title).toList(),
        ['Alice R1', 'Alice R3', 'Alice R2'],
      );
    });

    test('enforces duplicate & recent-play cooldown unless bypassed', () {
      final engine = QueueGovernanceEngine(
        cooldownDuration: const Duration(minutes: 45),
      );
      final t0 = _track('t0', 'Locked Next');
      final t1 = _track('t1', 'Hit Song');

      final locked = engine.enqueue(
        track: t0,
        guestId: 'host',
        guestName: 'Host',
        nowMs: 500,
      );
      expect(locked.accepted, isTrue);

      // Duplicate enqueue on locked slot #1 is rejected.
      final dupLocked = engine.enqueue(
        track: t0,
        guestId: 'bob',
        guestName: 'Bob',
        nowMs: 600,
      );
      expect(dupLocked.accepted, isFalse);

      final first = engine.enqueue(
        track: t1,
        guestId: 'alice',
        guestName: 'Alice',
        nowMs: 1000,
      );
      expect(first.accepted, isTrue);

      final dupInQueue = engine.enqueue(
        track: t1,
        guestId: 'bob',
        guestName: 'Bob',
        nowMs: 2000,
      );
      // Duplicate from another user on slot #2+ converts into an upvote.
      expect(dupInQueue.accepted, isTrue);
      expect(dupInQueue.wasUpvotedInstead, isTrue);
      expect(engine.entries.length, 2);
      expect(engine.entries[1].voteScore, 1);

      // Same user cannot duplicate their own song or upvote it.
      final selfDup = engine.enqueue(
        track: t1,
        guestId: 'alice',
        guestName: 'Alice',
        nowMs: 2100,
      );
      expect(selfDup.accepted, isFalse);
      expect(
        engine.toggleVote(entryId: first.entry!.id, guestId: 'alice'),
        isFalse,
      );
      expect(engine.entries[1].voteScore, 1);

      // Duplicate from someone who already upvoted is rejected.
      final secondDup = engine.enqueue(
        track: t1,
        guestId: 'bob',
        guestName: 'Bob',
        nowMs: 2200,
      );
      expect(secondDup.accepted, isFalse);

      // Pop locked t0 first, then pop t1 to record recent play cooldown.
      engine.popNext(library: [t0, t1], autoDjEnabled: false, nowMs: 2500);
      engine.popNext(library: [t0, t1], autoDjEnabled: false, nowMs: 3000);
      final recentPlay = engine.enqueue(
        track: t1,
        guestId: 'bob',
        guestName: 'Bob',
        nowMs: 4000,
      );
      expect(recentPlay.accepted, isFalse);

      final bypassed = engine.enqueue(
        track: t1,
        guestId: 'kiosk',
        guestName: 'Kiosk',
        bypassCooldown: true,
        nowMs: 5000,
      );
      expect(bypassed.accepted, isTrue);
    });

    test('Auto-DJ prefers configured genre and falls back when empty', () {
      final engine = QueueGovernanceEngine();
      final lib = [
        _track('t1', 'Rock Song', genre: 'Rock'),
        _track('t2', 'Jazz Song', genre: 'Jazz'),
        _track('t3', 'More Jazz', genre: 'jazz'),
      ];

      final picked = engine.popNext(
        library: lib,
        autoDjEnabled: true,
        preferredGenre: 'Jazz',
      );
      expect(picked, isNotNull);
      expect(picked!.track.genre.toLowerCase(), 'jazz');

      final fallback = engine.pickAutoDjTrack(
        library: lib,
        preferredGenre: 'Classical',
      );
      expect(fallback, isNotNull);
      expect(lib.map((t) => t.id), contains(fallback!.id));
    });

    test('falls back to Auto-DJ when queue empties', () {
      final engine = QueueGovernanceEngine();
      final lib = [_track('t1', 'Track 1'), _track('t2', 'Track 2')];

      final auto = engine.popNext(
        library: lib,
        autoDjEnabled: true,
        excludeTrackId: 't1',
      );
      expect(auto, isNotNull);
      expect(auto!.isAutoDj, isTrue);
      expect(auto.track.id, 't2');
    });

    test('renameGuest updates all existing entries for that guest only', () {
      final engine = QueueGovernanceEngine();
      engine.enqueue(track: _track('t1', 'Song 1'), guestId: 'g1', guestName: 'Guest-1', nowMs: 100);
      engine.enqueue(track: _track('t2', 'Song 2'), guestId: 'g2', guestName: 'Bob', nowMs: 200);
      engine.enqueue(track: _track('t3', 'Song 3'), guestId: 'g1', guestName: 'Guest-1', nowMs: 300);

      final updated = engine.renameGuest(guestId: 'g1', newName: 'Alice');
      expect(updated, 2);

      final namesByTrack = {for (final e in engine.entries) e.track.id: e.guestName};
      expect(namesByTrack['t1'], 'Alice');
      expect(namesByTrack['t2'], 'Bob');
      expect(namesByTrack['t3'], 'Alice');

      // Enqueueing a new track with an updated name also syncs older entries.
      engine.enqueue(track: _track('t4', 'Song 4'), guestId: 'g1', guestName: 'Alicia', nowMs: 400);
      final synced = {for (final e in engine.entries) e.track.id: e.guestName};
      expect(synced['t1'], 'Alicia');
      expect(synced['t3'], 'Alicia');
      expect(synced['t4'], 'Alicia');
      expect(synced['t2'], 'Bob');
    });

    test('defaults replay cooldown to 2h, supports runtime updates, seeding, and timer formatting', () {
      final engine = QueueGovernanceEngine();
      expect(engine.cooldownDuration, const Duration(hours: 2));

      expect(
        QueueGovernanceEngine.formatCooldownRemaining(
          const Duration(hours: 1, minutes: 58, seconds: 20).inMilliseconds,
        ),
        '1h 59m',
      );
      expect(
        QueueGovernanceEngine.formatCooldownRemaining(
          const Duration(hours: 2).inMilliseconds,
        ),
        '2h',
      );
      expect(
        QueueGovernanceEngine.formatCooldownRemaining(
          const Duration(minutes: 44, seconds: 5).inMilliseconds,
        ),
        '45m',
      );
      expect(
        QueueGovernanceEngine.formatCooldownRemaining(
          const Duration(seconds: 30).inMilliseconds,
        ),
        '30s',
      );

      final track = _track('t_cool', 'Cool Song');
      engine.seedRecentPlays({'t_cool': 1000});

      final blocked = engine.enqueue(
        track: track,
        guestId: 'bob',
        guestName: 'Bob',
        nowMs: 1000 + const Duration(minutes: 1, seconds: 20).inMilliseconds,
      );
      expect(blocked.accepted, isFalse);
      expect(blocked.rejectionReason, contains('Cool Song'));
      expect(blocked.rejectionReason, contains('1h 59m'));

      // Shortening cooldown to 30m unblocks a track played 45m ago.
      engine.setCooldownDuration(const Duration(minutes: 30));
      final allowedAfterShorten = engine.enqueue(
        track: track,
        guestId: 'bob',
        guestName: 'Bob',
        nowMs: 1000 + const Duration(minutes: 45).inMilliseconds,
      );
      expect(allowedAfterShorten.accepted, isTrue);

      // Disabling cooldown (Duration.zero) allows immediate re-enqueue.
      engine.popNext(library: [track], autoDjEnabled: false, nowMs: 10000);
      engine.setCooldownDuration(Duration.zero);
      final allowedWhenOff = engine.enqueue(
        track: track,
        guestId: 'alice',
        guestName: 'Alice',
        nowMs: 10500,
      );
      expect(allowedWhenOff.accepted, isTrue);

      // Clearing recent plays immediately unblocks under an active cooldown.
      engine.popNext(library: [track], autoDjEnabled: false, nowMs: 20000);
      engine.setCooldownDuration(const Duration(hours: 2));
      expect(
        engine.cooldownRejectionMessage(track, nowMs: 21000),
        isNotNull,
      );
      engine.clearRecentPlays();
      expect(engine.cooldownRejectionMessage(track, nowMs: 21000), isNull);
    });

    test('insertNext keeps queue intact without duplicates and clearQueueEntries preserves cooldowns', () {
      final engine = QueueGovernanceEngine();
      final t1 = _track('t1', 'First');
      final t2 = _track('t2', 'Second');
      final t3 = _track('t3', 'VIP Next');

      engine.enqueue(track: t1, guestId: 'alice', guestName: 'Alice', nowMs: 100);
      engine.enqueue(track: t2, guestId: 'bob', guestName: 'Bob', nowMs: 200);

      // Insert brand-new song as slot #1; existing queue stays intact behind it.
      engine.insertNext(track: t3, guestId: 'kiosk', guestName: 'Kiosk', nowMs: 300);
      expect(engine.entries.map((e) => e.track.id).toList(), ['t3', 't1', 't2']);

      // Moving an already-queued song to next does not duplicate it.
      engine.insertNext(track: t2, guestId: 'kiosk', guestName: 'Kiosk', nowMs: 400);
      expect(engine.entries.map((e) => e.track.id).toList(), ['t2', 't3', 't1']);

      // clearQueueEntries wipes queue while preserving recent-play cooldowns.
      engine.markTrackPlayed('t1', nowMs: 5000);
      engine.clearQueueEntries();
      expect(engine.entries, isEmpty);
      expect(engine.remainingCooldownMs('t1', nowMs: 6000), isNotNull);
    });
  });
}
