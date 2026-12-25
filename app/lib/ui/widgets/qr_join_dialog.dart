import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/qr_svg_builder.dart';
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

/// Modal displaying the LAN QR code(s) for guest phones and the `/stage` TV display URL.
class QrJoinDialog extends StatefulWidget {
  const QrJoinDialog({
    super.key,
    required this.lanUrl,
    required this.stageUrl,
    required this.connectedGuests,
    required this.uploadsEnabled,
    this.hostUrl,
    this.wifiSsid = '',
    this.wifiPassword = '',
    this.wifiSecurity = 'WPA',
  });

  final String lanUrl;
  final String stageUrl;
  final int connectedGuests;
  final bool uploadsEnabled;
  final String? hostUrl;
  final String wifiSsid;
  final String wifiPassword;
  final String wifiSecurity;

  @override
  State<QrJoinDialog> createState() => _QrJoinDialogState();
}

class _QrJoinDialogState extends State<QrJoinDialog> {
  bool? _lanReachable;
  String? _lanHostPort;

  @override
  void initState() {
    super.initState();
    _checkLanReachability();
  }

  Future<void> _checkLanReachability() async {
    final uri = Uri.tryParse(widget.lanUrl);
    if (uri == null || uri.host.isEmpty) return;
    final port = uri.hasPort ? uri.port : 80;
    if (mounted) {
      setState(() => _lanHostPort = '$port');
    }
    try {
      final socket = await Socket.connect(
        uri.host,
        port,
        timeout: const Duration(milliseconds: 1500),
      );
      socket.destroy();
      if (mounted) setState(() => _lanReachable = true);
    } catch (_) {
      if (mounted) setState(() => _lanReachable = false);
    }
  }

  Widget _buildQrCard({
    required JukeboxPalette p,
    required String data,
    required double size,
    String? stepTitle,
    String? subtitle,
    required String copyLabel,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (stepTitle != null) ...[
          Text(
            stepTitle,
            style: TextStyle(
              color: p.accent,
              fontSize: 11,
              fontFamily: 'monospace',
              fontWeight: FontWeight.w700,
              letterSpacing: 0.06,
            ),
          ),
          const SizedBox(height: 6),
        ],
        Tooltip(
          message: 'Right-click to copy $copyLabel QR code image',
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              onSecondaryTap: () async {
                final copiedImage = await copyQrCodeImageToClipboard(data);
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      copiedImage
                          ? '$copyLabel QR code image copied to clipboard!'
                          : 'Copied $copyLabel to clipboard',
                    ),
                    duration: const Duration(seconds: 2),
                  ),
                );
              },
              child: Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: p.border),
                ),
                child: QrImageView(
                  data: data,
                  size: size,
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
        if (subtitle != null) ...[
          const SizedBox(height: 6),
          Text(
            subtitle,
            style: TextStyle(color: p.textSecondary, fontSize: 11.5),
            textAlign: TextAlign.center,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final hasWifi = widget.wifiSsid.trim().isNotEmpty;
    final wifiPayload = hasWifi
        ? buildWifiQrPayload(
            ssid: widget.wifiSsid,
            password: widget.wifiPassword,
            security: widget.wifiSecurity,
          )
        : '';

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
        width: hasWifi ? 470 : 390,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Guests scan this QR code with their phone camera to search the library, vote, queue songs${widget.uploadsEnabled ? ', or upload tracks' : ''}.',
                style: TextStyle(color: p.textSecondary, fontSize: 13),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 14),
              if (hasWifi)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: _buildQrCard(
                        p: p,
                        data: wifiPayload,
                        size: 162,
                        stepTitle: '1. JOIN WI-FI',
                        subtitle: widget.wifiSsid.trim(),
                        copyLabel: 'Wi-Fi',
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _buildQrCard(
                        p: p,
                        data: widget.lanUrl,
                        size: 162,
                        stepTitle: '2. OPEN JUKEBOX',
                        subtitle: 'Guest Remote',
                        copyLabel: 'Guest',
                      ),
                    ),
                  ],
                )
              else ...[
                _buildQrCard(
                  p: p,
                  data: widget.lanUrl,
                  size: 196,
                  copyLabel: 'Guest',
                ),
                const SizedBox(height: 6),
                Text(
                  'Tip: Add your Wi-Fi name in Settings to show a Wi-Fi Join QR code.',
                  style: TextStyle(color: p.textMuted, fontSize: 11.2),
                  textAlign: TextAlign.center,
                ),
              ],
              const SizedBox(height: 8),
              if (_lanReachable != null)
                Container(
                  width: double.infinity,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                  decoration: BoxDecoration(
                    color: _lanReachable!
                        ? const Color(0xFF34B37E).withValues(alpha: 0.12)
                        : const Color(0xFFE0A44B).withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: _lanReachable!
                          ? const Color(0xFF34B37E).withValues(alpha: 0.45)
                          : const Color(0xFFE0A44B).withValues(alpha: 0.55),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        _lanReachable!
                            ? Icons.check_circle_outline
                            : Icons.warning_amber_rounded,
                        size: 15,
                        color: _lanReachable!
                            ? const Color(0xFF34B37E)
                            : const Color(0xFFE0A44B),
                      ),
                      const SizedBox(width: 7),
                      Expanded(
                        child: Text(
                          _lanReachable!
                              ? 'Port ${_lanHostPort ?? ''} reachable on LAN'
                              : 'Port ${_lanHostPort ?? ''} unreachable — allow guidos_jukebox.exe in Windows Defender Firewall (Private/Public).',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: p.textPrimary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 10),
              _UrlRow(
                label: 'Guest Remote URL',
                url: widget.lanUrl,
                palette: p,
              ),
              const SizedBox(height: 8),
              _UrlRow(
                label: 'TV /stage URL',
                url: widget.stageUrl,
                palette: p,
              ),
              if (widget.hostUrl != null && widget.hostUrl!.isNotEmpty) ...[
                const SizedBox(height: 8),
                _UrlRow(
                  label: 'Host Phone Remote (PIN required)',
                  url: widget.hostUrl!,
                  palette: p,
                ),
              ],
              const SizedBox(height: 10),
              Text(
                '${widget.connectedGuests} guest browser(s) connected live',
                style: TextStyle(color: p.textMuted, fontSize: 12),
              ),
            ],
          ),
        ),
      ),
      actions: [
        OutlinedButton.icon(
          onPressed: () {
            final base =
                widget.lanUrl.endsWith('/') ? widget.lanUrl : '${widget.lanUrl}/';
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
