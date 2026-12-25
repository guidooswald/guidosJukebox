import 'dart:io';

import 'package:path/path.dart' as p;

import 'track.dart';

/// Multi-genre and/or multi-folder Auto-DJ mood profile.
class PartyMood {
  const PartyMood({
    required this.id,
    required this.name,
    this.genres = const [],
    this.folders = const [],
    this.createdAtMs = 0,
  });

  final String id;
  final String name;
  final List<String> genres;
  final List<String> folders;
  final int createdAtMs;

  PartyMood copyWith({
    String? id,
    String? name,
    List<String>? genres,
    List<String>? folders,
    int? createdAtMs,
  }) {
    return PartyMood(
      id: id ?? this.id,
      name: name ?? this.name,
      genres: genres ?? this.genres,
      folders: folders ?? this.folders,
      createdAtMs: createdAtMs ?? this.createdAtMs,
    );
  }

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'genres': genres,
        'folders': folders,
        'createdAtMs': createdAtMs,
      };

  factory PartyMood.fromJson(Map<String, dynamic> json) => PartyMood(
        id: json['id'] as String? ?? '',
        name: json['name'] as String? ?? '',
        genres: (json['genres'] as List<dynamic>?)
                ?.whereType<String>()
                .toList() ??
            const [],
        folders: (json['folders'] as List<dynamic>?)
                ?.whereType<String>()
                .toList() ??
            const [],
        createdAtMs: (json['createdAtMs'] as num?)?.round() ?? 0,
      );
}

/// Target kind for a "Do Not Play" exclusion rule.
enum ExclusionRuleType {
  track('TRACK'),
  genre('GENRE'),
  folder('FOLDER');

  const ExclusionRuleType(this.label);
  final String label;
}

/// Whether an exclusion blocks Auto-DJ only or both Auto-DJ and guest requests.
enum ExclusionScope {
  autoDjOnly('Auto-DJ only'),
  both('Auto-DJ + Guests');

  const ExclusionScope(this.label);
  final String label;
}

/// "Do Not Play" rule excluding a specific track, genre, or folder.
class ExclusionRule {
  const ExclusionRule({
    required this.id,
    required this.type,
    required this.value,
    this.scope = ExclusionScope.both,
    this.label = '',
    this.createdAtMs = 0,
  });

  final int id;
  final ExclusionRuleType type;
  final String value;
  final ExclusionScope scope;
  final String label;
  final int createdAtMs;

  bool get appliesToGuests => scope == ExclusionScope.both;

  String get displayLabel => label.trim().isNotEmpty ? label.trim() : value;

