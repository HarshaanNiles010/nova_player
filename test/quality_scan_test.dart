import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nova_player/quality_scan.dart';
import 'package:nova_player/song.dart';
import 'package:nova_player/spectrum.dart';
import 'package:shared_preferences/shared_preferences.dart';

Song song(String file, {int cueTrack = 0}) => Song(
  id: '$file#$cueTrack',
  title: file,
  artist: 'A',
  album: 'B',
  duration: const Duration(minutes: 3),
  uri: Uri.parse('content://$file'),
  fileName: file,
  mimeType: 'audio/flac',
  size: 1000,
  cueTrack: cueTrack,
);

/// A spectrum with sound up to [cutoffHz] at 44.1 kHz, as the phone sends it.
Map<String, Object> spectrum(double cutoffHz) {
  const columns = 24, rows = 256;
  final data = Uint8List(columns * rows);
  for (var c = 0; c < columns; c++) {
    for (var r = 0; r < rows; r++) {
      final hz = (r + 0.5) / rows * 22050;
      data[c * rows + r] = hz < cutoffHz ? 180 - r ~/ 4 : (c + r) % 7;
    }
  }
  return {'sampleRate': 44100, 'columns': columns, 'rows': rows, 'data': data};
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('one scan per file: CUE tracks share theirs, lossy formats skipped', () {
    final files = QualityScan.losslessFiles([
      song('album.flac', cueTrack: 1),
      song('album.flac', cueTrack: 2),
      song('other.flac'),
      Song(
        id: 'm',
        title: 'm',
        artist: 'A',
        album: 'B',
        duration: Duration.zero,
        uri: Uri.parse('content://m'),
        fileName: 'm.mp3',
        mimeType: 'audio/mpeg',
      ),
    ]);
    expect([for (final s in files) s.fileName], ['album.flac', 'other.flac']);
  });

  test('a scan sorts files, saves as it goes and loads back', () async {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.novaplayer/music_library'),
          (call) async => switch ((call.arguments as Map)['uri']) {
            'content://real.flac' => spectrum(22050),
            'content://fake.flac' => spectrum(16000),
            // A steep natural roll-off: the quick slices flag it, the full
            // spectrum clears it.
            'content://rolloff.flac' => spectrum(
              call.method == 'getQuickSpectrum' ? 20000 : 22050,
            ),
            _ => null, // unreadable
          },
        );
    final library = [
      song('real.flac'),
      song('fake.flac'),
      song('bad.flac'),
      song('rolloff.flac'),
    ];
    final scan = QualityScan.instance;
    await scan.start(library);
    expect(scan.done, 4);
    expect(scan.qualityOf(library[0]), SpectrumQuality.fullRange);
    expect(scan.qualityOf(library[1]), SpectrumQuality.fromLossy);
    expect(scan.qualityOf(library[2]), isNull);
    expect(scan.results[scanKey(library[2])]!.cutoffHz, -1);
    expect(scan.qualityOf(library[3]), SpectrumQuality.fullRange);

    // A second run only checks what is new.
    await scan.start([...library, song('new.flac')]);
    expect(scan.total, 1);

    final saved = (await SharedPreferences.getInstance()).getString(
      'quality_scan_v2',
    );
    expect(saved, contains('fake.flac|1000'));
  });
}
