import 'package:material_ui/material_ui.dart';

import '../../core/models/lyrics_data.dart';
import '../../core/models/track.dart';
import '../../domain/lrc_parser.dart';
import '../../domain/lyrics_resolver.dart';
import '../core/jukebox_themes.dart';

/// Interactive LRCLIB search dialog with editable query fields and error reporting.
class LyricsSearchDialog extends StatefulWidget {
  const LyricsSearchDialog({
    super.key,
    required this.track,
    required this.lyricsResolver,
    required this.trackDurationMs,
    required this.onApplyLyrics,
  });

  final Track track;
  final LyricsResolver lyricsResolver;
  final int trackDurationMs;
  final ValueChanged<LyricsData> onApplyLyrics;

  @override
  State<LyricsSearchDialog> createState() => _LyricsSearchDialogState();
}

class _LyricsSearchDialogState extends State<LyricsSearchDialog> {
  late final TextEditingController _titleController;
  late final TextEditingController _artistController;
  late final TextEditingController _albumController;

  bool _isSearching = false;
  bool _hasSearched = false;
  String? _errorMessage;
  String? _noticeMessage;
  List<LyricsCandidate> _candidates = const [];

  @override
  void initState() {
    super.initState();
    _titleController = TextEditingController(text: widget.track.title);
    _artistController = TextEditingController(
      text: widget.track.artist == 'Unknown Artist' ? '' : widget.track.artist,
    );
    _albumController = TextEditingController(text: widget.track.album);
  }

  @override
  void dispose() {
    _titleController.dispose();
    _artistController.dispose();
    _albumController.dispose();
    super.dispose();
  }

  Future<void> _runSearch() async {
    if (_isSearching) return;
    setState(() {
      _isSearching = true;
      _hasSearched = true;
      _errorMessage = null;
      _noticeMessage = null;
      _candidates = const [];
    });

    final result = await widget.lyricsResolver.searchOnlineCandidates(
      title: _titleController.text,
      artist: _artistController.text,
      album: _albumController.text,
      targetDurationMs: widget.trackDurationMs,
    );

    if (!mounted) return;
    setState(() {
      _isSearching = false;
      _errorMessage = result.error;
      _noticeMessage = result.notice;
      _candidates = result.candidates;
    });
  }

  void _applyCandidate(LyricsCandidate candidate) {
    final rawContent =
        candidate.hasSynced ? candidate.syncedLyrics : candidate.plainLyrics;
    final parsed = LrcParser.parse(
      trackId: widget.track.id,
      source: LyricsSource.lrclib,
      rawContent: rawContent,
    );
    if (!parsed.hasLyrics) {
      setState(() {
        _errorMessage =
            'Selected result contained no usable lyric lines. Please choose another candidate.';
      });
      return;
    }
    widget.onApplyLyrics(parsed);
    Navigator.of(context).pop(parsed);
  }

