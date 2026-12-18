import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../core/jukebox_themes.dart';

/// Modal displaying the LAN QR code for guest phones and the `/stage` TV display URL.
class QrJoinDialog extends StatelessWidget {
  const QrJoinDialog({
    super.key,
    required this.lanUrl,
    required this.stageUrl,
    required this.connectedGuests,
    required this.uploadsEnabled,
  });

  final String lanUrl;
  final String stageUrl;
  final int connectedGuests;
  final bool uploadsEnabled;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return AlertDialog(
      title: Row(
        children: [
          Icon(Icons.qr_code_2, color: p.accent),
          const SizedBox(width: 10),
          Text(
            'Join Jukebox on Wi-Fi',
            style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w700),
          ),
        ],
      ),
      content: SizedBox(
        width: 390,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Guests scan this QR code with their phone camera to search the library, vote, queue songs${uploadsEnabled ? ', or upload tracks' : ''}.',
              style: TextStyle(color: p.textSecondary, fontSize: 13),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: p.border),
              ),
              child: QrImageView(
                data: lanUrl,
                size: 196,
                backgroundColor: Colors.white,
                eyeStyle: const QrEyeStyle(
                  eyeShape: QrEyeShape.square,
                  color: Color(0xFF111214),
                ),
                dataModuleStyle: const QrDataModuleStyle(
                  dataModuleShape: QrDataModuleShape.square,
                  color: Color(0xFF111214),
                ),
              ),
            ),
            const SizedBox(height: 14),
            _UrlRow(label: 'Guest Remote URL', url: lanUrl, palette: p),
            const SizedBox(height: 8),
            _UrlRow(label: 'TV /stage URL', url: stageUrl, palette: p),
            const SizedBox(height: 12),
            Text(
              '$connectedGuests guest browser(s) connected live',
              style: TextStyle(color: p.textMuted, fontSize: 12),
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
  }
}

class _UrlRow extends StatelessWidget {
  const _UrlRow({
    required this.label,
    required this.url,
    required this.palette,
  });

  final String label;
  final String url;
  final JukeboxPalette palette;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: palette.raised,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: palette.border),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(fontSize: 11, color: palette.textMuted),
                ),
                SelectableText(
                  url,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontFamily: 'monospace',
                    color: palette.textPrimary,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Copy URL',
            icon: Icon(Icons.copy, size: 17, color: palette.textSecondary),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: url));
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text('Copied $url'),
                  duration: const Duration(seconds: 2),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}
