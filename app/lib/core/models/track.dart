/// Source origin of an indexed audio track.
enum TrackSourceType {
  local,
  guestSession,
  guestPermanent,
}

/// Immutable domain model representing a track in the jukebox library.
class Track {
  const Track({
    required this.id,
    required this.filePath,
    required this.title,
    required this.artist,
    required this.album,
    required this.genre,
    required this.durationMs,
    this.artworkPath,
    this.embeddedLyrics,
    this.replayGainDb = 0.0,
    this.fadeInCueMs = 0,
    this.fadeOutCueMs,
    this.sourceType = TrackSourceType.local,
    this.fileMtimeMs = 0,
    required this.addedAtMs,
  });

  final String id;
  final String filePath;
  final String title;
  final String artist;
  final String album;
  final String genre;
  final int durationMs;
  final String? artworkPath;
  final String? embeddedLyrics;
  final double replayGainDb;
  final int fadeInCueMs;
  final int? fadeOutCueMs;
  final TrackSourceType sourceType;
  final int fileMtimeMs;
  final int addedAtMs;

  bool get hasEmbeddedLyrics =>
      embeddedLyrics != null && embeddedLyrics!.trim().isNotEmpty;

  String get displaySubtitle {
    if (album.isNotEmpty) {
      return '$artist • $album';
    }
    return artist;
  }

  Track copyWith({
    String? artworkPath,
    bool clearArtworkPath = false,
    String? embeddedLyrics,
  }) {
    return Track(
      id: id,
      filePath: filePath,
      title: title,
      artist: artist,
      album: album,
      genre: genre,
      durationMs: durationMs,
      artworkPath: clearArtworkPath ? null : (artworkPath ?? this.artworkPath),
      embeddedLyrics: embeddedLyrics ?? this.embeddedLyrics,
      replayGainDb: replayGainDb,
      fadeInCueMs: fadeInCueMs,
      fadeOutCueMs: fadeOutCueMs,
      sourceType: sourceType,
      fileMtimeMs: fileMtimeMs,
      addedAtMs: addedAtMs,
    );
  }

  Map<String, Object?> toJson() => {
        'id': id,
        'title': title,
        'artist': artist,
        'album': album,
        'genre': genre,
        'durationMs': durationMs,
        'hasArtwork': artworkPath != null && artworkPath!.isNotEmpty,
        'artworkKey': (artworkPath == null || artworkPath!.isEmpty)
            ? ''
            : artworkPath!.hashCode.toRadixString(36),
        'sourceType': sourceType.name,
      };
}