  String _formatDuration(double sec) {
    final totalSec = sec.round().clamp(0, 86400);
    final m = (totalSec ~/ 60).toString().padLeft(2, '0');
    final s = (totalSec % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  String _previewSnippet(LyricsCandidate candidate) {
    final raw =
        candidate.hasSynced ? candidate.syncedLyrics : candidate.plainLyrics;
    final lines = raw
        .split(RegExp(r'\r?\n'))
        .map((line) => line.replaceAll(RegExp(r'^\[[^\]]*\]\s*'), '').trim())
        .where((line) => line.isNotEmpty)
        .take(2)
        .toList();
    return lines.join(' / ');
  }

  @override
  Widget build(BuildContext context) {
    final pal = context.palette;
    final targetSec = widget.trackDurationMs > 0
        ? widget.trackDurationMs / 1000.0
        : null;

    return Dialog(
      backgroundColor: pal.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: pal.border),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620, maxHeight: 680),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.lyrics_outlined, color: pal.accent, size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Search Lyrics (LRCLIB)',
                      style: TextStyle(
                        color: pal.textPrimary,
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: Icon(Icons.close, size: 18, color: pal.textMuted),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'Edit the fields below before searching if the track tags contain extra text (like "Remastered" or "Feat.").',
                style: TextStyle(color: pal.textSecondary, fontSize: 12.5),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _titleController,
                      textInputAction: TextInputAction.search,
                      onSubmitted: (_) => _runSearch(),
                      decoration: InputDecoration(
                        labelText: 'Title',
                        filled: true,
                        fillColor: pal.raised,
                        isDense: true,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _artistController,
                      textInputAction: TextInputAction.search,
                      onSubmitted: (_) => _runSearch(),
                      decoration: InputDecoration(
                        labelText: 'Artist',
                        filled: true,
                        fillColor: pal.raised,
                        isDense: true,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _albumController,
                      textInputAction: TextInputAction.search,
                      onSubmitted: (_) => _runSearch(),
                      decoration: InputDecoration(
                        labelText: 'Album (optional)',
                        filled: true,
                        fillColor: pal.raised,
                        isDense: true,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  FilledButton.icon(
                    onPressed: _isSearching ? null : _runSearch,
                    icon: _isSearching
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.search, size: 16),
                    label: const Text('Search LRCLIB'),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 14,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              if (_errorMessage != null) ...[
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: pal.danger.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: pal.danger.withValues(alpha: 0.7)),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.error_outline, color: pal.danger, size: 18),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _errorMessage!,
                          style: TextStyle(
                            color: pal.textPrimary,
                            fontSize: 12.5,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
              ] else if (_noticeMessage != null) ...[
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    color: pal.accent.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: pal.accent.withValues(alpha: 0.45),
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.info_outline, color: pal.accent, size: 16),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _noticeMessage!,
                          style: TextStyle(
                            color: pal.textPrimary,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
              ],
              if (_isSearching)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 32),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CircularProgressIndicator(color: pal.accent),
                        const SizedBox(height: 10),
                        Text(
                          'Searching LRCLIB...',
                          style: TextStyle(
                            color: pal.textSecondary,
                            fontSize: 12.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              else if (_candidates.isNotEmpty)
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: _candidates.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      final c = _candidates[index];
                      final diffSec = (targetSec != null && c.durationSec != null)
                          ? (c.durationSec! - targetSec)
                          : null;
                      final diffLabel = diffSec != null
                          ? '${diffSec >= 0 ? '+' : ''}${diffSec.toStringAsFixed(0)}s'
                          : null;
                      final snippet = _previewSnippet(c);

                      return InkWell(
                        onTap: () => _applyCandidate(c),
                        borderRadius: BorderRadius.circular(10),
                        child: Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: pal.raised,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: pal.border),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Flexible(
                                          child: Text(
                                            c.trackName,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              color: pal.textPrimary,
                                              fontSize: 13.5,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 1.5,
                                          ),
                                          decoration: BoxDecoration(
                                            color: c.hasSynced
                                                ? pal.accent
                                                    .withValues(alpha: 0.16)
                                                : pal.surface,
                                            borderRadius:
                                                BorderRadius.circular(4),
                                            border: Border.all(
                                              color: c.hasSynced
                                                  ? pal.accent
                                                  : pal.border,
                                            ),
                                          ),
                                          child: Text(
                                            c.hasSynced ? 'SYNCED' : 'PLAIN',
                                            style: TextStyle(
                                              fontSize: 9.5,
                                              fontFamily: 'monospace',
                                              fontWeight: FontWeight.w700,
                                              color: c.hasSynced
                                                  ? pal.accent
                                                  : pal.textSecondary,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 3),
                                    Row(
                                      children: [
                                        Flexible(
                                          child: Text(
                                            [
                                              if (c.artistName.isNotEmpty)
                                                c.artistName,
                                              if (c.albumName.isNotEmpty)
                                                c.albumName,
                                            ].join(' • '),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              color: pal.textSecondary,
                                              fontSize: 12,
                                            ),
                                          ),
                                        ),
                                        if (c.durationSec != null) ...[
                                          const SizedBox(width: 8),
                                          Text(
                                            _formatDuration(c.durationSec!),
                                            style: TextStyle(
                                              fontFamily: 'monospace',
                                              fontSize: 11,
                                              color: pal.textMuted,
                                            ),
                                          ),
                                        ],
                                        if (diffLabel != null) ...[
                                          const SizedBox(width: 5),
                                          Text(
                                            '($diffLabel)',
                                            style: TextStyle(
                                              fontFamily: 'monospace',
                                              fontSize: 11,
                                              color: diffSec!.abs() <= 4.0
                                                  ? pal.accent
                                                  : pal.textMuted,
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                    if (snippet.isNotEmpty) ...[
                                      const SizedBox(height: 6),
                                      Text(
                                        snippet,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: pal.textMuted,
                                          fontSize: 11.5,
                                          fontStyle: FontStyle.italic,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              const SizedBox(width: 10),
                              OutlinedButton(
                                onPressed: () => _applyCandidate(c),
                                style: OutlinedButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 8,
                                  ),
                                ),
                                child: const Text(
                                  'Use',
                                  style: TextStyle(fontSize: 12),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                )
              else if (!_hasSearched)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 20),
                  child: Center(
                    child: Text(
                      'Press "Search LRCLIB" to find synced or plain lyrics.',
                      style: TextStyle(color: pal.textMuted, fontSize: 12.5),
                    ),
                  ),
                ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Close'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
