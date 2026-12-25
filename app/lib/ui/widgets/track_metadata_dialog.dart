import 'dart:io';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../audio/dual_deck_orchestrator.dart';
import '../../core/models/track.dart';
import '../../data/jukebox_database.dart';
import '../../domain/artwork_resolver.dart';
import '../../domain/duplicate_finder.dart';
import '../core/jukebox_themes.dart';
import '../core/turntable_icon_painter.dart';
import '../core/window_controls.dart';
import 'artwork_search_dialog.dart';

/// Right-click metadata inspector dialog with full path, File Explorer reveal, and artwork search.
class TrackMetadataDialog extends StatefulWidget {
  const TrackMetadataDialog({
    super.key,
    required this.track,
    required this.database,
    this.orchestrator,
  });

  final Track track;
  final JukeboxDatabase database;
  final DualDeckOrchestrator? orchestrator;

  @override
  State<TrackMetadataDialog> createState() => _TrackMetadataDialogState();
}

class _TrackMetadataDialogState extends State<TrackMetadataDialog> {
  late Track _track;
  bool _fileExists = false;
  int? _fileSizeBytes;
  DateTime? _modifiedAt;
  AudioMetadata? _liveMeta;
  String _lyricsStatus = 'Not fetched';
  bool _copiedPath = false;
  String? _statusMessage;
  bool _statusIsError = false;
  bool _hasEmbeddedArtwork = false;
  bool _applyingEmbeddedArt = false;
  List<DuplicateTrackInfo> _duplicates = const [];

  @override
  void initState() {
    super.initState();
    _track = widget.database.getTrackById(widget.track.id) ?? widget.track;
    _loadMetadata();
  }

  void _loadMetadata() {
    final track = _track;
    final file = File(track.filePath);
    _fileExists = false;
    _fileSizeBytes = null;
    _modifiedAt = null;
    _liveMeta = null;
    _lyricsStatus = 'Not fetched';

    try {
      if (file.existsSync()) {
        _fileExists = true;
        final stat = file.statSync();
        _fileSizeBytes = stat.size;
        _modifiedAt = stat.modified;
        try {
          _liveMeta = readMetadata(file, getImage: false);
        } catch (_) {
          // Keep indexed DB fields if live tag parsing fails.
        }
      }
    } catch (_) {
      _fileExists = false;
    }

    final cachedLyrics = widget.database.getCachedLyrics(track.id);
    if (cachedLyrics != null && cachedLyrics.hasLyrics) {
      _lyricsStatus = cachedLyrics.sourceLabel;
    } else if (track.embeddedLyrics != null &&
        track.embeddedLyrics!.trim().isNotEmpty) {
      _lyricsStatus = 'Embedded';
    } else if (cachedLyrics != null) {
      _lyricsStatus = 'None found';
    }

    _duplicates = widget.database.getDuplicatesForTrack(track.id);
    if (widget.orchestrator != null) {
      _hasEmbeddedArtwork =
          widget.orchestrator!.artworkResolver.hasEmbeddedArtwork(track);
    } else {
      try {
        final file = File(track.filePath);
        _hasEmbeddedArtwork = file.existsSync() &&
            readMetadata(file, getImage: true)
                .pictures
                .any((pic) => pic.bytes.length >= 128);
      } catch (_) {
        _hasEmbeddedArtwork = false;
      }
    }
  }

  Future<void> _copyPath() async {
    await Clipboard.setData(ClipboardData(text: _track.filePath));
    if (!mounted) return;
    setState(() {
      _copiedPath = true;
      _statusMessage = null;
    });
    Future<void>.delayed(const Duration(seconds: 2), () {
      if (mounted) {
        setState(() => _copiedPath = false);
      }
    });
  }

  Future<void> _revealInExplorer() async {
    if (!_fileExists) {
      setState(() {
        _statusIsError = true;
        _statusMessage = 'File does not exist at this path.';
      });
      return;
    }
    final ok = await WindowControls.revealInExplorer(_track.filePath);
    if (!mounted) return;
    if (!ok) {
      setState(() {
        _statusIsError = true;
        _statusMessage = 'Could not open File Explorer for this file.';
      });
    }
  }

  void _swapToDuplicate(DuplicateTrackInfo target) {
    final prevId = _track.id;
    final ok = widget.orchestrator != null
        ? widget.orchestrator!.swapPreferredDuplicate(
            fromTrackId: prevId,
            toTrackId: target.track.id,
          )
        : widget.database.swapPreferredDuplicate(
            targetTrackId: target.track.id,
          );
    if (!ok) {
      setState(() {
        _statusIsError = true;
        _statusMessage = 'Could not swap to the selected version.';
      });
      return;
    }
    final refreshed = widget.database.getTrackById(target.track.id) ?? target.track;
    setState(() {
      _track = refreshed;
      _loadMetadata();
      _statusIsError = false;
      _statusMessage =
          'Swapped active version to ${p.extension(refreshed.filePath).replaceFirst('.', '').toUpperCase()} (${_formatShortSize(target.fileSizeBytes)}).';
    });
  }

