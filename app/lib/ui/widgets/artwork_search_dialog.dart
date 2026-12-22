import 'package:material_ui/material_ui.dart';

import '../../core/models/track.dart';
import '../../domain/artwork_resolver.dart';
import '../core/jukebox_themes.dart';

/// Interactive cover art search dialog with editable query fields, thumbnail grid, and error reporting.
class ArtworkSearchDialog extends StatefulWidget {
  const ArtworkSearchDialog({
    super.key,
    required this.track,
    required this.artworkResolver,
    required this.onArtworkApplied,
  });

  final Track track;
  final ArtworkResolver artworkResolver;
  final ValueChanged<String> onArtworkApplied;

  @override
  State<ArtworkSearchDialog> createState() => _ArtworkSearchDialogState();
}

class _ArtworkSearchDialogState extends State<ArtworkSearchDialog> {
  late final TextEditingController _artistController;
  late final TextEditingController _titleController;
  late final TextEditingController _albumController;

  bool _isSearching = false;
  bool _hasSearched = false;
  int? _downloadingIndex;
  String? _errorMessage;
  String? _noticeMessage;
  List<ArtworkCandidate> _candidates = const [];

  @override
  void initState() {
    super.initState();
    _artistController = TextEditingController(
      text: widget.track.artist == 'Unknown Artist' ? '' : widget.track.artist,
    );
    _titleController = TextEditingController(text: widget.track.title);
    _albumController = TextEditingController(text: widget.track.album);
  }

  @override
  void dispose() {
    _artistController.dispose();
    _titleController.dispose();
    _albumController.dispose();
    super.dispose();
  }

  Future<void> _runSearch() async {
    if (_isSearching || _downloadingIndex != null) return;
    setState(() {
      _isSearching = true;
      _hasSearched = true;
      _errorMessage = null;
      _noticeMessage = null;
      _candidates = const [];
    });

    final result = await widget.artworkResolver.searchOnlineCandidates(
      artist: _artistController.text,
      title: _titleController.text,
      album: _albumController.text,
    );

    if (!mounted) return;
    setState(() {
      _isSearching = false;
      _errorMessage = result.error;
      _noticeMessage = result.notice;
      _candidates = result.candidates;
    });
  }

  Future<void> _selectCandidate(int index, ArtworkCandidate candidate) async {
    if (_downloadingIndex != null) return;
    setState(() {
      _downloadingIndex = index;
      _errorMessage = null;
    });

    final res = await widget.artworkResolver.downloadAndApplyCandidate(
      trackId: widget.track.id,
      candidate: candidate,
    );

    if (!mounted) return;
    if (res.path == null) {
      setState(() {
        _downloadingIndex = null;
        _errorMessage =
            res.error ?? 'Could not download or apply the selected cover art.';
      });
      return;
    }

    widget.onArtworkApplied(res.path!);
    Navigator.of(context).pop(res.path!);
  }

  @override
  Widget build(BuildContext context) {
    final pal = context.palette;

    return Dialog(
      backgroundColor: pal.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: pal.border),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640, maxHeight: 720),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.image_search_outlined, color: pal.accent, size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Search Cover Art',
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
                'Edit artist, title, or album before searching iTunes (Global & DE), Deezer, TheAudioDB & Cover Art Archive. Manually chosen covers are preserved automatically.',
                style: TextStyle(color: pal.textSecondary, fontSize: 12.5),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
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
                  const SizedBox(width: 10),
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
                    onPressed: (_isSearching || _downloadingIndex != null)
                        ? null
                        : _runSearch,
                    icon: _isSearching
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.search, size: 16),
                    label: const Text('Search Cover Art'),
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
                  padding: const EdgeInsets.symmetric(vertical: 36),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CircularProgressIndicator(color: pal.accent),
                        const SizedBox(height: 10),
                        Text(
                          'Searching iTunes & Cover Art Archive...',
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
                  child: GridView.builder(
                    shrinkWrap: true,
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 3,
                      crossAxisSpacing: 10,
                      mainAxisSpacing: 10,
                      childAspectRatio: 0.76,
                    ),
                    itemCount: _candidates.length,
                    itemBuilder: (context, index) {
                      final c = _candidates[index];
                      final isDownloading = _downloadingIndex == index;
                      final isBestMatch = index == 0 && c.matchScore >= 0.65;
                      final matchPct = (c.matchScore * 100).round().clamp(0, 100);

                      return InkWell(
                        onTap: () => _selectCandidate(index, c),
                        borderRadius: BorderRadius.circular(10),
                        child: Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: pal.raised,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: (isDownloading || isBestMatch)
                                  ? pal.accent
                                  : pal.border,
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(6),
                                  child: Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      Image.network(
                                        c.previewUrl,
                                        fit: BoxFit.cover,
                                        errorBuilder: (_, _, _) => Container(
                                          color: pal.canvas,
                                          child: Center(
                                            child: Icon(
                                              Icons.broken_image_outlined,
                                              color: pal.textMuted,
                                              size: 28,
                                            ),
                                          ),
                                        ),
                                      ),
                                      if (isDownloading)
                                        Container(
                                          color: pal.canvas
                                              .withValues(alpha: 0.72),
                                          child: Center(
                                            child: CircularProgressIndicator(
                                              color: pal.accent,
                                              strokeWidth: 2.5,
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                c.album.isNotEmpty ? c.album : c.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: pal.textPrimary,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              Text(
                                c.artist,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: pal.textSecondary,
                                  fontSize: 10.5,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      c.source,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: pal.textMuted,
                                        fontFamily: 'monospace',
                                        fontSize: 9.5,
                                      ),
                                    ),
                                  ),
                                  if (c.matchScore >= 0.65)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 4,
                                        vertical: 1,
                                      ),
                                      decoration: BoxDecoration(
                                        color: isBestMatch
                                            ? pal.accent.withValues(alpha: 0.16)
                                            : pal.surface,
                                        borderRadius: BorderRadius.circular(4),
                                        border: Border.all(
                                          color: isBestMatch
                                              ? pal.accent
                                              : pal.border,
                                        ),
                                      ),
                                      child: Text(
                                        isBestMatch
                                            ? 'BEST $matchPct%'
                                            : '$matchPct%',
                                        style: TextStyle(
                                          color: isBestMatch
                                              ? pal.accent
                                              : pal.textSecondary,
                                          fontFamily: 'monospace',
                                          fontSize: 8.5,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                ],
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
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  child: Center(
                    child: Text(
                      'Press "Search Cover Art" to browse matching album covers.',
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
