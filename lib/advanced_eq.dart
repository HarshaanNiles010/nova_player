import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum EqMode { basic, advanced }

/// Band layouts for advanced mode: octaves, or third-octaves (the studio
/// standard).
const advancedBandCounts = [10, 31];
const advancedRangeDb = 15.0;

/// ISO centre frequencies in Hz for [count] bands.
List<double> bandCenters(int count) => count == 31
    ? const [
        20, 25, 31.5, 40, 50, 63, 80, 100, 125, 160, 200, 250, 315, 400, 500, //
        630, 800, 1000, 1250, 1600, 2000, 2500, 3150, 4000, 5000, 6300, 8000,
        10000, 12500, 16000, 20000,
      ]
    : const [31.5, 63, 125, 250, 500, 1000, 2000, 4000, 8000, 16000];

/// Each band's upper edge, halfway between centres on a log scale; the last
/// reaches past what any file holds.
List<double> bandCutoffs(List<double> centers) => [
  for (var i = 0; i < centers.length - 1; i++)
    math.sqrt(centers[i] * centers[i + 1]),
  24000,
];

/// A smooth curve through ([hertz], dB) points, straight between them on a
/// log-frequency scale and flat beyond the ends.
double Function(double hertz) curve(List<(double, double)> points) => (hertz) {
  if (hertz <= points.first.$1) return points.first.$2;
  if (hertz >= points.last.$1) return points.last.$2;
  for (var i = 0; i < points.length - 1; i++) {
    final (f1, g1) = points[i];
    final (f2, g2) = points[i + 1];
    if (hertz <= f2) {
      final t =
          (math.log(hertz) - math.log(f1)) / (math.log(f2) - math.log(f1));
      return g1 + (g2 - g1) * t;
    }
  }
  return points.last.$2;
};

/// Gain in dB for a band centred on a frequency, per preset name. They are
/// curves, so they fit the phone's own bands, 10 bands or 31.
final Map<String, double Function(double hertz)> equalizerPresets = {
  'Flat': (_) => 0,
  'Bass': curve([(60, 6), (150, 5), (400, 1), (800, 0)]),
  'Bass reducer': curve([(60, -6), (150, -4), (400, -1), (800, 0)]),
  'Treble': curve([(2000, 0), (5000, 3), (10000, 6)]),
  'Treble reducer': curve([(2000, 0), (5000, -3), (10000, -6)]),
  'Vocal': curve([(100, -2), (300, 0), (1000, 3), (3000, 4), (6000, 1)]),
  'Rock': curve([(60, 4), (250, 1), (1000, -1), (4000, 2), (12000, 4)]),
  'Pop': curve([(60, -1), (250, 2), (1000, 3), (4000, 1), (12000, -1)]),
  'Jazz': curve([(60, 3), (250, 1), (1000, 0), (4000, 2), (12000, 3)]),
  'Classical': curve([(60, 3), (250, 0), (2000, -1), (8000, 2), (16000, 3)]),
  'Electronic': curve([(40, 6), (120, 4), (800, -1), (4000, 2), (12000, 4)]),
  'Acoustic': curve([(80, 2), (300, 1), (1500, 2), (5000, 3), (12000, 2)]),
  'Spoken word': curve([(80, -4), (250, -1), (1500, 3), (4000, 4), (10000, 0)]),
  'Loudness': curve([(40, 5), (150, 3), (1000, 0), (6000, 2), (14000, 4)]),
};

/// The preamp that keeps the loudest boosted band at 0 dB, when [prevent].
double effectivePreamp(double preamp, List<double> gains, bool prevent) {
  final peak = gains.fold(0.0, math.max);
  return prevent ? preamp - peak : preamp;
}

/// Gains for [count] bands from a saved curve of (Hz, dB) points.
List<double> resample(List<(double, double)> points, int count) => [
  for (final hertz in bandCenters(count))
    double.parse(curve(points)(hertz).toStringAsFixed(1)),
];

/// Advanced mode: a 10 or 31-band graphic equalizer with a preamp, a
/// limiter and your own presets, on Android's DynamicsProcessing.
class AdvancedEq extends ChangeNotifier {
  AdvancedEq._();

  static final instance = AdvancedEq._();
  static const _channel = MethodChannel('com.novaplayer/music_library');
  static const _key = 'eq_advanced';

  EqMode mode = EqMode.basic;

  /// The master switch, shared with basic mode.
  bool on = false;
  int bandCount = 10;
  List<double> gains = List.filled(10, 0);
  double preamp = 0;
  bool preventClipping = true;

