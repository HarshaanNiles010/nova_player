import 'package:flutter_test/flutter_test.dart';
import 'package:nova_player/advanced_eq.dart';

void main() {
  test('10 octave bands and 31 third-octave bands, edges rising', () {
    for (final count in advancedBandCounts) {
      final centers = bandCenters(count);
      expect(centers, hasLength(count));
      final edges = bandCutoffs(centers);
      for (var i = 0; i < count; i++) {
        // Each band's edge sits above its centre and below the next.
        expect(edges[i], greaterThan(centers[i]));
        if (i < count - 1) expect(edges[i], lessThan(centers[i + 1]));
      }
    }
    expect(bandCutoffs(bandCenters(10))[4], closeTo(707, 1)); // 500-1000 Hz
  });

  test('preventing clipping lowers the preamp by the biggest boost', () {
    expect(effectivePreamp(0, [3, -2, 6], true), -6);
    expect(effectivePreamp(-1, [-3, -2], true), -1); // cuts only: unchanged
    expect(effectivePreamp(2, [6], false), 2);
  });

  test('a curve carries over from 10 bands to 31 and back', () {
    final ten = [for (final hz in bandCenters(10)) (hz, hz <= 63 ? 6.0 : 0.0)];
    final thirtyOne = resample(ten, 31);
    expect(thirtyOne.first, 6); // 20 Hz: below the first point, flat
    expect(thirtyOne.last, 0);
    final back = resample([
      for (final (i, hz) in bandCenters(31).indexed) (hz, thirtyOne[i]),
    ], 10);
    expect(back.take(2), [6, 6]);
  });

  test('presets are smooth curves between their points', () {
    final bass = equalizerPresets['Bass']!;
    expect(bass(60), 6);
    expect(bass(100), allOf(greaterThan(5), lessThan(6)));
    expect(bass(5000), 0);
  });
}
