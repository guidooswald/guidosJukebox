import 'package:qr_flutter/qr_flutter.dart';

String _escapeHtml(String value) => value
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&#39;');

/// Generates a crisp vector SVG representation of a QR code for [data].
String buildQrSvg(
  String data, {
  int quietZone = 3,
  String darkColor = '#111214',
  String lightColor = '#FFFFFF',
}) {
  final qrCode = QrCode.fromData(
    data: data,
    errorCorrectLevel: QrErrorCorrectLevel.M,
  );
  final qrImage = QrImage(qrCode);
  final count = qrImage.moduleCount;
  final viewSize = count + quietZone * 2;
  final path = StringBuffer();

  for (var row = 0; row < count; row++) {
    for (var col = 0; col < count; col++) {
      if (qrImage.isDark(row, col)) {
        final x = col + quietZone;
        final y = row + quietZone;
        path.write('M$x ${y}h1v1h-1z');
      }
    }
  }

  return '<svg xmlns="http://www.w3.org/2000/svg" '
      'viewBox="0 0 $viewSize $viewSize" '
      'shape-rendering="crispEdges" role="img" aria-label="QR Code">'
      '<rect width="$viewSize" height="$viewSize" fill="$lightColor"/>'
      '<path d="$path" fill="$darkColor"/>'
      '</svg>';
}

