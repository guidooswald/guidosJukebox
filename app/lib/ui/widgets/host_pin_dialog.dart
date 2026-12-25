import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../audio/dual_deck_orchestrator.dart';
import '../../audio/soloud_audio_engine.dart';
import '../../core/models/party_curation.dart';
import '../../data/jukebox_database.dart';
import '../../data/library_scanner.dart';
import '../core/jukebox_themes.dart';
import 'database_maintenance_dialog.dart';
import 'duplicate_finder_dialog.dart';
import 'party_curation_dialog.dart';
import 'party_history_dialog.dart';
import 'wishlist_dialog.dart';

/// Host Settings & PIN Administration Dialog.
class HostSettingsDialog extends StatefulWidget {
  const HostSettingsDialog({
    super.key,
    required this.orchestrator,
    required this.database,
    required this.scanner,
    this.hostUrl,
  });

  final DualDeckOrchestrator orchestrator;
  final JukeboxDatabase database;
  final LibraryScanner scanner;
  final String? hostUrl;

  @override
  State<HostSettingsDialog> createState() => _HostSettingsDialogState();
}

class _HostSettingsDialogState extends State<HostSettingsDialog> {
  final TextEditingController _pinController = TextEditingController();
  final TextEditingController _wifiSsidController = TextEditingController();
  final TextEditingController _wifiPassController = TextEditingController();
  final TextEditingController _ytDlpController = TextEditingController();
  String _wifiSecurity = 'WPA';
  bool _obscureWifiPass = true;
  String? _pinError;
  String? _audioStatus;
  List<AudioOutputDevice> _audioDevices = const [];

  void _submitUnlockPin() {
    final ok = widget.orchestrator.unlockHostPin(
      _pinController.text.trim(),
    );
    if (!ok) {
      setState(() => _pinError = 'Incorrect PIN');
    } else {
      _pinController.clear();
      setState(() => _pinError = null);
    }
  }

  @override
  void initState() {
    super.initState();
    final snap = widget.orchestrator.snapshot;
    _wifiSsidController.text = snap.wifiSsid;
    _wifiPassController.text = snap.wifiPassword;
    _ytDlpController.text = snap.ytDlpPath;
    _wifiSecurity = snap.wifiSecurity == 'NOPASS' ? 'NOPASS' : 'WPA';
    _refreshAudioDevices();
  }

