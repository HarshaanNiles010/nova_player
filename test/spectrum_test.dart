import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nova_player/spectrum.dart';

/// Loud below [cutoffHz], near silent above, with a little noise.
Spectrum fake({required int sampleRate, required double cutoffHz}) {
  const columns = 50, rows = 256;
  final data = Uint8List(columns * rows);
  for (var c = 0; c < columns; c++) {
    for (var row = 0; row < rows; row++) {
      final hz = (row + 0.5) / rows * sampleRate / 2;
      // Highs a little quieter, as in real music; noise above the cut-off.
      data[c * rows + row] = hz < cutoffHz ? 180 - row ~/ 4 : (c + row) % 7;
    }
  }
  return Spectrum(
    sampleRate: sampleRate,
    columns: columns,
    rows: rows,
    data: data,
  );
}

void main() {
  test('finds the cut-off of a 128 kbps MP3', () {
    final spectrum = fake(sampleRate: 44100, cutoffHz: 16000);
    expect(spectrum.cutoffHz, closeTo(16000, 200));
    expect(spectrumVerdict('MP3', spectrum), contains('about 128 kbps'));
  });

  test('a FLAC made from an MP3 is called out', () {
    final verdict = spectrumVerdict(
      'FLAC',
      fake(sampleRate: 44100, cutoffHz: 19000),
    );
    expect(verdict, contains('probably made from a lossy file'));
  });

  test('a real FLAC reaches the top', () {
    final verdict = spectrumVerdict(
      'flac',
      fake(sampleRate: 44100, cutoffHz: 22050),
    );
    expect(verdict, contains('real lossless'));
  });

  test('a 96 kHz file with only CD-quality sound says so', () {
    final verdict = spectrumVerdict(
      'FLAC',
      fake(sampleRate: 96000, cutoffHz: 22050),
    );
    expect(verdict, contains('CD-quality'));
  });

  test('Opus at 20 kHz gets no MP3 bitrate guess', () {
    final verdict = spectrumVerdict(
      'OPUS',
      fake(sampleRate: 48000, cutoffHz: 20000),
    );
    expect(verdict, contains('normal for OPUS.'));
  });
}
