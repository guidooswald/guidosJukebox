import 'track.dart';

/// An entry in the collaborative dynamic playlist queue.
class QueueEntry {
  const QueueEntry({
    required this.id,
    required this.track,
    required this.guestId,
    required this.guestName,
    required this.roundIndex,
    required this.voteScore,
    required this.voterIds,
    required this.isAutoDj,
    required this.createdAtMs,
    this.dedication,
  });

  final String id;
  final Track track;
  final String guestId;
  final String guestName;
  final int roundIndex;
  final int voteScore;
  final Set<String> voterIds;
  final bool isAutoDj;
  final int createdAtMs;
  final String? dedication;

  QueueEntry copyWith({
    Track? track,
    String? guestName,
    int? roundIndex,
    int? voteScore,
    Set<String>? voterIds,
    String? dedication,
  }) {
    return QueueEntry(
      id: id,
      track: track ?? this.track,
      guestId: guestId,
      guestName: guestName ?? this.guestName,
      roundIndex: roundIndex ?? this.roundIndex,
      voteScore: voteScore ?? this.voteScore,
      voterIds: voterIds ?? this.voterIds,
      isAutoDj: isAutoDj,
      createdAtMs: createdAtMs,
      dedication: dedication ?? this.dedication,
    );
  }

  Map<String, Object?> toJson({String? viewerGuestId}) => {
        'id': id,
        'track': track.toJson(),
        'guestId': guestId,
        'guestName': guestName,
        'roundIndex': roundIndex,
        'voteScore': voteScore,
        'hasVoted': viewerGuestId != null && voterIds.contains(viewerGuestId),
        'isOwn': viewerGuestId != null && !isAutoDj && guestId == viewerGuestId,
        'isAutoDj': isAutoDj,
        'createdAtMs': createdAtMs,
        'dedication': dedication,
      };
}