  /// Saved presets as (Hz, dB) curves, so they fit either band count.
  Map<String, List<(double, double)>> custom = {};

  /// Set when the phone refused the effect, for the page to show.
  String? error;

  int _session = 0;
  AndroidEqualizer? _basic;
  StreamSubscription<int?>? _sessions;

  bool get active => on && mode == EqMode.advanced;

  /// Follows [player]'s audio session, which changes as its output is rebuilt.
  Future<void> attach(AudioPlayer player, AndroidEqualizer? basic) async {
    _basic = basic;
    await _load();
    await _sessions?.cancel();
    _sessions = player.androidAudioSessionIdStream.listen((id) {
      _session = id ?? 0;
      unawaited(_apply());
    });
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    on = prefs.getBool('eq_enabled') ?? false;
    final raw = prefs.getString(_key);
    if (raw == null) return;
    try {
      final json = jsonDecode(raw) as Map<String, dynamic>;
      mode = EqMode.values.asNameMap()[json['mode']] ?? EqMode.basic;
      final count = json['bands'] as int? ?? 10;
      bandCount = advancedBandCounts.contains(count) ? count : 10;
      final saved = [
        for (final g in json['gains'] as List<dynamic>? ?? [])
          (g as num).toDouble(),
      ];
      gains = saved.length == bandCount ? saved : List.filled(bandCount, 0);
      preamp = (json['preamp'] as num? ?? 0).toDouble();
      preventClipping = json['noclip'] as bool? ?? true;
      custom = {
        for (final MapEntry(:key, :value)
            in (json['presets'] as Map<String, dynamic>? ?? {}).entries)
          key: [
            for (final point in value as List<dynamic>)
              (
                ((point as List<dynamic>)[0] as num).toDouble(),
                (point[1] as num).toDouble(),
              ),
          ],
      };
    } catch (_) {
      // A damaged setting: keep the defaults.
    }
    notifyListeners();
  }

  Future<void> save() => _save();

  Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('eq_enabled', on);
    await prefs.setString(
      _key,
      jsonEncode({
        'mode': mode.name,
        'bands': bandCount,
        'gains': gains,
        'preamp': preamp,
        'noclip': preventClipping,
        'presets': {
          for (final MapEntry(:key, :value) in custom.entries)
            key: [
              for (final (hz, db) in value) [hz, db],
            ],
        },
      }),
    );
  }

  /// Runs whichever engine the mode picks; the other is turned off.
  Future<void> _apply() async {
    await _basic?.setEnabled(on && mode == EqMode.basic);
    if (defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await _channel.invokeMethod<bool>('setAdvancedEq', {
        'enabled': active,
        'session': _session,
        'cutoffs': bandCutoffs(bandCenters(bandCount)),
        'gains': gains,
        'preamp': effectivePreamp(preamp, gains, preventClipping),
      });
      error = null;
    } on PlatformException catch (e) {
      error = 'Android would not start the equalizer: ${e.message}';
    }
    notifyListeners();
  }

  Future<void> _change(void Function() update) async {
    update();
    notifyListeners();
    await _apply();
    await _save();
  }

  Future<void> setOn(bool value) => _change(() => on = value);
  Future<void> setMode(EqMode value) => _change(() => mode = value);

  /// Live while dragging; [save] when the finger lifts.
  Future<void> setPreamp(double value) async {
    preamp = value;
    notifyListeners();
    await _apply();
  }

  Future<void> setPreventClipping(bool value) =>
      _change(() => preventClipping = value);

  /// Live while dragging; [save] when the finger lifts.
  Future<void> setGain(int band, double db) async {
    gains = [...gains]..[band] = db.clamp(-advancedRangeDb, advancedRangeDb);
    notifyListeners();
    await _apply();
  }

  /// Switches band count, carrying the current curve over.
  Future<void> setBandCount(int count) => _change(() {
    final points = _points();
    bandCount = count;
    gains = resample(points, count);
  });

  Future<void> applyPreset(double Function(double hertz) preset) => _change(
    () => gains = [
      for (final hz in bandCenters(bandCount))
        preset(hz).clamp(-advancedRangeDb, advancedRangeDb),
    ],
  );

  Future<void> applyCustom(String name) =>
      _change(() => gains = resample(custom[name]!, bandCount));

  Future<void> saveCustom(String name) =>
      _change(() => custom = {...custom, name.trim(): _points()});

  Future<void> deleteCustom(String name) =>
      _change(() => custom = {...custom}..remove(name));

  List<(double, double)> _points() => [
    for (final (i, hz) in bandCenters(bandCount).indexed) (hz, gains[i]),
  ];
}
