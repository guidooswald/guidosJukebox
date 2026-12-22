import 'package:material_ui/material_ui.dart';

import '../../audio/dual_deck_orchestrator.dart';
import '../../data/jukebox_database.dart';
import '../../data/library_scanner.dart';
import '../core/jukebox_themes.dart';
import 'database_maintenance_dialog.dart';
import 'duplicate_finder_dialog.dart';

/// Host Settings & PIN Administration Dialog.
class HostSettingsDialog extends StatefulWidget {
  const HostSettingsDialog({
    super.key,
    required this.orchestrator,
    required this.database,
    required this.scanner,
  });

  final DualDeckOrchestrator orchestrator;
  final JukeboxDatabase database;
  final LibraryScanner scanner;

  @override
  State<HostSettingsDialog> createState() => _HostSettingsDialogState();
}

class _HostSettingsDialogState extends State<HostSettingsDialog> {
  final TextEditingController _pinController = TextEditingController();
  String? _pinError;

  String _formatCooldownLabel(int minutes) {
    if (minutes <= 0) return 'Off';
    final h = minutes ~/ 60;
    final m = minutes % 60;
    if (h > 0 && m > 0) return '${h}h ${m}m';
    if (h > 0) return '${h}h';
    return '${m}m';
  }

  Widget _buildReplayCooldownSetting(JukeboxPalette p, int cooldownMinutes) {
    final sliderVal = cooldownMinutes.clamp(0, 360).toDouble();
    const presets = [0, 30, 60, 120, 240, 360];
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Block Recently Played Songs',
                  style: TextStyle(
                    color: p.textPrimary,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              Text(
                _formatCooldownLabel(cooldownMinutes),
                style: TextStyle(
                  color: cooldownMinutes > 0 ? p.accent : p.textMuted,
                  fontFamily: 'monospace',
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            'Block guests and kiosk from re-adding songs until the cooldown timer expires',
            style: TextStyle(color: p.textSecondary, fontSize: 12),
          ),
          Slider(
            value: sliderVal,
            min: 0,
            max: 360,
            divisions: 24,
            label: _formatCooldownLabel(cooldownMinutes),
            onChanged: (v) =>
                widget.orchestrator.setReplayCooldownMinutes(v.round()),
          ),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final preset in presets)
                ChoiceChip(
                  label: Text(
                    _formatCooldownLabel(preset),
                    style: const TextStyle(fontSize: 11.5),
                  ),
                  selected: cooldownMinutes == preset,
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) =>
                      widget.orchestrator.setReplayCooldownMinutes(preset),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildAutoDjGenreSelector(JukeboxPalette p, String? preferredGenre) {
    final genreCounts = widget.database.getGenreCounts();
    String? matchedValue;
    if (preferredGenre != null && preferredGenre.trim().isNotEmpty) {
      final target = preferredGenre.trim().toLowerCase();
      for (final g in genreCounts) {
        if (g.genre.toLowerCase() == target) {
          matchedValue = g.genre;
          break;
        }
      }
      matchedValue ??= preferredGenre.trim();
    }

    final hasMissingCustom = matchedValue != null &&
        !genreCounts.any((g) => g.genre == matchedValue);

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Auto-DJ Preferred Genre',
            style: TextStyle(
              color: p.textPrimary,
              fontSize: 13.5,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(
                    color: p.raised,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: p.border),
                  ),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String?>(
                      value: matchedValue,
                      isExpanded: true,
                      menuMaxHeight: 320,
                      dropdownColor: p.surface,
                      style: TextStyle(color: p.textPrimary, fontSize: 13),
                      items: [
                        const DropdownMenuItem<String?>(
                          value: null,
                          child: Text('Any Genre (All Tracks)'),
                        ),
                        if (hasMissingCustom)
                          DropdownMenuItem<String?>(
                            value: matchedValue,
                            child: Text('$matchedValue (0)'),
                          ),
                        for (final g in genreCounts)
                          DropdownMenuItem<String?>(
                            value: g.genre,
                            child: Text(
                              '${g.genre} (${g.count})',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: widget.orchestrator.setAutoDjPreferredGenre,
                    ),
                  ),
                ),
              ),
              if (matchedValue != null) ...[
                const SizedBox(width: 6),
                IconButton(
                  tooltip: 'Clear preferred genre',
                  icon: Icon(Icons.close, size: 18, color: p.textMuted),
                  onPressed: () =>
                      widget.orchestrator.setAutoDjPreferredGenre(null),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _pinController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return ListenableBuilder(
      listenable: widget.orchestrator,
      builder: (context, _) {
        final snap = widget.orchestrator.snapshot;
        return AlertDialog(
          title: Row(
            children: [
              Icon(
                snap.hostPinUnlocked ? Icons.tune : Icons.lock_outline,
                color: p.accent,
              ),
              const SizedBox(width: 10),
              Text(
                'Jukebox Settings & Host PIN',
                style: TextStyle(
                  color: p.textPrimary,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          content: SizedBox(
            width: 550,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (!snap.canHostControl) ...[
                    Text(
                      'Host controls are locked. Enter PIN to unlock:',
                      style: TextStyle(color: p.textSecondary, fontSize: 13),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _pinController,
                            obscureText: true,
                            decoration: InputDecoration(
                              hintText: 'Enter Host PIN',
                              errorText: _pinError,
                              filled: true,
                              fillColor: p.raised,
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(8),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        FilledButton(
                          onPressed: () {
                            final ok = widget.orchestrator.unlockHostPin(
                              _pinController.text.trim(),
                            );
                            if (!ok) {
                              setState(() => _pinError = 'Incorrect PIN');
                            } else {
                              _pinController.clear();
                              setState(() => _pinError = null);
                            }
                          },
                          child: const Text('Unlock'),
                        ),
                      ],
                    ),
                  ] else ...[
                    Text(
                      'Blendover Crossfade Duration: ${snap.blendDurationSec.toStringAsFixed(1)}s',
                      style: TextStyle(
                        color: p.textPrimary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Slider(
                      value: snap.blendDurationSec.clamp(2.0, 16.0),
                      min: 2.0,
                      max: 16.0,
                      divisions: 28,
                      label: '${snap.blendDurationSec.toStringAsFixed(1)}s',
                      onChanged: widget.orchestrator.setBlendDuration,
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Beat-Aware Blendover'),
                      subtitle: const Text(
                        'Avoids mixing beat-on-beat and dynamically adjusts crossfade time (up to +100% max)',
                      ),
                      value: snap.beatDetectionEnabled,
                      onChanged: widget.orchestrator.setBeatDetectionEnabled,
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Cut Long Silence'),
                      subtitle: Text(
                        'Automatically trims leading/trailing silence and skips silent gaps longer than ${snap.silenceMinDurationSec.toStringAsFixed(1)}s',
                      ),
                      value: snap.silenceCutEnabled,
                      onChanged: widget.orchestrator.setSilenceCutEnabled,
                    ),
                    if (snap.silenceCutEnabled)
                      Padding(
                        padding: const EdgeInsets.only(left: 16, bottom: 8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    'Max Silence Duration',
                                    style: TextStyle(
                                      color: p.textSecondary,
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                                Text(
                                  '${snap.silenceMinDurationSec.toStringAsFixed(1)}s',
                                  style: TextStyle(
                                    color: p.accent,
                                    fontFamily: 'monospace',
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                            Slider(
                              value: snap.silenceMinDurationSec.clamp(0.5, 10.0),
                              min: 0.5,
                              max: 10.0,
                              divisions: 19,
                              label:
                                  '${snap.silenceMinDurationSec.toStringAsFixed(1)}s',
                              onChanged:
                                  widget.orchestrator.setSilenceMinDurationSec,
                            ),
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    'Silence Threshold',
                                    style: TextStyle(
                                      color: p.textSecondary,
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                                Text(
                                  '${snap.silenceThresholdDb.round()} dB',
                                  style: TextStyle(
                                    color: p.accent,
                                    fontFamily: 'monospace',
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                            Slider(
                              value: snap.silenceThresholdDb.clamp(-65.0, -20.0),
                              min: -65.0,
                              max: -20.0,
                              divisions: 45,
                              label: '${snap.silenceThresholdDb.round()} dB',
                              onChanged:
                                  widget.orchestrator.setSilenceThresholdDb,
                            ),
                            Text(
                              'Lower dB = stricter (only very quiet audio counts as silence); higher dB = cuts quieter passages.',
                              style: TextStyle(
                                color: p.textMuted,
                                fontSize: 11,
                              ),
                            ),
                          ],
                        ),
                      ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Subtle Bass EQ Sweep'),
                      subtitle: const Text(
                        'Gently rolls off outgoing bass during final overlap',
                      ),
                      value: snap.eqSweepEnabled,
                      onChanged: widget.orchestrator.setEqSweepEnabled,
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Loudness Enhancer (Compressor)'),
                      subtitle: const Text(
                        'Evens out quiet and loud tracks to a consistent playback volume with soft compression and peak limiting',
                      ),
                      value: snap.loudnessEnhancerEnabled,
                      onChanged: (v) =>
                          widget.orchestrator.setLoudnessEnhancerEnabled(v),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Auto-DJ Fallback'),
                      subtitle: const Text(
                        'Automatically pick tracks when queue empties',
                      ),
                      value: snap.autoDjEnabled,
                      onChanged: widget.orchestrator.setAutoDjEnabled,
                    ),
                    _buildAutoDjGenreSelector(p, snap.autoDjPreferredGenre),
                    _buildReplayCooldownSetting(p, snap.replayCooldownMinutes),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Online Lyrics & Cover Art'),
                      subtitle: const Text(
                        'Fallback lookup (LRCLIB / iTunes / Cover Art Archive) when missing locally',
                      ),
                      value: snap.onlineLyricsEnabled,
                      onChanged: widget.orchestrator.setOnlineLyricsEnabled,
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Always Fetch Online Cover Art'),
                      subtitle: const Text(
                        'Fetch online album art for current & next 4 songs even when files have embedded art',
                      ),
                      value: snap.alwaysFetchOnlineArtwork,
                      onChanged: widget.orchestrator.setAlwaysFetchOnlineArtwork,
                    ),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      title: const Text('Strict Cover Art Matching'),
                      subtitle: const Text(
                        'Require close artist & track/album match when fetching online cover art (fewer wrong covers)',
                      ),
                      value: snap.strictCoverArtMatching,
                      onChanged: (v) => widget.orchestrator
                          .setStrictCoverArtMatching(v ?? true),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Show QR Code & URL in Stage View'),
                      subtitle: const Text(
                        'Display the guest Wi-Fi QR code and join URL on Stage View / TV screens',
                      ),
                      value: snap.showQrInStageView,
                      onChanged: widget.orchestrator.setShowQrInStageView,
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Allow Guest Phone Uploads'),
                      subtitle: const Text(
                        'Accept MP3/FLAC/M4A/OGG/WAV over QR Web UI',
                      ),
                      value: snap.guestUploadsEnabled,
                      onChanged: widget.orchestrator.setGuestUploadsEnabled,
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Automatically Filter Duplicates'),
                      subtitle: const Text(
                        'Hide duplicate songs in Library, Web UI, and Auto-DJ — always keeping the higher audio quality or larger file',
                      ),
                      value: snap.autoFilterDuplicates,
                      onChanged: (v) =>
                          widget.orchestrator.setAutoFilterDuplicates(v),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        OutlinedButton.icon(
                          onPressed: () {
                            showDialog<void>(
                              context: context,
                              builder: (_) => DatabaseMaintenanceDialog(
                                database: widget.database,
                                scanner: widget.scanner,
                                orchestrator: widget.orchestrator,
                              ),
                            );
                          },
                          icon: const Icon(Icons.storage_outlined, size: 16),
                          label: const Text('Database Maintenance...'),
                        ),
                        OutlinedButton.icon(
                          onPressed: () {
                            showDialog<void>(
                              context: context,
                              builder: (_) => DuplicateFinderDialog(
                                database: widget.database,
                                orchestrator: widget.orchestrator,
                              ),
                            );
                          },
                          icon: const Icon(Icons.copy_all_outlined, size: 16),
                          label: const Text('Duplicate Finder...'),
                        ),
                      ],
                    ),
                    const Divider(height: 24),
                    Text(
                      'Host PIN Protection (optional)',
                      style: TextStyle(
                        color: p.textPrimary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _pinController,
                            obscureText: true,
                            decoration: InputDecoration(
                              hintText: snap.hostPinEnabled
                                  ? 'New PIN (empty removes PIN)'
                                  : 'Set 4-6 digit Host PIN',
                              filled: true,
                              fillColor: p.raised,
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(8),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        OutlinedButton(
                          onPressed: () {
                            widget.orchestrator.configureHostPin(
                              _pinController.text.trim(),
                            );
                            _pinController.clear();
                          },
                          child: Text(
                            snap.hostPinEnabled ? 'Update PIN' : 'Set PIN',
                          ),
                        ),
                      ],
                    ),
                    if (snap.hostPinEnabled) ...[
                      const SizedBox(height: 10),
                      OutlinedButton.icon(
                        onPressed: widget.orchestrator.lockHostPin,
                        icon: const Icon(Icons.lock_outline, size: 16),
                        label: const Text('Lock Host Controls Now'),
                      ),
                    ],
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text('Done', style: TextStyle(color: p.accent)),
            ),
          ],
        );
      },
    );
  }
}
