import 'package:flutter_test/flutter_test.dart';
import 'package:guidos_jukebox/core/models/track.dart';
import 'package:guidos_jukebox/domain/queue_governance_engine.dart';

Track _track(String id, String title) => Track(
      id: id,
      filePath: 'C:/music/$id.mp3',
      title: title,
      artist: 'Artist',
      album: 'Album',
      genre: 'Electronic',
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

    test('orders higher-voted tracks first within the same round', () {
      final engine = QueueGovernanceEngine();
      final t1 = _track('t1', 'Song A');
      final t2 = _track('t2', 'Song B');

      engine.enqueue(track: t1, guestId: 'alice', guestName: 'Alice', nowMs: 100);
      final resB = engine.enqueue(
        track: t2,
        guestId: 'bob',
        guestName: 'Bob',
        nowMs: 200,
      );

      engine.toggleVote(entryId: resB.entry!.id, guestId: 'charlie');
      expect(engine.entries.first.track.title, 'Song B');
      expect(engine.entries.first.voteScore, 1);
    });

    test('upvoting an R2/R3 song promotes it ahead of earlier-round 0-vote songs', () {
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

      // Upvoting R3 (round 3 -> effectiveRound 2) moves it ahead of 0-vote R2 (effectiveRound 2).
      expect(engine.toggleVote(entryId: r3.entry!.id, guestId: 'bob'), isTrue);
      expect(
        engine.entries.map((e) => e.track.title).toList(),
        ['Alice R1', 'Alice R3', 'Alice R2'],
      );

      // A second upvote on R3 (effectiveRound 1) promotes it all the way to the front ahead of R1.
      expect(engine.toggleVote(entryId: r3.entry!.id, guestId: 'charlie'), isTrue);
      expect(
        engine.entries.map((e) => e.track.title).toList(),
        ['Alice R3', 'Alice R1', 'Alice R2'],
      );
    });

    test('enforces duplicate & recent-play cooldown unless bypassed', () {
      final engine = QueueGovernanceEngine(
        cooldownDuration: const Duration(minutes: 45),
      );
      final t1 = _track('t1', 'Hit Song');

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
      // Duplicate from another user converts into an upvote instead of adding a duplicate.
      expect(dupInQueue.accepted, isTrue);
      expect(dupInQueue.wasUpvotedInstead, isTrue);
      expect(engine.entries.length, 1);
      expect(engine.entries.first.voteScore, 1);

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
      expect(engine.entries.first.voteScore, 1);

      // Duplicate from someone who already upvoted is rejected.
      final secondDup = engine.enqueue(
        track: t1,
        guestId: 'bob',
        guestName: 'Bob',
        nowMs: 2200,
      );
      expect(secondDup.accepted, isFalse);

      engine.popNext(library: [t1], autoDjEnabled: false, nowMs: 3000);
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
  });
}