  bool matchesTrack(Track track) {
    switch (type) {
      case ExclusionRuleType.track:
        return track.id.toLowerCase() == value.trim().toLowerCase();
      case ExclusionRuleType.genre:
        final target = value.trim().toLowerCase();
        return target.isNotEmpty && track.genre.trim().toLowerCase() == target;
      case ExclusionRuleType.folder:
        final rawDir = value.trim();
        if (rawDir.isEmpty) return false;
        final normDir = p.normalize(rawDir);
        final normFile = p.normalize(track.filePath);
        final dirCmp = Platform.isWindows ? normDir.toLowerCase() : normDir;
        final fileCmp = Platform.isWindows ? normFile.toLowerCase() : normFile;
        final dirFwd = dirCmp.replaceAll(r'\', '/');
        final fileFwd = fileCmp.replaceAll(r'\', '/');
        final prefix = dirFwd.endsWith('/') ? dirFwd : '$dirFwd/';
        return fileFwd == dirFwd || fileFwd.startsWith(prefix);
    }
  }

  Map<String, Object?> toJson() => {
        'id': id,
        'type': type.name,
        'value': value,
        'scope': scope.name,
        'label': displayLabel,
        'createdAtMs': createdAtMs,
      };
}

/// Guest audio upload held in moderation queue until approved by the host.
class PendingGuestUpload {
  const PendingGuestUpload({
    required this.id,
    required this.track,
    required this.guestId,
    required this.guestName,
    required this.uploadedAtMs,
  });

  final String id;
  final Track track;
  final String guestId;
  final String guestName;
  final int uploadedAtMs;

  Map<String, Object?> toJson() => {
        'id': id,
        'track': track.toJson(),
        'guestId': guestId,
        'guestName': guestName,
        'uploadedAtMs': uploadedAtMs,
      };
}

/// Joined play-history row with full track metadata for Party Recap & export.
class SessionHistoryEntry {
  const SessionHistoryEntry({
    required this.id,
    required this.trackId,
    required this.title,
    required this.artist,
    required this.album,
    required this.genre,
    required this.filePath,
    required this.durationMs,
    required this.guestName,
    required this.startedAtMs,
    required this.wasSkipped,
  });

  final int id;
  final String trackId;
  final String title;
  final String artist;
  final String album;
  final String genre;
  final String filePath;
  final int durationMs;
  final String guestName;
  final int startedAtMs;
  final bool wasSkipped;

  Map<String, Object?> toJson() => {
        'id': id,
        'trackId': trackId,
        'title': title,
        'artist': artist,
        'album': album,
        'genre': genre,
        'filePath': filePath,
        'durationMs': durationMs,
        'guestName': guestName,
        'startedAtMs': startedAtMs,
        'wasSkipped': wasSkipped,
      };
}

/// Aggregated statistics and playlist/CSV exporters for the current party session.
class PartyRecapStats {
  const PartyRecapStats({
    required this.sessionStartedAtMs,
    required this.totalPlayed,
    required this.skippedCount,
    required this.uniqueGuests,
    required this.topGuests,
    required this.topGenres,
    required this.entries,
  });

  final int sessionStartedAtMs;
  final int totalPlayed;
  final int skippedCount;
  final int uniqueGuests;
  final List<({String name, int count})> topGuests;
  final List<({String genre, int count})> topGenres;
  final List<SessionHistoryEntry> entries;

  /// Builds a recap from [entries] (expected newest-first from SQLite).
  factory PartyRecapStats.fromEntries({
    required int sessionStartedAtMs,
    required List<SessionHistoryEntry> entries,
  }) {
    final guestCounts = <String, int>{};
    final genreCounts = <String, ({String label, int count})>{};
    var skipped = 0;
    for (final e in entries) {
      if (e.wasSkipped) skipped++;
      final gName = e.guestName.trim().isEmpty ? 'Unknown' : e.guestName.trim();
      guestCounts[gName] = (guestCounts[gName] ?? 0) + 1;
      final rawGenre = e.genre.trim();
      if (rawGenre.isNotEmpty) {
        final key = rawGenre.toLowerCase();
        final prev = genreCounts[key];
        genreCounts[key] =
            (label: prev?.label ?? rawGenre, count: (prev?.count ?? 0) + 1);
      }
    }
    final topGuests = guestCounts.entries
        .map((e) => (name: e.key, count: e.value))
        .toList()
      ..sort((a, b) {
        final byCnt = b.count.compareTo(a.count);
        return byCnt != 0 ? byCnt : a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
    final topGenres = genreCounts.values
        .map((e) => (genre: e.label, count: e.count))
        .toList()
      ..sort((a, b) {
        final byCnt = b.count.compareTo(a.count);
        return byCnt != 0 ? byCnt : a.genre.toLowerCase().compareTo(b.genre.toLowerCase());
      });

    return PartyRecapStats(
      sessionStartedAtMs: sessionStartedAtMs,
      totalPlayed: entries.length,
      skippedCount: skipped,
      uniqueGuests: guestCounts.keys.where((k) => k != 'Auto-DJ').length,
      topGuests: topGuests.take(8).toList(growable: false),
      topGenres: topGenres.take(8).toList(growable: false),
      entries: entries,
    );
  }

  /// Generates an extended M3U playlist in chronological (oldest-first) order.
  String toM3u() {
    final buf = StringBuffer('#EXTM3U\n');
    final nonSkipped = entries.where((e) => !e.wasSkipped).toList();
    final ordered = (nonSkipped.isNotEmpty ? nonSkipped : entries).reversed;
    for (final e in ordered) {
      final sec = (e.durationMs / 1000).round().clamp(0, 86400);
      final artist = e.artist.trim().isEmpty ? 'Unknown Artist' : e.artist.trim();
      final title = e.title.trim().isEmpty ? 'Untitled' : e.title.trim();
      buf.writeln('#EXTINF:$sec,$artist - $title');
      buf.writeln(e.filePath);
    }
    return buf.toString();
  }

  static String _csvCell(String raw) {
    // Neutralize spreadsheet formula injection (CWE-1236) on untrusted tags/names.
    var safe = raw;
    if (safe.isNotEmpty) {
      final first = safe[0];
      if (first == '=' ||
          first == '+' ||
          first == '-' ||
          first == '@' ||
          first == '\t' ||
          first == '\r') {
        safe = "'$safe";
      }
    }
    if (safe.contains(',') ||
        safe.contains('"') ||
        safe.contains('\n') ||
        safe.contains('\r')) {
      return '"${safe.replaceAll('"', '""')}"';
    }
    return safe;
  }

  /// Generates an RFC-4180 escaped CSV export of the session history.
  String toCsv() {
    final buf = StringBuffer(
      'Played At,Title,Artist,Album,Genre,Duration,Requested By,Skipped,File Path\n',
    );
    for (final e in entries.reversed) {
      final dt = DateTime.fromMillisecondsSinceEpoch(e.startedAtMs).toIso8601String();
      final totalSec = (e.durationMs / 1000).round().clamp(0, 86400);
      final dur =
          '${(totalSec ~/ 60).toString().padLeft(2, '0')}:${(totalSec % 60).toString().padLeft(2, '0')}';
      buf.writeln(
        [
          dt,
          e.title,
          e.artist,
          e.album,
          e.genre,
          dur,
          e.guestName,
          e.wasSkipped ? 'yes' : 'no',
          e.filePath,
        ].map(_csvCell).join(','),
      );
    }
    return buf.toString();
  }

  Map<String, Object?> toJson() => {
        'sessionStartedAtMs': sessionStartedAtMs,
        'totalPlayed': totalPlayed,
        'skippedCount': skippedCount,
        'uniqueGuests': uniqueGuests,
        'topGuests':
            topGuests.map((g) => {'name': g.name, 'count': g.count}).toList(),
        'topGenres':
            topGenres.map((g) => {'genre': g.genre, 'count': g.count}).toList(),
        'entries': entries.map((e) => e.toJson()).toList(),
      };
}

/// Lifecycle state for a guest's missing-song Wish List request.
enum WishListStatus {
  pending('PENDING'),
  fetching('FETCHING'),
  queued('QUEUED'),
  failed('FAILED'),
  rejected('REJECTED');

  const WishListStatus(this.label);
  final String label;
}

/// Guest request for a song not found in the local library.
class WishListItem {
  const WishListItem({
    required this.id,
    required this.query,
    required this.guestId,
    required this.guestName,
    this.status = WishListStatus.pending,
    this.errorMessage,
    this.resolvedTrackId,
    required this.createdAtMs,
  });

  final int id;
  final String query;
  final String guestId;
  final String guestName;
  final WishListStatus status;
  final String? errorMessage;
  final String? resolvedTrackId;
  final int createdAtMs;

  WishListItem copyWith({
    WishListStatus? status,
    String? errorMessage,
    bool clearErrorMessage = false,
    String? resolvedTrackId,
  }) {
    return WishListItem(
      id: id,
      query: query,
      guestId: guestId,
      guestName: guestName,
      status: status ?? this.status,
      errorMessage:
          clearErrorMessage ? null : (errorMessage ?? this.errorMessage),
      resolvedTrackId: resolvedTrackId ?? this.resolvedTrackId,
      createdAtMs: createdAtMs,
    );
  }

  Map<String, Object?> toJson() => {
        'id': id,
        'query': query,
        'guestId': guestId,
        'guestName': guestName,
        'status': status.name,
        'errorMessage': errorMessage,
        'resolvedTrackId': resolvedTrackId,
        'createdAtMs': createdAtMs,
      };
}

/// Guest-uploaded photo displayed softly on the Stage View Photo Wall.
class PartyPhoto {
  const PartyPhoto({
    required this.id,
    required this.filePath,
    this.caption = '',
    required this.guestId,
    required this.guestName,
    this.approved = true,
    required this.createdAtMs,
  });

  final String id;
  final String filePath;
  final String caption;
  final String guestId;
  final String guestName;
  final bool approved;
  final int createdAtMs;

  PartyPhoto copyWith({bool? approved, String? caption}) => PartyPhoto(
        id: id,
        filePath: filePath,
        caption: caption ?? this.caption,
        guestId: guestId,
        guestName: guestName,
        approved: approved ?? this.approved,
        createdAtMs: createdAtMs,
      );

  Map<String, Object?> toJson() => {
        'id': id,
        'url': '/api/photos/$id/image',
        'caption': caption,
        'guestId': guestId,
        'guestName': guestName,
        'approved': approved,
        'createdAtMs': createdAtMs,
      };
}

/// Live emoji reaction emitted by guests and floated across `/stage`.
class StageReactionEvent {
  const StageReactionEvent({
    required this.emoji,
    required this.guestName,
    required this.timestampMs,
  });

  final String emoji;
  final String guestName;
  final int timestampMs;

  static const List<String> allowedEmojis = ['🔥', '❤️', '🙌', '💃', '🎉', '👏'];
}

/// Synthesized short soundboard jingles triggered from `/host` or Kiosk Settings.
enum SoundboardJingleId {
  chime('Chime'),
  fanfare('Fanfare'),
  drumroll('Drumroll'),
  airhorn('Party Horn');

  const SoundboardJingleId(this.label);
  final String label;
}