String _escapeWifiField(String value) => value
    .replaceAll(r'\', r'\\')
    .replaceAll(';', r'\;')
    .replaceAll(',', r'\,')
    .replaceAll(':', r'\:');

/// Builds a standard ZXing/iOS/Android `WIFI:` QR payload.
String buildWifiQrPayload({
  required String ssid,
  String password = '',
  String security = 'WPA',
}) {
  final cleanSsid = ssid.trim();
  final cleanSec = security.trim().toUpperCase();
  final isOpen = cleanSec == 'NOPASS' || cleanSec == 'NONE' || password.isEmpty;
  final authType = isOpen ? 'nopass' : (cleanSec == 'WEP' ? 'WEP' : 'WPA');
  final escSsid = _escapeWifiField(cleanSsid);
  final escPass = isOpen ? '' : _escapeWifiField(password);
  return 'WIFI:T:$authType;S:$escSsid;P:$escPass;;';
}

/// Builds a high-contrast print-ready HTML card with the QR code(s) and LAN URLs.
String buildPrintableQrHtml({
  required String lanUrl,
  required String stageUrl,
  required bool uploadsEnabled,
  String? wifiSsid,
  String wifiPassword = '',
  String wifiSecurity = 'WPA',
}) {
  final svg = buildQrSvg(lanUrl, quietZone: 3);
  final safeLan = _escapeHtml(lanUrl);
  final safeStage = _escapeHtml(stageUrl);
  final trimmedWifi = wifiSsid?.trim() ?? '';
  final hasWifi = trimmedWifi.isNotEmpty;
  final wifiSvg = hasWifi
      ? buildQrSvg(
          buildWifiQrPayload(
            ssid: trimmedWifi,
            password: wifiPassword,
            security: wifiSecurity,
          ),
          quietZone: 3,
        )
      : '';
  final safeWifiSsid = _escapeHtml(trimmedWifi);
  final capabilities = uploadsEnabled
      ? 'search the library, queue tracks, vote, or upload music'
      : 'search the library, queue tracks, and vote';

  final qrSectionHtml = hasWifi
      ? '''<div class="qr-steps">
      <div class="qr-step">
        <div class="step-label">Step 1 &bull; Join Wi-Fi</div>
        <div class="qr-box qr-box-sm">$wifiSvg</div>
        <div class="step-meta">Network: <strong>$safeWifiSsid</strong></div>
      </div>
      <div class="qr-step">
        <div class="step-label">Step 2 &bull; Open Jukebox</div>
        <div class="qr-box qr-box-sm">$svg</div>
        <div class="step-meta">Scan to request songs</div>
      </div>
    </div>'''
      : '<div class="qr-box">$svg</div>';

  return '''<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>Guido's Jukebox — Print QR Poster</title>
  <style>
    * { box-sizing: border-box; }
    body {
      margin: 0;
      padding: 32px;
      background: #F4F5F7;
      color: #111214;
      font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
      display: flex;
      flex-direction: column;
      align-items: center;
      gap: 20px;
    }
    .toolbar {
      display: flex;
      gap: 10px;
      align-items: center;
    }
    .print-btn {
      background: #111214;
      color: #FFFFFF;
      border: 1px solid #111214;
      border-radius: 8px;
      padding: 10px 20px;
      font-size: 14px;
      font-weight: 700;
      cursor: pointer;
    }
    .poster {
      width: 100%;
      max-width: 560px;
      background: #FFFFFF;
      border: 2px solid #111214;
      border-radius: 18px;
      padding: 40px 36px;
      text-align: center;
    }
    .eyebrow {
      font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
      font-size: 12px;
      font-weight: 700;
      letter-spacing: 0.14em;
      text-transform: uppercase;
      color: #D94E1F;
      margin-bottom: 10px;
    }
    h1 {
      margin: 0 0 10px;
      font-size: 32px;
      letter-spacing: -0.03em;
    }
    .sub {
      margin: 0 auto 28px;
      max-width: 420px;
      font-size: 15px;
      line-height: 1.5;
      color: #4A5059;
    }
    .qr-box {
      width: 300px;
      height: 300px;
      margin: 0 auto 28px;
      padding: 12px;
      border: 2px solid #111214;
      border-radius: 14px;
      background: #FFFFFF;
    }
    .qr-box svg {
      width: 100%;
      height: 100%;
      display: block;
    }
    .qr-steps {
      display: grid;
      grid-template-columns: repeat(2, minmax(0, 1fr));
      gap: 18px;
      margin: 0 auto 24px;
    }
    .qr-step {
      border: 1px solid #D0D5DC;
      border-radius: 14px;
      padding: 16px 12px;
      background: #F8F9FA;
    }
    .step-label {
      font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
      font-size: 11px;
      font-weight: 700;
      letter-spacing: 0.08em;
      text-transform: uppercase;
      color: #D94E1F;
      margin-bottom: 10px;
    }
    .qr-box-sm {
      width: 210px;
      height: 210px;
      max-width: 100%;
      margin: 0 auto 10px;
      padding: 10px;
    }
    .step-meta {
      font-size: 13px;
      color: #3A4048;
      word-break: break-word;
    }
    .url-card {
      text-align: left;
      border: 1px solid #D0D5DC;
      border-radius: 10px;
      padding: 12px 16px;
      margin-top: 10px;
      background: #F8F9FA;
    }
    .url-label {
      font-size: 11px;
      font-weight: 700;
      text-transform: uppercase;
      letter-spacing: 0.08em;
      color: #5C636E;
      margin-bottom: 4px;
    }
    .url-value {
      font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
      font-size: 15px;
      font-weight: 700;
      word-break: break-all;
      color: #111214;
    }
    @media print {
      body {
        background: #FFFFFF;
        padding: 0;
        justify-content: center;
      }
      .no-print { display: none !important; }
      .poster {
        max-width: none;
        border: 2px solid #111214;
        margin: 18mm auto;
      }
    }
  </style>
</head>
<body>
  <div class="toolbar no-print">
    <button class="print-btn" onclick="window.print()">Print QR Poster</button>
  </div>
  <main class="poster">
    <div class="eyebrow">Connect on Wi-Fi</div>
    <h1>Guido's Jukebox</h1>
    <p class="sub">
      Scan the QR code with your phone camera to $capabilities live.
    </p>
    $qrSectionHtml
    <div class="url-card">
      <div class="url-label">Guest Remote URL</div>
      <div class="url-value">$safeLan</div>
    </div>
    <div class="url-card">
      <div class="url-label">TV / Stage View URL</div>
      <div class="url-value">$safeStage</div>
    </div>
  </main>
  <script>
    window.addEventListener('load', () => {
      setTimeout(() => window.print(), 250);
    });
  </script>
</body>
</html>''';
}