  static String _formatShortSize(int bytes) {
    if (bytes <= 0) return 'Unknown size';
    final mb = bytes / (1024 * 1024);
    if (mb >= 1.0) return '${mb.toStringAsFixed(2)} MB';
    return '${(bytes / 1024.0).toStringAsFixed(1)} KB';
  }

  Future<void> _openArtworkSearch() async {
    final orchestrator = widget.orchestrator;
    if (orchestrator == null) return;
    await showDialog<String>(
      context: context,
      builder: (_) => ArtworkSearchDialog(
        track: _track,
        artworkResolver: orchestrator.artworkResolver,
        onArtworkApplied: (newPath) {
          orchestrator.applyTrackArtwork(_track.id, newPath);
          if (!mounted) return;
          setState(() {
            _track = _track.copyWith(artworkPath: newPath);
            _statusMessage = null;
          });
        },
      ),
    );
  }

  Future<void> _useEmbeddedArtwork() async {
    final orchestrator = widget.orchestrator;
    if (orchestrator == null || _applyingEmbeddedArt) return;
    setState(() {
      _applyingEmbeddedArt = true;
      _statusMessage = null;
      _statusIsError = false;
    });

    final res = await orchestrator.artworkResolver.useEmbeddedArtwork(_track);
    if (!mounted) return;
    if (res.path == null) {
      setState(() {
        _applyingEmbeddedArt = false;
        _statusIsError = true;
        _statusMessage =
            res.error ?? 'No embedded artwork found in this audio file.';
      });
      return;
    }

    orchestrator.applyTrackArtwork(_track.id, res.path!);
    setState(() {
      _applyingEmbeddedArt = false;
      _track = _track.copyWith(artworkPath: res.path!);
      _hasEmbeddedArtwork = true;
      _statusIsError = false;
      _statusMessage = 'Applied embedded artwork from audio file (pinned).';
    });
  }

