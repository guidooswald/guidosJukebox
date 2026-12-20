import 'package:flutter_test/flutter_test.dart';
import 'package:guidos_jukebox/core/qr_svg_builder.dart';

void main() {
  test('buildQrSvg outputs crisp SVG containing QR path modules', () {
    final svg = buildQrSvg('http://192.168.1.100:8765/');
    expect(svg, startsWith('<svg xmlns="http://www.w3.org/2000/svg"'));
    expect(svg, contains('shape-rendering="crispEdges"'));
    expect(svg, contains('<path d="M'));
    expect(svg, endsWith('</svg>'));
  });

  test('buildPrintableQrHtml embeds QR SVG, both URLs, and print trigger', () {
    final html = buildPrintableQrHtml(
      lanUrl: 'http://192.168.1.100:8765/',
      stageUrl: 'http://192.168.1.100:8765/stage',
      uploadsEnabled: true,
    );
    expect(html, contains('<svg '));
    expect(html, contains('http://192.168.1.100:8765/'));
    expect(html, contains('http://192.168.1.100:8765/stage'));
    expect(html, contains('window.print()'));
    expect(html, contains('upload music'));
  });
}