  void _refreshAudioDevices() {
    _audioDevices = widget.orchestrator.listAudioOutputDevices();
  }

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
    _wifiSsidController.dispose();
    _wifiPassController.dispose();
    _ytDlpController.dispose();
    super.dispose();
  }

  Widget _buildAudioOutputSection(JukeboxPalette p, String? preferredDevice) {
    final matching = preferredDevice != null &&
        _audioDevices.any(
          (d) => d.name.toLowerCase() == preferredDevice.toLowerCase(),
        );
    final selectedName = matching
        ? _audioDevices
            .firstWhere(
              (d) => d.name.toLowerCase() == preferredDevice.toLowerCase(),
            )
            .name
        : null;

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Audio Output Device',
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
                      value: selectedName,
                      isExpanded: true,
                      dropdownColor: p.surface,
                      style: TextStyle(color: p.textPrimary, fontSize: 13),
                      items: [
                        const DropdownMenuItem<String?>(
                          value: null,
                          child: Text('System Default Output'),
                        ),
                        for (final d in _audioDevices)
                          DropdownMenuItem<String?>(
                            value: d.name,
                            child: Text(
                              d.isDefault ? '${d.name} (Default)' : d.name,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: (name) async {
                        final ok = await widget.orchestrator
                            .selectAudioOutputDevice(name);
                        if (!mounted) return;
                        setState(() {
                          _audioStatus = ok
                              ? 'Output switched to ${name ?? 'System Default'}'
                              : 'Could not switch audio device';
                        });
                      },
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              IconButton(
                tooltip: 'Refresh & reconnect audio device',
                icon: Icon(Icons.refresh, size: 19, color: p.textSecondary),
                onPressed: () async {
                  setState(_refreshAudioDevices);
                  final ok =
                      await widget.orchestrator.reconnectAudioOutputDevice();
                  if (!mounted) return;
                  setState(() {
                    _audioStatus = ok
                        ? 'Audio output reconnected'
                        : 'Reconnect failed — check speakers/DAC';
                  });
                },
              ),
            ],
          ),
          if (_audioStatus != null) ...[
            const SizedBox(height: 4),
            Text(
              _audioStatus!,
              style: TextStyle(color: p.textMuted, fontSize: 11.5),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildWifiQrConfigSection(JukeboxPalette p) {
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: p.raised.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: p.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Guest Wi-Fi Join QR (Optional)',
            style: TextStyle(
              color: p.textPrimary,
              fontWeight: FontWeight.w600,
              fontSize: 13.5,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            'Shown alongside the Jukebox QR code and printable poster so guests can join Wi-Fi in one scan.',
            style: TextStyle(color: p.textSecondary, fontSize: 11.8),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                flex: 3,
                child: TextField(
                  controller: _wifiSsidController,
                  decoration: InputDecoration(
                    labelText: 'Wi-Fi Name (SSID)',
                    isDense: true,
                    filled: true,
                    fillColor: p.surface,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 2,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  decoration: BoxDecoration(
                    color: p.surface,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: p.border),
                  ),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      value: _wifiSecurity,
                      isExpanded: true,
                      dropdownColor: p.surface,
                      items: const [
                        DropdownMenuItem(value: 'WPA', child: Text('WPA/WPA2')),
                        DropdownMenuItem(value: 'NOPASS', child: Text('Open')),
                      ],
                      onChanged: (v) {
                        if (v != null) setState(() => _wifiSecurity = v);
                      },
                    ),
                  ),
                ),
              ),
            ],
          ),
          if (_wifiSecurity != 'NOPASS') ...[
            const SizedBox(height: 8),
            TextField(
              controller: _wifiPassController,
              obscureText: _obscureWifiPass,
              decoration: InputDecoration(
                labelText: 'Wi-Fi Password',
                isDense: true,
                filled: true,
                fillColor: p.surface,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
                suffixIcon: IconButton(
                  icon: Icon(
                    _obscureWifiPass ? Icons.visibility_off : Icons.visibility,
                    size: 18,
                  ),
                  onPressed: () =>
                      setState(() => _obscureWifiPass = !_obscureWifiPass),
                ),
              ),
            ),
          ],
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: OutlinedButton.icon(
              onPressed: () {
                widget.orchestrator.setWifiConfig(
                  ssid: _wifiSsidController.text,
                  password: _wifiPassController.text,
                  security: _wifiSecurity,
                );
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      _wifiSsidController.text.trim().isEmpty
                          ? 'Cleared Wi-Fi Join QR'
                          : 'Saved Wi-Fi Join QR for "${_wifiSsidController.text.trim()}"',
                    ),
                    duration: const Duration(seconds: 2),
                  ),
                );
              },
              icon: const Icon(Icons.wifi, size: 16),
              label: const Text('Save Wi-Fi QR'),
            ),
          ),
        ],
      ),
    );
  }

  void _showHostQrModal(JukeboxPalette p, String url) {
    showDialog<void>(
      context: context,
      builder: (_) => AlertDialog(
        title: Row(
          children: [
            Icon(Icons.phone_android, color: p.accent),
            const SizedBox(width: 8),
            Text(
              'Host Phone Remote',
              style: TextStyle(
                color: p.textPrimary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Scan this QR code on your phone to control playback, speech ducking, queue order, and TV announcements. Protected by your Host PIN.',
              textAlign: TextAlign.center,
              style: TextStyle(color: p.textSecondary, fontSize: 12.5),
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: p.border),
              ),
              child: QrImageView(
                data: url,
                size: 190,
                backgroundColor: Colors.white,
              ),
            ),
            const SizedBox(height: 10),
            SelectableText(
              url,
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: 13,
                color: p.textPrimary,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text('Close', style: TextStyle(color: p.accent)),
          ),
        ],
      ),
    );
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
            width: math.min(688.0, MediaQuery.of(context).size.width - 80),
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
                            autofocus: true,
                            obscureText: true,
                            textInputAction: TextInputAction.done,
                            onSubmitted: (_) => _submitUnlockPin(),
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
                          onPressed: _submitUnlockPin,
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
                      title: const Text(
                        'Per-Track Loudness Normalization (EBU R128)',
                      ),
                      subtitle: const Text(
                        'Measures integrated LUFS during analysis and applies safe ReplayGain trim to target -14 LUFS',
                      ),
                      value: snap.loudnessNormEnabled,
                      onChanged: widget.orchestrator.setLoudnessNormEnabled,
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text(
                        'Karaoke Mode (Band-Limited Vocal Reduction)',
                      ),
                      subtitle: const Text(
                        'Attenuates center lead vocals (200 Hz–4 kHz) while keeping bass (<200 Hz) and highs/cymbals (>4 kHz) intact',
                      ),
                      value: snap.karaokeEnabled,
                      onChanged: snap.karaokeProcessing
                          ? null
                          : (v) => widget.orchestrator.setKaraokeEnabled(v),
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
                    _buildAudioOutputSection(p, snap.preferredAudioDeviceName),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  'Safe Master Volume Ceiling',
                                  style: TextStyle(
                                    color: p.textPrimary,
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                              Text(
                                '${(snap.maxVolumeCeiling * 100).round()}%',
                                style: TextStyle(
                                  color: snap.maxVolumeCeiling < 1.0
                                      ? p.accent
                                      : p.textMuted,
                                  fontFamily: 'monospace',
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                          Slider(
                            value: snap.maxVolumeCeiling.clamp(0.3, 1.0),
                            min: 0.3,
                            max: 1.0,
                            divisions: 14,
                            label: '${(snap.maxVolumeCeiling * 100).round()}%',
                            onChanged: widget.orchestrator.setMaxVolumeCeiling,
                          ),
                        ],
                      ),
                    ),
                    _buildReplayCooldownSetting(p, snap.replayCooldownMinutes),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Crowd Rules & Party Mood',
                            style: TextStyle(
                              color: p.textPrimary,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            decoration: BoxDecoration(
                              color: p.raised,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: p.border),
                            ),
                            child: DropdownButtonHideUnderline(
                              child: DropdownButton<String?>(
                                value: snap.partyMoods.any(
                                  (m) => m.id == snap.activePartyMoodId,
                                )
                                    ? snap.activePartyMoodId
                                    : null,
                                isExpanded: true,
                                dropdownColor: p.surface,
                                style: TextStyle(
                                  color: p.textPrimary,
                                  fontSize: 13,
                                ),
                                items: [
                                  const DropdownMenuItem<String?>(
                                    value: null,
                                    child: Text(
                                      'Active Mood: Default Auto-DJ',
                                    ),
                                  ),
                                  for (final m in snap.partyMoods)
                                    DropdownMenuItem<String?>(
                                      value: m.id,
                                      child: Text('Mood: ${m.name}'),
                                    ),
                                ],
                                onChanged:
                                    widget.orchestrator.setActivePartyMood,
                              ),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Max Guest Track Duration',
                            style: TextStyle(
                              color: p.textSecondary,
                              fontSize: 12,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              for (final mins in const [0, 5, 8, 10, 15])
                                ChoiceChip(
                                  label: Text(
                                    mins == 0 ? 'Off' : '${mins}m',
                                    style: const TextStyle(fontSize: 11.5),
                                  ),
                                  visualDensity: VisualDensity.compact,
                                  selected:
                                      snap.maxTrackDurationMinutes == mins,
                                  onSelected: (_) => widget.orchestrator
                                      .setMaxTrackDurationMinutes(mins),
                                ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Max Active Songs per Guest',
                            style: TextStyle(
                              color: p.textSecondary,
                              fontSize: 12,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              for (final cap in const [0, 2, 3, 4, 5, 8])
                                ChoiceChip(
                                  label: Text(
                                    cap == 0 ? 'Unlimited' : '$cap',
                                    style: const TextStyle(fontSize: 11.5),
                                  ),
                                  visualDensity: VisualDensity.compact,
                                  selected: snap.maxGuestQueueSize == cap,
                                  onSelected: (_) => widget.orchestrator
                                      .setMaxGuestQueueSize(cap),
                                ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Crowd Vote-to-Skip Threshold',
                            style: TextStyle(
                              color: p.textSecondary,
                              fontSize: 12,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              for (final t in const [0, 2, 3, 4, 5])
                                ChoiceChip(
                                  label: Text(
                                    t == 0 ? 'Off' : '$t guests',
                                    style: const TextStyle(fontSize: 11.5),
                                  ),
                                  visualDensity: VisualDensity.compact,
                                  selected: snap.voteToSkipThreshold == t,
                                  onSelected: (_) => widget.orchestrator
                                      .setVoteToSkipThreshold(t),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text(
                        'Require Host Approval for Guest Uploads',
                      ),
                      subtitle: const Text(
                        'Hold uploaded audio on /host until approved (off = auto-approve for trusted friends)',
                      ),
                      value: snap.requireUploadApproval,
                      onChanged: widget.orchestrator.setRequireUploadApproval,
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Allow Guest Song Wish List'),
                      subtitle: const Text(
                        'Let guests request songs missing from the local library (fetch manually or auto-fetch via yt-dlp)',
                      ),
                      value: snap.wishlistEnabled,
                      onChanged: widget.orchestrator.setWishlistEnabled,
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Auto-Fetch Wish List via yt-dlp'),
                      subtitle: const Text(
                        'Automatically download & queue Wish List requests (respects max track duration)',
                      ),
                      value: snap.wishlistAutoFetch,
                      onChanged: widget.orchestrator.setWishlistAutoFetch,
                    ),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _ytDlpController,
                              decoration: InputDecoration(
                                labelText:
                                    'yt-dlp Executable Path (optional, blank = auto-detect)',
                                isDense: true,
                                filled: true,
                                fillColor: p.raised,
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(8),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          OutlinedButton(
                            onPressed: () {
                              widget.orchestrator
                                  .setYtDlpPath(_ytDlpController.text);
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('Saved yt-dlp path'),
                                  duration: Duration(seconds: 2),
                                ),
                              );
                            },
                            child: const Text('Save'),
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Row(
                        children: [
                          Text(
                            'Install yt-dlp: ',
                            style: TextStyle(color: p.textMuted, fontSize: 11.5),
                          ),
                          SelectableText(
                            'winget install yt-dlp.yt-dlp',
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 11.5,
                              color: p.textSecondary,
                            ),
                          ),
                          const SizedBox(width: 6),
                          IconButton(
                            tooltip: 'Copy winget install command',
                            icon: Icon(
                              Icons.copy,
                              size: 15,
                              color: p.textSecondary,
                            ),
                            visualDensity: VisualDensity.compact,
                            onPressed: () {
                              Clipboard.setData(
                                const ClipboardData(
                                  text: 'winget install yt-dlp.yt-dlp',
                                ),
                              );
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text(
                                    'Copied: winget install yt-dlp.yt-dlp',
                                  ),
                                  duration: Duration(seconds: 2),
                                ),
                              );
                            },
                          ),
                        ],
                      ),
                    ),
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
                      title: const Text('Live Guest Emoji Reactions on Stage'),
                      subtitle: const Text(
                        'Allow guests to send rate-limited emoji reactions that float across Stage View',
                      ),
                      value: snap.reactionsEnabled,
                      onChanged: widget.orchestrator.setReactionsEnabled,
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Party Photo Wall on Stage'),
                      subtitle: const Text(
                        'Softly display approved guest photos behind lyrics on the TV Stage View',
                      ),
                      value: snap.photoWallEnabled,
                      onChanged: widget.orchestrator.setPhotoWallEnabled,
                    ),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Soundboard Jingles',
                            style: TextStyle(
                              color: p.textPrimary,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final jingle in SoundboardJingleId.values)
                                OutlinedButton.icon(
                                  onPressed: () {
                                    widget.orchestrator.playSoundboardJingle(
                                      jingle,
                                      brieflyDuck: true,
                                    );
                                  },
                                  icon: const Icon(
                                    Icons.notifications_active_outlined,
                                    size: 16,
                                  ),
                                  label: Text(jingle.label),
                                ),
                            ],
                          ),
                        ],
                      ),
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
                              builder: (_) => WishListDialog(
                                orchestrator: widget.orchestrator,
                              ),
                            );
                          },
                          icon: const Icon(Icons.playlist_add, size: 16),
                          label: Text(
                            () {
                              final pending = snap.wishList
                                  .where(
                                    (w) =>
                                        w.status == WishListStatus.pending ||
                                        w.status == WishListStatus.fetching,
                                  )
                                  .length;
                              return pending > 0
                                  ? 'Song Wish List ($pending)...'
                                  : 'Song Wish List...';
                            }(),
                          ),
                        ),
                        OutlinedButton.icon(
                          onPressed: () {
                            showDialog<void>(
                              context: context,
                              builder: (_) => PartyCurationDialog(
                                orchestrator: widget.orchestrator,
                                database: widget.database,
                              ),
                            );
                          },
                          icon: const Icon(Icons.auto_awesome_outlined, size: 16),
                          label: const Text('Party Moods & Do Not Play...'),
                        ),
                        OutlinedButton.icon(
                          onPressed: () {
                            showDialog<void>(
                              context: context,
                              builder: (_) => PartyHistoryDialog(
                                orchestrator: widget.orchestrator,
                              ),
                            );
                          },
                          icon: const Icon(Icons.history, size: 16),
                          label: const Text('Party History & Export...'),
                        ),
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
                    if (widget.hostUrl != null &&
                        widget.hostUrl!.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: p.raised.withValues(alpha: 0.6),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: p.border),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Host Phone Remote (/host)',
                                    style: TextStyle(
                                      color: p.textPrimary,
                                      fontWeight: FontWeight.w600,
                                      fontSize: 13,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    snap.hostPinEnabled
                                        ? widget.hostUrl!
                                        : 'Set a Host PIN above to enable remote login at ${widget.hostUrl!}',
                                    style: TextStyle(
                                      color: p.textSecondary,
                                      fontSize: 11.5,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            OutlinedButton.icon(
                              onPressed: snap.hostPinEnabled
                                  ? () => _showHostQrModal(p, widget.hostUrl!)
                                  : null,
                              icon: const Icon(Icons.qr_code_2, size: 16),
                              label: const Text('Host QR'),
                            ),
                          ],
                        ),
                      ),
                    ],
                    _buildWifiQrConfigSection(p),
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