  @override
  Widget build(BuildContext context) {
    final pal = context.palette;
    final track = _track;
    final meta = _liveMeta;

    final ext = p.extension(track.filePath).replaceFirst('.', '').toUpperCase();
    final formatLabel = ext.isEmpty ? 'AUDIO' : ext;
    final effectiveGenre = (meta?.genres.isNotEmpty ?? false)
        ? meta!.genres.join(', ')
        : (track.genre.isNotEmpty ? track.genre : '—');
    final yearText = meta?.year != null ? '${meta!.year!.year}' : '—';
    final trackNumText = _formatTrackNumber(meta);
    final durationMs = (meta?.duration?.inMilliseconds ?? 0) > 0
        ? meta!.duration!.inMilliseconds
        : track.durationMs;
    final durationText = durationMs > 0 ? _formatDuration(durationMs) : '—';
    final bitrateText = _formatBitrate(meta?.bitrate);
    final sampleRateText = _formatSampleRate(meta?.sampleRate);
    final fileSizeText = _fileSizeBytes != null
        ? _formatFileSize(_fileSizeBytes!)
        : (_fileExists ? 'Unknown' : 'Missing file');
    final modifiedText =
        _modifiedAt != null ? _formatDateTime(_modifiedAt!) : '—';
    final replayGainText = '${track.replayGainDb.toStringAsFixed(1)} dB';
    final sourceText = switch (track.sourceType) {
      TrackSourceType.local => 'Local Library',
      TrackSourceType.guestSession => 'Guest Upload (Session)',
      TrackSourceType.guestPermanent => 'Guest Upload (Permanent)',
    };

    final rows = <(String, String)>[
      ('Title', track.title),
      ('Artist', track.artist),
      ('Album', track.album.isNotEmpty ? track.album : '—'),
      ('Genre', effectiveGenre),
      ('Year', yearText),
      ('Track #', trackNumText),
      ('Duration', durationText),
      ('Format', formatLabel),
      ('Bitrate', bitrateText),
      ('Sample Rate', sampleRateText),
      ('File Size', fileSizeText),
      ('Modified', modifiedText),
      ('ReplayGain', replayGainText),
      ('Source', sourceText),
      ('Artwork', ArtworkResolver.describeArtworkSource(track.artworkPath)),
      ('Lyrics', _lyricsStatus),
    ];

    return Dialog(
      backgroundColor: pal.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: pal.border),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640, maxHeight: 680),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildArtwork(pal, track, 64),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: pal.accent.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(5),
                                border: Border.all(color: pal.accent),
                              ),
                              child: Text(
                                formatLabel,
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontFamily: 'monospace',
                                  fontWeight: FontWeight.w700,
                                  color: pal.accent,
                                ),
                              ),
                            ),
                            if (!_fileExists) ...[
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: pal.danger.withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(5),
                                  border: Border.all(color: pal.danger),
                                ),
                                child: Text(
                                  'FILE MISSING',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontFamily: 'monospace',
                                    fontWeight: FontWeight.w700,
                                    color: pal.danger,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 6),
                        SelectableText(
                          track.title,
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            color: pal.textPrimary,
                            letterSpacing: -0.2,
                          ),
                        ),
                        const SizedBox(height: 2),
                        SelectableText(
                          track.displaySubtitle,
                          style: TextStyle(
                            fontSize: 13,
                            color: pal.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: Icon(Icons.close, size: 18, color: pal.textMuted),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Divider(height: 1, color: pal.border),
              const SizedBox(height: 12),
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final row in rows)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              SizedBox(
                                width: 112,
                                child: Text(
                                  row.$1.toUpperCase(),
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontFamily: 'monospace',
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 0.4,
                                    color: pal.textMuted,
                                  ),
                                ),
                              ),
                              Expanded(
                                child: SelectableText(
                                  row.$2,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: pal.textPrimary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      const SizedBox(height: 12),
                      Text(
                        'FULL FILE PATH',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontFamily: 'monospace',
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.4,
                          color: pal.textMuted,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Container(
                        padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
                        decoration: BoxDecoration(
                          color: pal.canvas,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: pal.border),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: SelectableText(
                                track.filePath,
                                style: TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 11.5,
                                  color: pal.textPrimary,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            IconButton(
                              tooltip: _copiedPath ? 'Copied' : 'Copy Path',
                              onPressed: _copyPath,
                              icon: Icon(
                                _copiedPath ? Icons.check : Icons.copy,
                                size: 16,
                                color:
                                    _copiedPath ? pal.accent : pal.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (_duplicates.length >= 2) ...[
                        const SizedBox(height: 16),
                        Text(
                          'DUPLICATE VERSIONS (${_duplicates.length})',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontFamily: 'monospace',
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.4,
                            color: pal.textMuted,
                          ),
                        ),
                        const SizedBox(height: 8),
                        for (final dup in _duplicates)
                          _buildDuplicateVersionCard(pal, dup),
                      ],
                      if (_statusMessage != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          _statusMessage!,
                          style: TextStyle(
                            fontSize: 12,
                            color: _statusIsError ? pal.danger : pal.accent,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        FilledButton.icon(
                          onPressed: _revealInExplorer,
                          icon: const Icon(Icons.folder_open, size: 16),
                          label: const Text('Show in File Explorer'),
                        ),
                        if (widget.orchestrator != null) ...[
                          OutlinedButton.icon(
                            onPressed: () {
                              final excluded = widget.orchestrator!
                                  .toggleTrackDoNotPlay(_track);
                              if (mounted) {
                                setState(() {
                                  _statusIsError = false;
                                  _statusMessage = excluded
                                      ? 'Added to Do Not Play list.'
                                      : 'Removed from Do Not Play list.';
                                });
                              }
                            },
                            icon: Icon(
                              widget.orchestrator!.isTrackExcluded(_track.id)
                                  ? Icons.check_circle_outline
                                  : Icons.block,
                              size: 16,
                            ),
                            label: Text(
                              widget.orchestrator!.isTrackExcluded(_track.id)
                                  ? 'Allow Song'
                                  : 'Do Not Play',
                            ),
                          ),
                          OutlinedButton.icon(
                            onPressed: _openArtworkSearch,
                            icon: const Icon(
                              Icons.image_search_outlined,
                              size: 16,
                            ),
                            label: const Text('Search Artwork'),
                          ),
                          Tooltip(
                            message: _hasEmbeddedArtwork
                                ? 'Restore and pin the cover embedded in this audio file'
                                : 'No embedded cover image in this audio file',
                            child: OutlinedButton.icon(
                              onPressed:
                                  (_hasEmbeddedArtwork && !_applyingEmbeddedArt)
                                      ? _useEmbeddedArtwork
                                      : null,
                              icon: const Icon(Icons.album_outlined, size: 16),
                              label: const Text('Use Embedded Artwork'),
                            ),
                          ),
                        ],
                        OutlinedButton.icon(
                          onPressed: _copyPath,
                          icon: Icon(
                            _copiedPath ? Icons.check : Icons.copy,
                            size: 16,
                          ),
                          label: Text(_copiedPath ? 'Copied' : 'Copy Path'),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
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

  Widget _buildDuplicateVersionCard(
    JukeboxPalette pal,
    DuplicateTrackInfo dup,
  ) {
    final ext = p
        .extension(dup.track.filePath)
        .replaceFirst('.', '')
        .toUpperCase();
    final isCurrent = dup.track.id == _track.id;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: pal.canvas,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: dup.isPrimary ? pal.accent : pal.border),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 1.5,
                      ),
                      decoration: BoxDecoration(
                        color: dup.isPrimary
                            ? pal.accent.withValues(alpha: 0.16)
                            : pal.raised,
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(
                          color: dup.isPrimary ? pal.accent : pal.border,
                        ),
                      ),
                      child: Text(
                        dup.isPrimary ? 'ACTIVE' : 'ALTERNATE',
                        style: TextStyle(
                          fontSize: 9.5,
                          fontFamily: 'monospace',
                          fontWeight: FontWeight.w700,
                          color: dup.isPrimary ? pal.accent : pal.textSecondary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      [
                        ext.isEmpty ? 'AUDIO' : ext,
                        if (dup.bitrateKbps > 0) '${dup.bitrateKbps} kbps',
                        _formatShortSize(dup.fileSizeBytes),
                        _formatDuration(dup.track.durationMs),
                      ].join(' • '),
                      style: TextStyle(
                        fontSize: 11,
                        fontFamily: 'monospace',
                        color: pal.textSecondary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  dup.track.filePath,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    fontFamily: 'monospace',
                    color: pal.textMuted,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Show in File Explorer',
            icon: Icon(Icons.folder_open, size: 16, color: pal.textSecondary),
            onPressed: () =>
                WindowControls.revealInExplorer(dup.track.filePath),
          ),
          if (!isCurrent)
            OutlinedButton(
              onPressed: () => _swapToDuplicate(dup),
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                minimumSize: const Size(0, 28),
                visualDensity: VisualDensity.compact,
              ),
              child: const Text(
                'Swap to This Version',
                style: TextStyle(fontSize: 11),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildArtwork(JukeboxPalette pal, Track track, double size) {
    final path = track.artworkPath;
    if (path != null && File(path).existsSync()) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Image.file(
          File(path),
          width: size,
          height: size,
          fit: BoxFit.cover,
        ),
      );
    }
    return Container(
      width: size,
      height: size,
      padding: EdgeInsets.all(size * 0.14),
      decoration: BoxDecoration(
        color: pal.raised,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: pal.border),
      ),
      child: TurntableIcon(
        size: size * 0.72,
        isDark: pal.isDark,
        accentColor: pal.accent,
      ),
    );
  }

  static String _formatTrackNumber(AudioMetadata? meta) {
    if (meta == null) return '—';
    final parts = <String>[];
    if (meta.trackNumber != null && meta.trackNumber! > 0) {
      parts.add(
        meta.trackTotal != null && meta.trackTotal! > 0
            ? '${meta.trackNumber}/${meta.trackTotal}'
            : '${meta.trackNumber}',
      );
    }
    if (meta.discNumber != null && meta.discNumber! > 0) {
      parts.add(
        meta.totalDisc != null && meta.totalDisc! > 0
            ? 'Disc ${meta.discNumber}/${meta.totalDisc}'
            : 'Disc ${meta.discNumber}',
      );
    }
    return parts.isEmpty ? '—' : parts.join(' • ');
  }

  static String _formatDuration(int ms) {
    final totalSec = (ms / 1000).floor().clamp(0, 86400);
    final m = (totalSec ~/ 60).toString().padLeft(2, '0');
    final s = (totalSec % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  static String _formatBitrate(int? bitrate) {
    if (bitrate == null || bitrate <= 0) return '—';
    final kbps = bitrate >= 10000 ? (bitrate / 1000).round() : bitrate;
    return '$kbps kbps';
  }

  static String _formatSampleRate(int? sampleRate) {
    if (sampleRate == null || sampleRate <= 0) return '—';
    final khz = sampleRate / 1000.0;
    final formatted =
        khz == khz.roundToDouble() ? khz.toInt().toString() : khz.toStringAsFixed(1);
    return '$formatted kHz';
  }

  static String _formatFileSize(int bytes) {
    final mb = bytes / (1024 * 1024);
    final raw = _formatWithCommas(bytes);
    if (mb >= 1.0) {
      return '${mb.toStringAsFixed(2)} MB ($raw B)';
    }
    final kb = bytes / 1024.0;
    return '${kb.toStringAsFixed(1)} KB ($raw B)';
  }

  static String _formatWithCommas(int value) {
    final digits = value.toString();
    final buf = StringBuffer();
    for (var i = 0; i < digits.length; i++) {
      if (i > 0 && (digits.length - i) % 3 == 0) {
        buf.write(',');
      }
      buf.write(digits[i]);
    }
    return buf.toString();
  }

  static String _formatDateTime(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    final h = dt.hour.toString().padLeft(2, '0');
    final min = dt.minute.toString().padLeft(2, '0');
    return '$y-$m-$d $h:$min';
  }
}
