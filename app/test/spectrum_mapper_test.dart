import 'package:flutter_test/flutter_test.dart';
import 'package:guidos_jukebox/audio/spectrum_mapper.dart';

void main() {
  group('SpectrumMapper', () {
    test('maps linear FFT bins logarithmically into normalized bands', () {
      final fft = List<double>.filled(256, 0.0);
      fft[2] = 0.6; // pure bass
      fft[150] = 0.6; // pure high-mid/treble

      final bands = SpectrumMapper.mapLogSpectrum(fft, 24);
      expect(bands.length, 24);
      for (final v in bands) {
        expect(v, inInclusiveRange(0.0, 1.0));
      }

      final leftPeak = bands.sublist(0, 8).reduce((a, b) => a > b ? a : b);
      final rightPeak = bands.sublist(16, 24).reduce((a, b) => a > b ? a : b);

      expect(leftPeak, greaterThan(0.1));
      expect(rightPeak, greaterThan(leftPeak));
    });

    test('handles empty FFT safely', () {
      final bands = SpectrumMapper.mapLogSpectrum(const [], 16);
      expect(bands, List<double>.filled(16, 0.0));
    });
  });
}
