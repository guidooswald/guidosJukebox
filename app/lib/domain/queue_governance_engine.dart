import 'dart:math';

import '../core/models/queue_entry.dart';
import '../core/models/track.dart';

/// Result returned when attempting to enqueue a track.
class EnqueueResult {
  const EnqueueResult._({
    required this.accepted,
    this.entry,
    this.rejectionReason,
    this.wasUpvotedInstead = false,
    this.infoMessage,
  });

  const EnqueueResult.accepted(QueueEntry entry)
      : this._(accepted: true, entry: entry);

  const EnqueueResult.upvotedExisting(
    QueueEntry entry, {
    required String message,
  }) : this._(
          accepted: true,
          entry: entry,
          wasUpvotedInstead: true,
          infoMessage: message,
        );

  const EnqueueResult.rejected(String reason)
      : this._(accepted: false, rejectionReason: reason);

  final bool accepted;
  final QueueEntry? entry;
  final String? rejectionReason;
  final bool wasUpvotedInstead;
  final String? infoMessage;
}

/// Implements ADR-006: Fair Round-Robin per guest, upvote priority, duplicate cooldown, and Auto-DJ fallback.
class QueueGovernanceEngine {
  QueueGovernanceEngine({
    Duration cooldownDuration = const Duration(hours: 2),
    int maxGuestQueueSize = 0,
    int maxTrackDurationSec = 0,
    Random? random,
  })  : _cooldownDuration =
            cooldownDuration.isNegative ? Duration.zero : cooldownDuration,
        _maxGuestQueueSize = maxGuestQueueSize < 0 ? 0 : maxGuestQueueSize,
        _maxTrackDurationSec = maxTrackDurationSec < 0 ? 0 : maxTrackDurationSec,
        _random = random ?? Random();

  Duration _cooldownDuration;
  int _maxGuestQueueSize;
  int _maxTrackDurationSec;
  final Random _random;

  final List<QueueEntry> _entries = [];
  final Map<String, int> _recentPlayedAtMs = {};
  int _currentRound = 1;
  int _idCounter = 1;

  Duration get cooldownDuration => _cooldownDuration;
  int get maxGuestQueueSize => _maxGuestQueueSize;
  int get maxTrackDurationSec => _maxTrackDurationSec;

  void setMaxGuestQueueSize(int value) {
    _maxGuestQueueSize = value < 0 ? 0 : value;
  }

  void setMaxTrackDurationSec(int value) {
    _maxTrackDurationSec = value < 0 ? 0 : value;
  }

