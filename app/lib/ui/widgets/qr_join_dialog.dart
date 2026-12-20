import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../core/jukebox_themes.dart';
import '../core/window_controls.dart';

/// Renders [data] as a crisp 512x512 white-padded QR PNG/DIB and copies it to the clipboard.
/// Returns true if the bitmap image was copied natively; falls back to copying text URL otherwise.
Future<bool> copyQrCodeImageToClipboard(String data) async {
  try {
    const int size = 512;
    const double pad = 32;
    final painter = QrPainter(
      data: data,
      version: QrVersions.auto,
      eyeStyle: const QrEyeStyle(
        eyeShape: QrEyeShape.square,
        color: Color(0xFF111214),
      ),
      dataModuleStyle: const QrDataModuleStyle(
        dataModuleShape: QrDataModuleShape.square,
        color: Color(0xFF111214),
      ),
    );
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(
      recorder,
      Rect.fromLTWH(0, 0, size.toDouble(), size.toDouble()),
    );
    canvas.drawRect(
      Rect.fromLTWH(0, 0, size.toDouble(), size.toDouble()),
      Paint()..color = const Color(0xFFFFFFFF),
    );
    canvas.save();
    canvas.translate(pad, pad);
    painter.paint(canvas, Size(size - pad * 2, size - pad * 2));
    canvas.restore();
    final picture = recorder.endRecording();
    final image = await picture.toImage(size, size);
    picture.dispose();
    final byteData = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    image.dispose();
    if (byteData != null) {
      final ok = await WindowControls.copyImageToClipboard(
        rgba: byteData.buffer.asUint8List(),
        width: size,
        height: size,
      );
      if (ok) return true;
    }
  } catch (_) {}
  await Clipboard.setData(ClipboardData(text: data));
  return false;
}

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
            Tooltip(
              message: 'Right-click to copy QR code image to clipboard',
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
                child: GestureDetector(
                  onSecondaryTap: () async {
                    final copiedImage =
                        await copyQrCodeImageToClipboard(lanUrl);
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          copiedImage
                              ? 'QR code image copied to clipboard!'
                              : 'Copied QR URL to clipboard: $lanUrl',
                        ),
                        duration: const Duration(seconds: 2),
                      ),
                    );
                  },
                  child: Container(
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
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Right-click QR code to copy image',
              style: TextStyle(color: p.textMuted, fontSize: 11.5),
            ),
            const SizedBox(height: 12),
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
        OutlinedButton.icon(
          onPressed: () {
            final base = lanUrl.endsWith('/') ? lanUrl : '$lanUrl/';
            WindowControls.openUrl('${base}print-qr');
          },
          icon: const Icon(Icons.print_outlined, size: 17),
          label: const Text('Print QR & URLs'),
        ),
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
