import 'dart:io';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../audio/dual_deck_orchestrator.dart';
import '../../core/models/party_curation.dart';
import '../../core/models/playback_state.dart';
import '../core/jukebox_themes.dart';
import 'wishlist_dialog.dart';

/// Opens a dark modal lightbox displaying [photo] enlarged with pinch/scroll zoom
/// and live Approve / Delete actions synced to [orchestrator].
Future<void> showPartyPhotoLightbox(
  BuildContext context, {
  required PartyPhoto photo,
  required DualDeckOrchestrator orchestrator,
}) {
  return showDialog<void>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.86),
    builder: (dialogCtx) {
      final p = dialogCtx.palette;
      final size = MediaQuery.of(dialogCtx).size;
      return ListenableBuilder(
        listenable: orchestrator,
        builder: (context, _) {
          PartyPhoto? current;
          for (final item in orchestrator.snapshot.partyPhotos) {
            if (item.id == photo.id) {
              current = item;
              break;
            }
          }
          final shown = current ?? photo;
          return Dialog(
            backgroundColor: const Color(0xFF0E0F12),
            insetPadding: const EdgeInsets.all(20),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(color: p.border),
            ),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: size.width * 0.88,
                maxHeight: size.height * 0.88,
              ),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                shown.caption.trim().isNotEmpty
                                    ? shown.caption.trim()
                                    : 'Party Photo',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: p.textPrimary,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Row(
                                children: [
                                  Text(
                                    'Uploaded by ${shown.guestName}',
                                    style: TextStyle(
                                      color: p.textSecondary,
                                      fontSize: 12,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 1.5,
                                    ),
                                    decoration: BoxDecoration(
                                      color: (shown.approved
                                              ? const Color(0xFF34B37E)
                                              : p.accent)
                                          .withValues(alpha: 0.16),
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: Text(
                                      shown.approved ? 'LIVE' : 'PENDING',
                                      style: TextStyle(
                                        color: shown.approved
                                            ? const Color(0xFF34B37E)
                                            : p.accent,
                                        fontSize: 9.5,
                                        fontFamily: 'monospace',
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'Close preview',
                          onPressed: () => Navigator.of(dialogCtx).pop(),
                          icon: Icon(Icons.close, color: p.textSecondary),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Flexible(
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: size.width * 0.86,
                          maxHeight: size.height * 0.74,
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: Container(
                            color: Colors.black,
                            alignment: Alignment.center,
                            child: InteractiveViewer(
                              minScale: 1.0,
                              maxScale: 4.0,
                              child: Image.file(
                                File(shown.filePath),
                                fit: BoxFit.contain,
                                errorBuilder: (_, _, _) => Padding(
                                  padding: const EdgeInsets.all(24),
                                  child: Icon(
                                    Icons.broken_image_outlined,
                                    size: 48,
                                    color: p.textMuted,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        if (!shown.approved) ...[
                          FilledButton.icon(
                            onPressed: () =>
                                orchestrator.approvePartyPhoto(shown.id),
                            icon: const Icon(Icons.check, size: 16),
                            label: const Text('Approve for TV'),
                          ),
                          const SizedBox(width: 8),
                        ],
                        OutlinedButton.icon(
                          onPressed: () {
                            orchestrator.deletePartyPhoto(shown.id);
                            Navigator.of(dialogCtx).pop();
                          },
                          style: OutlinedButton.styleFrom(
                            foregroundColor: p.danger,
                            side: BorderSide(
                              color: p.danger.withValues(alpha: 0.55),
                            ),
                          ),
                          icon: const Icon(Icons.delete_outline, size: 16),
                          label: const Text('Delete'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      );
    },
  );
}

enum _HostAlertTab { photos, wishes, stage, uploads }

/// Host moderation & stage hub opened from the Kiosk top-bar alert icon.
/// Combines Party Photo approval (with click-to-enlarge preview), Requested Songs
/// search/fetch (`WishListPanel`), TV Announcements & Soundboard Jingles, and
/// optional pending guest audio uploads.
class HostAlertsDialog extends StatefulWidget {
  const HostAlertsDialog({
    super.key,
    required this.orchestrator,
  });

  final DualDeckOrchestrator orchestrator;

  @override
  State<HostAlertsDialog> createState() => _HostAlertsDialogState();
}

class _HostAlertsDialogState extends State<HostAlertsDialog> {
  static const List<String> _annPresets = [
    'Food is ready!',
    'Cake time!',
    'Cheers everyone!',
    'Quick toast — eyes up!',
  ];

  final TextEditingController _pinController = TextEditingController();
  final TextEditingController _annController = TextEditingController();
  String? _pinError;
  late _HostAlertTab _activeTab;
  int _annDurationSec = 15;
  bool _annDuckAudio = false;
  bool _jingleDuckMusic = true;

  @override
  void initState() {
    super.initState();
    final snap = widget.orchestrator.snapshot;
    final pendingPhotos = snap.partyPhotos.where((ph) => !ph.approved).length;
    final pendingWishes = _countPendingWishes(snap.wishList);
    if (pendingPhotos > 0) {
      _activeTab = _HostAlertTab.photos;
    } else if (pendingWishes > 0) {
      _activeTab = _HostAlertTab.wishes;
    } else if (snap.pendingUploads.isNotEmpty) {
      _activeTab = _HostAlertTab.uploads;
    } else {
      _activeTab = _HostAlertTab.stage;
    }
  }

  @override
  void dispose() {
    _pinController.dispose();
    _annController.dispose();
    super.dispose();
  }

  void _sendAnnouncement() {
    final text = _annController.text.trim();
    if (text.isEmpty) return;
    widget.orchestrator.showStageAnnouncement(
      text,
      durationSec: _annDurationSec,
      duckAudio: _annDuckAudio,
    );
  }

  static int _countPendingWishes(List<WishListItem> items) => items
      .where(
        (w) =>
            w.status == WishListStatus.pending ||
            w.status == WishListStatus.fetching ||
            w.status == WishListStatus.failed,
      )
      .length;

  void _submitPin() {
    final ok = widget.orchestrator.unlockHostPin(_pinController.text.trim());
    if (!ok) {
      setState(() => _pinError = 'Incorrect PIN');
    } else {
      _pinController.clear();
      setState(() => _pinError = null);
    }
  }

  Widget _buildTabButton(
    JukeboxPalette p, {
    required _HostAlertTab tab,
    required IconData icon,
    required String label,
    required int badgeCount,
  }) {
    final selected = _activeTab == tab;
    return Expanded(
      child: Material(
        color: selected ? p.accent.withValues(alpha: 0.16) : p.raised,
        borderRadius: BorderRadius.circular(9),
        child: InkWell(
          onTap: () => setState(() => _activeTab = tab),
          borderRadius: BorderRadius.circular(9),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(9),
              border: Border.all(
                color: selected ? p.accent : p.border,
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  icon,
                  size: 16,
                  color: selected ? p.accent : p.textSecondary,
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: selected ? p.accent : p.textPrimary,
                    ),
                  ),
                ),
                if (badgeCount > 0) ...[
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 1.5,
                    ),
                    decoration: BoxDecoration(
                      color: p.accent,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      '$badgeCount',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        fontFamily: 'monospace',
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPhotosTab(
    JukeboxPalette p,
    List<PartyPhoto> rawPhotos,
    bool photoWallEnabled,
  ) {
    final toggleBar = Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: p.raised,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: photoWallEnabled ? p.accent.withValues(alpha: 0.45) : p.border,
        ),
      ),
      child: Row(
        children: [
          Icon(
            photoWallEnabled ? Icons.tv : Icons.tv_off_outlined,
            size: 18,
            color: photoWallEnabled ? p.accent : p.textMuted,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Show Photo Wall on Stage View',
                  style: TextStyle(
                    color: p.textPrimary,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  photoWallEnabled
                      ? 'Approved photos rotate softly on TV Stage View'
                      : 'Photo Wall is paused — TV Stage shows lyrics & visualizer only',
                  style: TextStyle(color: p.textSecondary, fontSize: 11.2),
                ),
              ],
            ),
          ),
          Switch(
            value: photoWallEnabled,
            onChanged: widget.orchestrator.setPhotoWallEnabled,
          ),
        ],
      ),
    );

    if (rawPhotos.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          toggleBar,
          Expanded(
            child: Center(
              child: Text(
                'No guest photos shared yet.\nPhotos uploaded from phones appear here for review.',
                textAlign: TextAlign.center,
                style: TextStyle(color: p.textMuted, fontSize: 13),
              ),
            ),
          ),
        ],
      );
    }
    final sorted = List<PartyPhoto>.of(rawPhotos)
      ..sort((a, b) {
        if (a.approved != b.approved) return a.approved ? 1 : -1;
        return b.createdAtMs.compareTo(a.createdAtMs);
      });

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        toggleBar,
        Expanded(
          child: ListView.separated(
            itemCount: sorted.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, idx) {
        final photo = sorted[idx];
        return Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: p.raised,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: photo.approved
                  ? p.border
                  : p.accent.withValues(alpha: 0.65),
            ),
          ),
          child: Row(
            children: [
              Tooltip(
                message: 'Click to enlarge photo',
                child: MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: GestureDetector(
                    onTap: () => showPartyPhotoLightbox(
                      context,
                      photo: photo,
                      orchestrator: widget.orchestrator,
                    ),
                    child: Stack(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: Container(
                            width: 72,
                            height: 72,
                            color: p.surface,
                            child: Image.file(
                              File(photo.filePath),
                              width: 72,
                              height: 72,
                              fit: BoxFit.cover,
                              errorBuilder: (_, _, _) => Icon(
                                Icons.broken_image_outlined,
                                color: p.textMuted,
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          right: 4,
                          bottom: 4,
                          child: Container(
                            padding: const EdgeInsets.all(3),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.65),
                              borderRadius: BorderRadius.circular(5),
                            ),
                            child: const Icon(
                              Icons.zoom_in,
                              size: 13,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      photo.caption.trim().isNotEmpty
                          ? photo.caption.trim()
                          : 'Party photo',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: p.textPrimary,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            photo.guestName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: p.textSecondary,
                              fontSize: 12,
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
                            color: (photo.approved
                                    ? const Color(0xFF34B37E)
                                    : p.accent)
                                .withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            photo.approved ? 'LIVE' : 'PENDING',
                            style: TextStyle(
                              color: photo.approved
                                  ? const Color(0xFF34B37E)
                                  : p.accent,
                              fontSize: 9.5,
                              fontFamily: 'monospace',
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              if (!photo.approved) ...[
                FilledButton.icon(
                  onPressed: () =>
                      widget.orchestrator.approvePartyPhoto(photo.id),
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  icon: const Icon(Icons.check, size: 15),
                  label: const Text('Approve'),
                ),
                const SizedBox(width: 6),
              ],
              IconButton(
                tooltip: 'Delete photo',
                onPressed: () =>
                    widget.orchestrator.deletePartyPhoto(photo.id),
                icon: Icon(Icons.delete_outline, size: 20, color: p.danger),
              ),
            ],
          ),
        );
      },
          ),
        ),
      ],
    );
  }

  static IconData _jingleIcon(SoundboardJingleId id) => switch (id) {
        SoundboardJingleId.chime => Icons.notifications_active_outlined,
        SoundboardJingleId.fanfare => Icons.celebration_outlined,
        SoundboardJingleId.drumroll => Icons.graphic_eq,
        SoundboardJingleId.airhorn => Icons.campaign_outlined,
      };

  Widget _buildStageTab(JukeboxPalette p, PlaybackSnapshot snap) {
    final activeAnn = snap.activeStageAnnouncement?.trim();
    final hasActiveAnn = activeAnn != null && activeAnn.isNotEmpty;

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: p.raised,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color:
                    hasActiveAnn ? p.accent.withValues(alpha: 0.65) : p.border,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(Icons.campaign_outlined, size: 19, color: p.accent),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'TV Announcement (/stage)',
                        style: TextStyle(
                          color: p.textPrimary,
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (hasActiveAnn)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: p.accent.withValues(alpha: 0.18),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          'LIVE',
                          style: TextStyle(
                            color: p.accent,
                            fontSize: 10,
                            fontFamily: 'monospace',
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                  ],
                ),
                if (hasActiveAnn) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: p.accent.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: p.accent.withValues(alpha: 0.45),
                      ),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Live: $activeAnn',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: p.textPrimary,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton(
                          onPressed:
                              widget.orchestrator.clearStageAnnouncement,
                          style: OutlinedButton.styleFrom(
                            foregroundColor: p.danger,
                            side: BorderSide(
                              color: p.danger.withValues(alpha: 0.55),
                            ),
                            visualDensity: VisualDensity.compact,
                          ),
                          child: const Text('Hide'),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                TextField(
                  controller: _annController,
                  maxLength: 160,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => _sendAnnouncement(),
                  decoration: InputDecoration(
                    hintText: 'e.g. Food is ready in the kitchen!',
                    filled: true,
                    fillColor: p.surface,
                    counterStyle: TextStyle(color: p.textMuted, fontSize: 10.5),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: BorderSide(color: p.border),
                    ),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final preset in _annPresets)
                      ActionChip(
                        label: Text(
                          preset,
                          style: TextStyle(fontSize: 12, color: p.textPrimary),
                        ),
                        backgroundColor: p.surface,
                        side: BorderSide(color: p.border),
                        visualDensity: VisualDensity.compact,
                        onPressed: () {
                          setState(() {
                            _annController.text = preset;
                            _annController.selection = TextSelection.collapsed(
                              offset: preset.length,
                            );
                          });
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Duration:',
                          style: TextStyle(
                            color: p.textSecondary,
                            fontSize: 12.5,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          decoration: BoxDecoration(
                            color: p.surface,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: p.border),
                          ),
                          child: DropdownButtonHideUnderline(
                            child: DropdownButton<int>(
                              value: _annDurationSec,
                              dropdownColor: p.surface,
                              isDense: true,
                              style: TextStyle(
                                color: p.textPrimary,
                                fontSize: 12.5,
                              ),
                              items: const [
                                DropdownMenuItem(value: 5, child: Text('5 sec')),
                                DropdownMenuItem(value: 10, child: Text('10 sec')),
                                DropdownMenuItem(value: 15, child: Text('15 sec')),
                                DropdownMenuItem(value: 20, child: Text('20 sec')),
                                DropdownMenuItem(value: 30, child: Text('30 sec')),
                                DropdownMenuItem(value: 45, child: Text('45 sec')),
                                DropdownMenuItem(value: 60, child: Text('60 sec')),
                                DropdownMenuItem(value: 120, child: Text('2 min')),
                                DropdownMenuItem(
                                  value: 0,
                                  child: Text('Until cleared'),
                                ),
                              ],
                              onChanged: (v) {
                                if (v != null) {
                                  setState(() => _annDurationSec = v);
                                }
                              },
                            ),
                          ),
                        ),
                      ],
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Duck music while shown',
                          style: TextStyle(
                            color: p.textSecondary,
                            fontSize: 12.5,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Switch(
                          value: _annDuckAudio,
                          onChanged: (v) => setState(() => _annDuckAudio = v),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: _sendAnnouncement,
                        icon: const Icon(Icons.send, size: 16),
                        label: const Text('Send to TV'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton(
                      onPressed: () {
                        _annController.clear();
                        widget.orchestrator.clearStageAnnouncement();
                      },
                      child: const Text('Clear'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: p.raised,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: p.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(Icons.volume_up_outlined, size: 19, color: p.accent),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Soundboard Jingles',
                        style: TextStyle(
                          color: p.textPrimary,
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    FilterChip(
                      selected: snap.isSpeechDucked,
                      onSelected: widget.orchestrator.setSpeechDucked,
                      avatar: Icon(
                        snap.isSpeechDucked
                            ? Icons.mic
                            : Icons.mic_none_outlined,
                        size: 16,
                        color: snap.isSpeechDucked ? p.accent : p.textSecondary,
                      ),
                      label: Text(
                        snap.isSpeechDucked
                            ? 'Speech Duck ON (15%)'
                            : 'Speech Duck (15%)',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: snap.isSpeechDucked ? p.accent : p.textPrimary,
                        ),
                      ),
                      selectedColor: p.accent.withValues(alpha: 0.18),
                      backgroundColor: p.surface,
                      side: BorderSide(
                        color: snap.isSpeechDucked ? p.accent : p.border,
                      ),
                      showCheckmark: false,
                      visualDensity: VisualDensity.compact,
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  'Plays at full loudness while briefly ducking the music decks.',
                  style: TextStyle(color: p.textSecondary, fontSize: 12),
                ),
                const SizedBox(height: 12),
                LayoutBuilder(
                  builder: (context, constraints) {
                    const gap = 8.0;
                    final tileW = (constraints.maxWidth - gap) / 2;
                    return Wrap(
                      spacing: gap,
                      runSpacing: gap,
                      children: [
                        for (final jingle in SoundboardJingleId.values)
                          SizedBox(
                            width: tileW,
                            child: OutlinedButton.icon(
                              onPressed: () {
                                widget.orchestrator.playSoundboardJingle(
                                  jingle,
                                  brieflyDuck: _jingleDuckMusic,
                                );
                              },
                              style: OutlinedButton.styleFrom(
                                backgroundColor: p.surface,
                                foregroundColor: p.textPrimary,
                                side: BorderSide(color: p.border),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 13,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(9),
                                ),
                              ),
                              icon: Icon(
                                _jingleIcon(jingle),
                                size: 18,
                                color: p.accent,
                              ),
                              label: Text(
                                jingle.label,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                          ),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Duck music briefly during jingle',
                        style: TextStyle(
                          color: p.textSecondary,
                          fontSize: 12.5,
                        ),
                      ),
                    ),
                    Switch(
                      value: _jingleDuckMusic,
                      onChanged: (v) => setState(() => _jingleDuckMusic = v),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildUploadsTab(
    JukeboxPalette p,
    List<PendingGuestUpload> uploads,
  ) {
    if (uploads.isEmpty) {
      return Center(
        child: Text(
          'No pending audio uploads.',
          style: TextStyle(color: p.textMuted, fontSize: 13),
        ),
      );
    }
    return ListView.separated(
      itemCount: uploads.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (_, idx) {
        final u = uploads[idx];
        return Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: p.raised,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: p.accent.withValues(alpha: 0.65)),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      u.track.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: p.textPrimary,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      '${u.track.artist} • Uploaded by ${u.guestName}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: p.textSecondary, fontSize: 12),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                onPressed: () =>
                    widget.orchestrator.approvePendingUpload(u.id),
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
                icon: const Icon(Icons.check, size: 15),
                label: const Text('Approve'),
              ),
              const SizedBox(width: 6),
              IconButton(
                tooltip: 'Reject upload',
                onPressed: () =>
                    widget.orchestrator.rejectPendingUpload(u.id),
                icon: Icon(Icons.close, size: 20, color: p.danger),
              ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final screen = MediaQuery.of(context).size;
    return ListenableBuilder(
      listenable: widget.orchestrator,
      builder: (context, _) {
        final snap = widget.orchestrator.snapshot;
        final pendingPhotos =
            snap.partyPhotos.where((ph) => !ph.approved).length;
        final pendingWishes = _countPendingWishes(snap.wishList);
        final pendingUploads = snap.pendingUploads.length;

        final showUploadsTab = pendingUploads > 0;
        final effectiveTab =
            (!showUploadsTab && _activeTab == _HostAlertTab.uploads)
                ? _HostAlertTab.wishes
                : _activeTab;

        return AlertDialog(
          title: Row(
            children: [
              Icon(
                (pendingPhotos + pendingWishes + pendingUploads) > 0
                    ? Icons.notifications_active
                    : Icons.notifications_none,
                color: p.accent,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Host Hub — Stage, Requests & Photos',
                  style: TextStyle(
                    color: p.textPrimary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          content: !snap.canHostControl
              ? SizedBox(
                  width: 400,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Enter your Host PIN to review guest photos and requested songs:',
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
                              onSubmitted: (_) => _submitPin(),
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
                            onPressed: _submitPin,
                            child: const Text('Unlock'),
                          ),
                        ],
                      ),
                    ],
                  ),
                )
              : SizedBox(
                  width: math.min(760.0, screen.width - 80),
                  height: math.min(580.0, screen.height - 100),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          _buildTabButton(
                            p,
                            tab: _HostAlertTab.photos,
                            icon: Icons.photo_library_outlined,
                            label: 'Party Photos',
                            badgeCount: pendingPhotos,
                          ),
                          const SizedBox(width: 8),
                          _buildTabButton(
                            p,
                            tab: _HostAlertTab.wishes,
                            icon: Icons.playlist_add,
                            label: 'Requested Songs',
                            badgeCount: pendingWishes,
                          ),
                          const SizedBox(width: 8),
                          _buildTabButton(
                            p,
                            tab: _HostAlertTab.stage,
                            icon: Icons.campaign_outlined,
                            label: 'Stage & Sound',
                            badgeCount:
                                (snap.activeStageAnnouncement?.trim().isNotEmpty ??
                                        false)
                                    ? 1
                                    : 0,
                          ),
                          if (showUploadsTab) ...[
                            const SizedBox(width: 8),
                            _buildTabButton(
                              p,
                              tab: _HostAlertTab.uploads,
                              icon: Icons.audio_file_outlined,
                              label: 'Audio Uploads',
                              badgeCount: pendingUploads,
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 12),
                      Expanded(
                        child: switch (effectiveTab) {
                          _HostAlertTab.photos => _buildPhotosTab(
                              p,
                              snap.partyPhotos,
                              snap.photoWallEnabled,
                            ),
                          _HostAlertTab.wishes =>
                            WishListPanel(orchestrator: widget.orchestrator),
                          _HostAlertTab.stage => _buildStageTab(p, snap),
                          _HostAlertTab.uploads =>
                            _buildUploadsTab(p, snap.pendingUploads),
                        },
                      ),
                    ],
                  ),
                ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text('Close', style: TextStyle(color: p.accent)),
            ),
          ],
        );
      },
    );
  }
}