  static String _formatMinutes(int ms) {
    final totalSec = max(0, (ms / 1000).round());
    final m = totalSec ~/ 60;
    final s = totalSec % 60;
    if (s == 0) return '${m}m';
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  /// Updates the recently-played block duration (zero disables blocking).
  void setCooldownDuration(Duration value) {
    _cooldownDuration = value.isNegative ? Duration.zero : value;
  }

  /// Merges historical play timestamps (keeping the newest timestamp per track).
  void seedRecentPlays(Map<String, int> playedAtMs) {
    for (final entry in playedAtMs.entries) {
      final prev = _recentPlayedAtMs[entry.key];
      if (prev == null || entry.value > prev) {
        _recentPlayedAtMs[entry.key] = entry.value;
      }
    }
  }

  /// Clears only the recently-played cooldown history without touching the queue.
  void clearRecentPlays() {
    _recentPlayedAtMs.clear();
  }

  /// Returns remaining cooldown in milliseconds for [trackId], or `null` if eligible to queue.
  int? remainingCooldownMs(String trackId, {int? nowMs}) {
    if (_cooldownDuration <= Duration.zero) return null;
    final lastPlayed = _recentPlayedAtMs[trackId];
    if (lastPlayed == null) return null;
    final timestamp = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final elapsed = timestamp - lastPlayed;
    final remaining = _cooldownDuration.inMilliseconds - elapsed;
    return remaining > 0 ? remaining : null;
  }

  /// Formats a remaining cooldown duration cleanly (e.g. `1h 59m`, `2h`, `45m`, `30s`).
  static String formatCooldownRemaining(int remainingMs) {
    final clamped = max(0, remainingMs);
    final totalSeconds = (clamped / 1000).ceil();
    if (totalSeconds < 60) {
      return '${totalSeconds}s';
    }
    final totalMins = (clamped / 60000).ceil();
    final hours = totalMins ~/ 60;
    final mins = totalMins % 60;
    if (hours > 0 && mins > 0) {
      return '${hours}h ${mins}m';
    }
    if (hours > 0) {
      return '${hours}h';
    }
    return '${mins}m';
  }

  /// Returns a user-facing rejection message if [track] is still on replay cooldown.
  String? cooldownRejectionMessage(Track track, {int? nowMs}) {
    final remMs = remainingCooldownMs(track.id, nowMs: nowMs);
    if (remMs == null) return null;
    return '"${track.title}" was already played recently — available again in ${formatCooldownRemaining(remMs)}.';
  }

  List<QueueEntry> get entries => List.unmodifiable(_entries);
  int get currentRound => _currentRound;

  /// Whether [entryId] is locked in slot #1 (next song to play).
  bool isLockedNext(String entryId) =>
      _entries.isNotEmpty &&
      !_entries.first.isAutoDj &&
      _entries.first.id == entryId;

  /// Enqueues a track for [guestId]/[guestName] using fair round-robin scheduling.
  EnqueueResult enqueue({
    required Track track,
    required String guestId,
    required String guestName,
    String? dedication,
    bool bypassCooldown = false,
    bool bypassLimits = false,
    int? nowMs,
  }) {
    final timestamp = nowMs ?? DateTime.now().millisecondsSinceEpoch;

    // Never add duplicates to the queue: convert another guest's duplicate into an upvote.
    final existingIdx =
        _entries.indexWhere((e) => !e.isAutoDj && e.track.id == track.id);
    if (existingIdx >= 0) {
      final existing = _entries[existingIdx];
      if (existingIdx == 0 && !existing.isAutoDj) {
        return EnqueueResult.rejected(
          '"${track.title}" is already locked to play next!',
        );
      }
      if (existing.guestId == guestId) {
        return EnqueueResult.rejected(
          '"${track.title}" is already queued by you.',
        );
      }
      if (existing.voterIds.contains(guestId)) {
        return EnqueueResult.rejected(
          'You already upvoted "${track.title}" in the queue.',
        );
      }
      final nextVoters = Set<String>.from(existing.voterIds)..add(guestId);
      final updated = existing.copyWith(
        voteScore: existing.voteScore + 1,
        voterIds: nextVoters,
      );
      _entries[existingIdx] = updated;
      _sortEntries();
      return EnqueueResult.upvotedExisting(
        updated,
        message: '"${track.title}" is already in the queue — upvoted it instead!',
      );
    }

    if (!bypassCooldown) {
      final cooldownMsg = cooldownRejectionMessage(track, nowMs: timestamp);
      if (cooldownMsg != null) {
        return EnqueueResult.rejected(cooldownMsg);
      }
    }

    if (!bypassLimits &&
        _maxTrackDurationSec > 0 &&
        track.durationMs > _maxTrackDurationSec * 1000) {
      return EnqueueResult.rejected(
        '"${track.title}" is ${_formatMinutes(track.durationMs)} long — max allowed is ${_formatMinutes(_maxTrackDurationSec * 1000)}.',
      );
    }

    if (!bypassLimits && _maxGuestQueueSize > 0) {
      final waitingCount = _entries
          .where((e) => !e.isAutoDj && e.guestId == guestId)
          .length;
      if (waitingCount >= _maxGuestQueueSize) {
        return EnqueueResult.rejected(
          'You already have $_maxGuestQueueSize songs waiting in the queue — wait for one to play before adding another.',
        );
      }
    }

    // Any real guest request immediately clears Auto-DJ placeholder entries.
    _entries.removeWhere((e) => e.isAutoDj);

    var guestLastRound = _currentRound - 1;
    for (final existing in _entries) {
      if (existing.guestId == guestId && existing.roundIndex > guestLastRound) {
        guestLastRound = existing.roundIndex;
      }
    }
    final assignedRound = max(_currentRound, guestLastRound + 1);

    final rawDed = dedication?.trim() ?? '';
    final cleanDed = rawDed.isEmpty
        ? null
        : (rawDed.length > 100 ? rawDed.substring(0, 100) : rawDed);

    final entry = QueueEntry(
      id: 'q_${_idCounter++}',
      track: track,
      guestId: guestId,
      guestName: guestName,
      roundIndex: assignedRound,
      voteScore: 0,
      voterIds: <String>{},
      isAutoDj: false,
      createdAtMs: timestamp,
      dedication: cleanDed,
    );

    _entries.add(entry);
    renameGuest(guestId: guestId, newName: guestName);
    _sortEntries();
    return EnqueueResult.accepted(entry);
  }

  /// Renames all queued non-Auto-DJ entries belonging to [guestId].
  /// Returns the number of entries whose display name changed.
  int renameGuest({required String guestId, required String newName}) {
    final cleaned = newName.trim();
    if (cleaned.isEmpty || guestId.trim().isEmpty) return 0;
    final capped = cleaned.length > 24 ? cleaned.substring(0, 24) : cleaned;
    var updated = 0;
    for (var i = 0; i < _entries.length; i++) {
      final entry = _entries[i];
      if (!entry.isAutoDj &&
          entry.guestId == guestId &&
          entry.guestName != capped) {
        _entries[i] = entry.copyWith(guestName: capped);
        updated++;
      }
    }
    return updated;
  }

  /// Toggles an upvote for [entryId] from [guestId].
  /// Disallows upvoting a guest's own song or the locked next song (slot #1).
  bool toggleVote({required String entryId, required String guestId}) {
    final index = _entries.indexWhere((e) => e.id == entryId);
    if (index < 0) return false;

    final existing = _entries[index];
    if (index == 0 && !existing.isAutoDj) {
      return false;
    }
    if (!existing.isAutoDj && existing.guestId == guestId) {
      return false;
    }
    final nextVoters = Set<String>.from(existing.voterIds);
    final int nextScore;
    if (nextVoters.contains(guestId)) {
      nextVoters.remove(guestId);
      nextScore = existing.voteScore - 1;
    } else {
      nextVoters.add(guestId);
      nextScore = existing.voteScore + 1;
    }

    _entries[index] = existing.copyWith(
      voteScore: nextScore,
      voterIds: nextVoters,
    );
    _sortEntries();
    return true;
  }

  /// Updates the cached artwork path on any queued entries matching [trackId].
  /// Passing `null` or empty string clears the artwork path.
  /// Returns the number of entries updated.
  int updateTrackArtwork(String trackId, String? artworkPath) {
    final normalized =
        (artworkPath == null || artworkPath.isEmpty) ? null : artworkPath;
    var updated = 0;
    for (var i = 0; i < _entries.length; i++) {
      final entry = _entries[i];
      if (entry.track.id == trackId && entry.track.artworkPath != normalized) {
        _entries[i] = entry.copyWith(
          track: entry.track.copyWith(
            artworkPath: normalized,
            clearArtworkPath: normalized == null,
          ),
        );
        updated++;
      }
    }
    return updated;
  }

  /// Replaces queued entries matching [oldTrackId] with [newTrack] while preserving
  /// entry ID, guest, round, vote score, voters, and lock position.
  int replaceTrackInQueue(String oldTrackId, Track newTrack) {
    var updated = 0;
    for (var i = 0; i < _entries.length; i++) {
      if (_entries[i].track.id == oldTrackId) {
        _entries[i] = _entries[i].copyWith(track: newTrack);
        updated++;
      }
    }
    return updated;
  }

  /// Removes a queued entry (typically gated behind Host PIN).
  bool removeEntry(String entryId) {
    final before = _entries.length;
    _entries.removeWhere((e) => e.id == entryId);
    return _entries.length != before;
  }

  /// Allows a guest to cancel their own unlocked song from the queue.
  ({bool ok, String? error}) removeOwnEntry({
    required String entryId,
    required String guestId,
  }) {
    final idx = _entries.indexWhere((e) => e.id == entryId);
    if (idx < 0) {
      return (ok: false, error: 'Song is no longer in the queue.');
    }
    if (isLockedNext(entryId)) {
      return (ok: false, error: 'Next song is locked and cannot be removed.');
    }
    final entry = _entries[idx];
    if (entry.isAutoDj || entry.guestId != guestId) {
      return (ok: false, error: 'You can only remove songs you added.');
    }
    _entries.removeAt(idx);
    return (ok: true, error: null);
  }

  /// Restores persisted non-Auto-DJ entries while avoiding ID collisions.
  void restoreEntries(List<QueueEntry> restored) {
    _entries.clear();
    var maxId = 0;
    int? minRound;
    for (final entry in restored) {
      if (entry.isAutoDj) continue;
      _entries.add(entry);
      if (entry.id.startsWith('q_')) {
        final parsed = int.tryParse(entry.id.substring(2));
        if (parsed != null && parsed > maxId) {
          maxId = parsed;
        }
      }
      if (minRound == null || entry.roundIndex < minRound) {
        minRound = entry.roundIndex;
      }
    }
    if (maxId >= _idCounter) {
      _idCounter = maxId + 1;
    }
    _currentRound = minRound != null && minRound > 0 ? minRound : 1;
  }

  /// Explicitly reorders a queued entry (`up`, `down`, or `top`) for Host controls.
  bool moveEntry(String entryId, {required String direction}) {
    final idx = _entries.indexWhere((e) => e.id == entryId);
    if (idx < 0) return false;
    switch (direction) {
      case 'up':
        if (idx == 0) return false;
        final tmp = _entries[idx - 1];
        _entries[idx - 1] = _entries[idx];
        _entries[idx] = tmp;
        return true;
      case 'down':
        if (idx >= _entries.length - 1) return false;
        final tmp = _entries[idx + 1];
        _entries[idx + 1] = _entries[idx];
        _entries[idx] = tmp;
        return true;
      case 'top':
        if (idx == 0) return false;
        final moved = _entries.removeAt(idx);
        _entries.insert(0, moved);
        return true;
      default:
        return false;
    }
  }

  /// Inserts [track] as slot #1 (next song to play) while keeping all other queued
  /// songs intact. If [track] is already queued, moves the existing entry to slot #1
  /// without creating a duplicate.
  QueueEntry insertNext({
    required Track track,
    required String guestId,
    required String guestName,
    int? nowMs,
  }) {
    final timestamp = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    _entries.removeWhere((e) => e.isAutoDj);

    final existingIdx = _entries.indexWhere((e) => e.track.id == track.id);
    if (existingIdx >= 0) {
      final existing = _entries.removeAt(existingIdx);
      _entries.insert(0, existing);
      return existing;
    }

    final entry = QueueEntry(
      id: 'q_${_idCounter++}',
      track: track,
      guestId: guestId,
      guestName: guestName,
      roundIndex: _currentRound,
      voteScore: 0,
      voterIds: <String>{},
      isAutoDj: false,
      createdAtMs: timestamp,
    );
    _entries.insert(0, entry);
    return entry;
  }

  /// Clears only the waiting queue entries while preserving recently-played cooldown history.
  void clearQueueEntries() {
    _entries.clear();
    _currentRound = 1;
  }

  /// Clears all queued entries and cooldown history (used during DB purge).
  void clear() {
    _entries.clear();
    _recentPlayedAtMs.clear();
    _currentRound = 1;
  }

  /// Records a track as started/played for cooldown tracking.
  void markTrackPlayed(String trackId, {int? nowMs}) {
    _recentPlayedAtMs[trackId] =
        nowMs ?? DateTime.now().millisecondsSinceEpoch;
  }

  /// Selects an Auto-DJ track, preferring [preferredGenre] when non-empty and available.
  Track? pickAutoDjTrack({
    required List<Track> library,
    String? excludeTrackId,
    String? preferredGenre,
    int? nowMs,
  }) {
    if (library.isEmpty) return null;
    final timestamp = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final targetGenre = preferredGenre?.trim().toLowerCase() ?? '';
    final genrePool = targetGenre.isEmpty
        ? const <Track>[]
        : library
            .where((t) => t.genre.trim().toLowerCase() == targetGenre)
            .toList();
    final sourcePool = genrePool.isNotEmpty ? genrePool : library;

    final candidates = sourcePool.where((t) {
      if (t.id == excludeTrackId) return false;
      if (_cooldownDuration <= Duration.zero) return true;
      final last = _recentPlayedAtMs[t.id];
      if (last == null) return true;
      return timestamp - last >= _cooldownDuration.inMilliseconds;
    }).toList();

    final pool = candidates.isNotEmpty
        ? candidates
        : sourcePool.where((t) => t.id != excludeTrackId).toList();
    final finalPool = pool.isNotEmpty ? pool : sourcePool;
    return finalPool[_random.nextInt(finalPool.length)];
  }

  /// Pops the next entry to play, or picks an Auto-DJ track from [library] if empty.
  QueueEntry? popNext({
    required List<Track> library,
    required bool autoDjEnabled,
    String? excludeTrackId,
    String? preferredGenre,
    int? nowMs,
  }) {
    final timestamp = nowMs ?? DateTime.now().millisecondsSinceEpoch;

    if (_entries.isNotEmpty) {
      final next = _entries.removeAt(0);
      if (_entries.isNotEmpty && !_entries.first.isAutoDj) {
        _currentRound = max(_currentRound, _entries.first.roundIndex);
      }
      markTrackPlayed(next.track.id, nowMs: timestamp);
      return next;
    }

    if (!autoDjEnabled || library.isEmpty) return null;

    final chosen = pickAutoDjTrack(
      library: library,
      excludeTrackId: excludeTrackId,
      preferredGenre: preferredGenre,
      nowMs: timestamp,
    );
    if (chosen == null) return null;
    markTrackPlayed(chosen.id, nowMs: timestamp);

    return QueueEntry(
      id: 'autodj_${_idCounter++}',
      track: chosen,
      guestId: 'auto_dj',
      guestName: 'Auto-DJ',
      roundIndex: _currentRound,
      voteScore: 0,
      voterIds: const <String>{},
      isAutoDj: true,
      createdAtMs: timestamp,
    );
  }

  int _compareEntries(QueueEntry a, QueueEntry b) {
    if (a.isAutoDj != b.isAutoDj) return a.isAutoDj ? 1 : -1;
    final effA = a.roundIndex - a.voteScore;
    final effB = b.roundIndex - b.voteScore;
    if (effA != effB) {
      return effA.compareTo(effB);
    }
    if (a.voteScore != b.voteScore) {
      return b.voteScore.compareTo(a.voteScore);
    }
    if (a.roundIndex != b.roundIndex) {
      return a.roundIndex.compareTo(b.roundIndex);
    }
    return a.createdAtMs.compareTo(b.createdAtMs);
  }

  void _sortEntries() {
    if (_entries.length <= 1) return;
    if (!_entries.first.isAutoDj) {
      final tail = _entries.sublist(1)..sort(_compareEntries);
      _entries.setRange(1, _entries.length, tail);
    } else {
      _entries.sort(_compareEntries);
    }
  }
}
