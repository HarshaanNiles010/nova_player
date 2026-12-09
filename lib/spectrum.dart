import 'dart:typed_data';

/// A song's spectrogram from the phone: [columns] slices of time, each with
/// [rows] levels from 0 Hz (row 0) up to half the [sampleRate].
class Spectrum {
  Spectrum({
    required this.sampleRate,
    required this.columns,
    required this.rows,
    required this.data,
  });

  final int sampleRate;
  final int columns;
  final int rows;

  /// columns × rows levels, 0 = 120 dB below the loudest, 255 = the loudest.
  final Uint8List data;

  double get nyquist => sampleRate / 2;

  int level(int column, int row) => data[column * rows + row];

  /// The highest frequency with real sound in it, in Hz.
  ///
  /// Lossy encoders cut everything above a set frequency, so the level falls
  /// off a cliff there; above it is only noise. Full range when there is no cliff.
  late final double cutoffHz = _findCutoff();

  /// Music fades gently towards the highs; an encoder's cut is a cliff,
  /// tens of dB within a few hundred Hz. Dither noise can sit above the cliff
  /// (a FLAC made from an MP3 has it), so the cliff, not silence, is the sign.
  double _findCutoff() {
    final means = List.generate(rows, (row) {
      var sum = 0;
      for (var c = 0; c < columns; c++) {
        sum += level(c, row);
      }
      return sum / columns;
    });
    const span = 3;
    // Below 11 kHz a drop is the music itself, not an encoder.
    final start = (11000 / nyquist * rows).floor().clamp(0, rows - 1);
    var best = 0.0;
    var at = rows;
    for (var row = start; row + span < rows; row++) {
      final drop = means[row] - means[row + span];
      if (drop > best) {
        best = drop;
        at = row;
      }
    }
    // 30 of 255 is about 14 dB.
    if (best < 30) return nyquist;
    // The edge: the first steep step down, so the cut-off is the last row with sound.
    var foot = at;
    while (foot < at + span &&
        means[foot] - means[foot + 1] < best / span / 2) {
      foot++;
    }
    return (foot + 1) / rows * nyquist;
  }
}

const losslessFormats = {'FLAC', 'WAV', 'ALAC', 'AIFF', 'AIF', 'APE', 'WV'};

String _khz(double hz) => '${(hz / 1000).toStringAsFixed(1)} kHz';

/// What a file's spectrum says about it.
enum SpectrumQuality {
  /// Sound reaches the top of what the file can hold.
  fullRange,

  /// A high sample rate with only CD-quality sound in it.
  upsampled,

  /// A lossless file with a lossy encoder's cut-off.
  fromLossy,

  /// A lossy file, cut off as its format does.
  lossy,
}

/// Sorts a [cutoffHz] in a file of [sampleRate] and [format].
SpectrumQuality spectrumQualityOf(
  String format,
  double cutoffHz,
  int sampleRate,
) {
  final nyquist = sampleRate / 2;
  final fullRange =
      cutoffHz >= (nyquist * 0.95 < 20500 ? nyquist * 0.95 : 20500);
  if (fullRange && sampleRate > 48000 && cutoffHz <= 22500) {
    return SpectrumQuality.upsampled;
  }
  if (fullRange) return SpectrumQuality.fullRange;
  return losslessFormats.contains(format.toUpperCase())
      ? SpectrumQuality.fromLossy
      : SpectrumQuality.lossy;
}

/// A plain sentence on what [spectrum] says about a [format] file.
String spectrumVerdict(String format, Spectrum spectrum) {
  final cutoff = spectrum.cutoffHz;
  final nyquist = spectrum.nyquist;
  final lossless = losslessFormats.contains(format.toUpperCase());
  final quality = spectrumQualityOf(format, cutoff, spectrum.sampleRate);
  final bitrate = cutoff <= 16500
      ? 'about 128 kbps'
      : cutoff <= 19500
      ? 'about 192 kbps'
      : '256 to 320 kbps';

  if (quality == SpectrumQuality.upsampled) {
    return 'Sound stops at ${_khz(cutoff)}, though this file could hold up to '
        '${_khz(nyquist)}. It was probably made from CD-quality audio, so the '
        'high sample rate adds nothing.';
  }
  if (quality == SpectrumQuality.fullRange) {
    return lossless
        ? 'Sound reaches ${_khz(cutoff)}: the full range. This looks like a '
              'real lossless file.'
        : 'Sound reaches ${_khz(cutoff)}: the full range, so this is '
              'high-quality $format.';
  }
  if (quality == SpectrumQuality.fromLossy) {
    return 'Sound stops at ${_khz(cutoff)}. A real $format reaches '
        '${_khz(nyquist)}, so this was probably made from a lossy file such '
        'as an MP3 at $bitrate. It sounds no better than that file.';
  }
  // Only MP3's cut-off follows its bitrate; Opus and AAC cut at about 20 kHz.
  return format.toUpperCase() == 'MP3'
      ? 'Sound stops at ${_khz(cutoff)}, normal for MP3 at $bitrate.'
      : 'Sound stops at ${_khz(cutoff)}, normal for $format.';
}
