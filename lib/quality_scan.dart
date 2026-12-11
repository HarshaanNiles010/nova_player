import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'bulk_download.dart';
import 'music_library.dart';
import 'song.dart';
import 'spectrum.dart';

// v2: flagged files are confirmed with the full spectrum; v1's quick-only
// results are dropped and checked again.
const _key = 'quality_scan_v2';

/// One file's scan: where its sound stops, at what sample rate; a negative
/// [cutoffHz] means it could not be read.
typedef ScanResult = ({int cutoffHz, int sampleRate});

/// Identifies a file across scans; a changed file (new size) is scanned again.
/// CUE tracks share their album's file, so it is scanned once.
String scanKey(Song song) => '${song.fileName}|${song.size}';

/// Checks every lossless file in the library for a lossy encoder's cut-off,
/// a few seconds of each song at a time. Started by hand; resumable.
class QualityScan extends ChangeNotifier {
  QualityScan._();

  static final instance = QualityScan._();

  Map<String, ScanResult> results = {};
  bool running = false;
  bool _stop = false;

  /// Progress of the scan running now.
  int done = 0;
  int total = 0;
  Song? current;
  DateTime? _started;
  bool _loaded = false;

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    final raw = (await SharedPreferences.getInstance()).getString(_key);
    if (raw == null) return;
    try {
      results = {
        for (final MapEntry(:key, :value)
            in (jsonDecode(raw) as Map<String, dynamic>).entries)
          key: (
            cutoffHz: (value as List<dynamic>)[0] as int,
            sampleRate: value[1] as int,
          ),
      };
    } catch (_) {
      results = {}; // damaged: scan again rather than fail
    }
    notifyListeners();
  }

  Future<void> _save() async =>
      (await SharedPreferences.getInstance()).setString(
        _key,
        jsonEncode({
          for (final MapEntry(:key, :value) in results.entries)
            key: [value.cutoffHz, value.sampleRate],
        }),
      );

  /// Lossless files in [library], one per file.
  static List<Song> losslessFiles(List<Song> library) {
    final seen = <String>{};
    return [
      for (final song in library)
        if (losslessFormats.contains(song.format) && seen.add(scanKey(song)))
          song,
    ];
  }

  /// What the scan found for [song]; null when it hasn't been checked.
  SpectrumQuality? qualityOf(Song song) => switch (results[scanKey(song)]) {
    final r? when r.cutoffHz >= 0 => qualityOfCutoff(song, r),
    _ => null,
  };

  static SpectrumQuality qualityOfCutoff(Song song, ScanResult r) =>
      spectrumQualityOf(song.format, r.cutoffHz.toDouble(), r.sampleRate);

  /// Time left, from the pace so far; null until there is a pace.
  Duration? get remaining {
    final started = _started;
    if (!running || started == null || done == 0) return null;
    final each = DateTime.now().difference(started) ~/ done;
    return each * (total - done);
  }

  /// Checks the files in [library] not checked yet; [again] checks all.
  Future<void> start(List<Song> library, {bool again = false}) async {
    // Both use the one background notification and its Stop button.
    if (running || BulkDownload.instance.running) return;
    await load();
    if (again) results = {};
    final todo = [
      for (final song in losslessFiles(library))
        if (!results.containsKey(scanKey(song))) song,
    ];
    running = true;
    _stop = false;
    done = 0;
    total = todo.length;
    _started = DateTime.now();
    notifyListeners();
    _service.setMethodCallHandler((call) async {
      if (call.method == 'stop') stop();
    });
    await _notify(force: true);
    try {
      // Two songs in flight keep more of the phone's cores busy.
      var next = 0;
      Future<void> worker() async {
        while (!_stop && next < todo.length) {
          await _check(todo[next++]);
        }
      }

      await Future.wait([worker(), worker()]);
    } finally {
      running = false;
      current = null;
      await _hide();
      await _save();
      notifyListeners();
    }
  }

  Future<void> _check(Song song) async {
    current = song;
    notifyListeners();
    Spectrum? spectrum;
    try {
      spectrum = await MusicLibrary.quickSpectrum(song)
          .timeout(const Duration(minutes: 1));
      // Slices of loud passages can make a steep natural roll-off look
      // like an encoder's cut-off. A flagged file gets the full spectrum,
      // the same one its Audio spectrum page shows, and that decides.
      if (spectrum != null &&
          spectrumQualityOf(
                song.format,
                spectrum.cutoffHz,
                spectrum.sampleRate,
              ) !=
              SpectrumQuality.fullRange) {
        spectrum = await MusicLibrary.spectrum(
          song,
          remember: false,
        ).timeout(const Duration(minutes: 2));
      }
    } catch (_) {
      spectrum = null;
    }
    results[scanKey(song)] = spectrum == null
        ? (cutoffHz: -1, sampleRate: 0)
        : (
            cutoffHz: spectrum.cutoffHz.round(),
            sampleRate: spectrum.sampleRate,
          );
    done++;
    unawaited(_notify());
    // Saved as it goes, so a stop or a closed app keeps what was found.
    if (done % 20 == 0) await _save();
    notifyListeners();
  }

  void stop() => _stop = true;

  // The notification that keeps Nova running while it scans (Android).
  static const _service = MethodChannel('com.novaplayer/scan');
  DateTime _shown = DateTime(0);

  Future<void> _notify({bool force = false}) async {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    final now = DateTime.now();
    if (!force && now.difference(_shown) < const Duration(seconds: 2)) return;
    _shown = now;
    try {
      await _service.invokeMethod<void>('show', {
        'title': 'Checking library quality',
        'text': current == null ? 'Starting...' : 'Checking ${current!.title}',
        'done': done,
        'total': total,
      });
    } catch (_) {
      // No service (tests, other platforms): the scan runs the same.
    }
  }

  Future<void> _hide() async {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await _service.invokeMethod<void>('hide');
    } catch (_) {}
  }
}
