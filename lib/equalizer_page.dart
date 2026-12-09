import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';

import 'advanced_eq.dart';
import 'settings_store.dart';

export 'advanced_eq.dart' show equalizerPresets;

/// Applies the saved basic-mode bands, and turns on whichever mode is
/// chosen. Band gains wait until a song is loaded, since only then does
/// Android report the bands.
Future<void> restoreEqualizer(
  AndroidEqualizer? equalizer,
  AudioPlayer player,
) async {
  // First, so basic mode never turns itself on while advanced is chosen.
  await AdvancedEq.instance.attach(player, equalizer);
  if (equalizer == null) return;
  final (_, gains) = await SettingsStore().loadEqualizer();
  if (gains.isEmpty) return;
  final bands = (await equalizer.parameters).bands;
  // Another phone (a restored backup) can have other bands.
  if (gains.length != bands.length) return;
  for (final band in bands) {
    await band.setGain(gains[band.index]);
  }
}

String _hertz(double hertz) => hertz >= 1000
    ? '${(hertz / 1000).toStringAsFixed(hertz >= 10000 || hertz % 1000 == 0 ? 0 : 1)}k'
    : hertz.toStringAsFixed(hertz % 1 == 0 ? 0 : 1);

String _db(double db) => '${db > 0 ? '+' : ''}${db.toStringAsFixed(1)}';

class EqualizerPage extends StatelessWidget {
  const EqualizerPage({super.key, required this.equalizer});

  final AndroidEqualizer equalizer;

  @override
  Widget build(BuildContext context) {
    final eq = AdvancedEq.instance;
    return ListenableBuilder(
      listenable: eq,
      builder: (context, _) => Scaffold(
        appBar: AppBar(title: const Text('Equalizer')),
        body: ListView(
          padding: const EdgeInsets.only(bottom: 32),
          children: [
            SwitchListTile(
              title: const Text('Equalizer'),
              subtitle: Text(
                eq.mode == EqMode.basic
                    ? "Basic: your phone's own bands"
                    : 'Advanced: ${eq.bandCount} bands, preamp and limiter',
              ),
              value: eq.on,
              onChanged: eq.setOn,
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: SegmentedButton<EqMode>(
                segments: const [
                  ButtonSegment(value: EqMode.basic, label: Text('Basic')),
                  ButtonSegment(
                    value: EqMode.advanced,
                    label: Text('Advanced'),
                  ),
                ],
                selected: {eq.mode},
                onSelectionChanged: (value) => eq.setMode(value.first),
              ),
            ),
            if (eq.error case final error?)
              ListTile(
                leading: const Icon(Icons.error_outline_rounded),
                title: Text(error),
              ),
            const SizedBox(height: 12),
            if (eq.mode == EqMode.basic)
              _BasicBands(equalizer: equalizer)
            else
              // Not const: it must rebuild with every change.
              _AdvancedBands(),
          ],
        ),
      ),
    );
  }
}

/// Presets as a row of chips; [extra] adds custom ones.
class _PresetChips extends StatelessWidget {
  const _PresetChips({required this.onPreset, this.extra = const []});

  final void Function(double Function(double hertz) preset) onPreset;
  final List<Widget> extra;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 48,
    child: ListView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      children: [
        ...extra,
        for (final MapEntry(:key, :value) in equalizerPresets.entries)
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ActionChip(
              label: Text(key),
              onPressed: () => onPreset(value),
            ),
          ),
      ],
    ),
  );
}

/// The phone's own equalizer: usually 5 bands.
class _BasicBands extends StatelessWidget {
  const _BasicBands({required this.equalizer});

  final AndroidEqualizer equalizer;

  Future<void> _save() async {
    final bands = (await equalizer.parameters).bands;
    await SettingsStore().saveEqualizer(AdvancedEq.instance.on, [
      for (final band in bands) band.gain,
    ]);
  }

  @override
  Widget build(BuildContext context) =>
      FutureBuilder<AndroidEqualizerParameters>(
        future: equalizer.parameters,
        builder: (context, snapshot) {
          final parameters = snapshot.data;
          if (parameters == null) {
            return const Padding(
              padding: EdgeInsets.all(24),
              child: Text('Play a song to adjust the bands.'),
            );
          }
          final min = parameters.minDecibels;
          final max = parameters.maxDecibels;
          return Column(
            children: [
              _PresetChips(
                onPreset: (preset) async {
                  for (final band in parameters.bands) {
                    await band.setGain(
                      preset(band.centerFrequency).clamp(min, max),
                    );
                  }
                  await _save();
                },
              ),
              const SizedBox(height: 16),
              SizedBox(
                height: 300,
                child: Row(
                  children: [
                    for (final band in parameters.bands)
                      Expanded(
                        child: StreamBuilder<double>(
                          stream: band.gainStream,
                          initialData: band.gain,
                          builder: (context, gain) => _BandSlider(
                            label: _hertz(band.centerFrequency),
                            value: (gain.data ?? 0).clamp(min, max),
                            min: min,
                            max: max,
                            onChanged: band.setGain,
                            onChangeEnd: (_) => _save(),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: Text(
                  'Want more bands? Switch to Advanced for 10 or 31 bands, '
                  'a preamp and your own presets.',
                ),
              ),
            ],
          );
        },
      );
}

class _BandSlider extends StatelessWidget {
  const _BandSlider({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.onChangeEnd,
    this.onReset,
  });

  final String label;
  final double value;
  final double min;
  final double max;
  final ValueChanged<double> onChanged;
  final ValueChanged<double>? onChangeEnd;
  final VoidCallback? onReset;

  @override
  Widget build(BuildContext context) {
    final small = Theme.of(context).textTheme.labelSmall;
    return GestureDetector(
      onDoubleTap: onReset,
      child: Column(
        children: [
          Text(_db(value), style: small),
          Expanded(
            child: RotatedBox(
              quarterTurns: 3,
              child: Slider(
                min: min,
                max: max,
                // Half-dB steps.
                divisions: ((max - min) * 2).round(),
                value: value,
                onChanged: onChanged,
                onChangeEnd: onChangeEnd,
              ),
            ),
          ),
          Text(label, style: small),
        ],
      ),
    );
  }
}

class _AdvancedBands extends StatelessWidget {
  // ignore: prefer_const_constructors_in_immutables
  _AdvancedBands();

  Future<void> _savePreset(BuildContext context) async {
    final name = TextEditingController();
    final value = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Save as a preset'),
        content: TextField(
          controller: name,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Preset name'),
          onSubmitted: (text) => Navigator.pop(dialog, text),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, name.text),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    name.dispose();
    if (value != null && value.trim().isNotEmpty) {
      await AdvancedEq.instance.saveCustom(value);
    }
  }

  @override
  Widget build(BuildContext context) {
    final eq = AdvancedEq.instance;
    final centers = bandCenters(eq.bandCount);
    const range = advancedRangeDb;
    final many = eq.bandCount > 10;
    final colors = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              const Text('Bands'),
              const SizedBox(width: 12),
              SegmentedButton<int>(
                segments: [
                  for (final count in advancedBandCounts)
                    ButtonSegment(value: count, label: Text('$count')),
                ],
                selected: {eq.bandCount},
                onSelectionChanged: (value) => eq.setBandCount(value.first),
              ),
              const Spacer(),
              IconButton(
                tooltip: 'Save as a preset',
                onPressed: () => _savePreset(context),
                icon: const Icon(Icons.bookmark_add_outlined),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        _PresetChips(
          onPreset: eq.applyPreset,
          extra: [
            for (final name in eq.custom.keys)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: GestureDetector(
                  onLongPress: () => showDialog<void>(
                    context: context,
                    builder: (dialog) => AlertDialog(
                      title: Text('Delete $name?'),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(dialog),
                          child: const Text('Cancel'),
                        ),
                        FilledButton(
                          onPressed: () {
                            Navigator.pop(dialog);
                            eq.deleteCustom(name);
                          },
                          child: const Text('Delete'),
                        ),
                      ],
                    ),
                  ),
                  child: ActionChip(
                    avatar: const Icon(Icons.bookmark_rounded, size: 18),
                    label: Text(name),
                    onPressed: () => eq.applyCustom(name),
                  ),
                ),
              ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: SizedBox(
            height: 90,
            child: CustomPaint(
              size: Size.infinite,
              painter: _CurvePainter(
                centers,
                eq.gains,
                colors.primary,
                colors.outlineVariant,
              ),
            ),
          ),
        ),
        SizedBox(
          height: 300,
          child: LayoutBuilder(
            builder: (context, box) {
              // 31 bands scroll sideways at a width a finger can hit.
              final width = many ? 40.0 : box.maxWidth / centers.length;
              return ListView.builder(
                scrollDirection: Axis.horizontal,
                physics: many
                    ? const BouncingScrollPhysics()
                    : const NeverScrollableScrollPhysics(),
                itemCount: centers.length,
                itemBuilder: (context, i) => SizedBox(
                  width: width,
                  child: _BandSlider(
                    label: _hertz(centers[i]),
                    value: eq.gains[i],
                    min: -range,
                    max: range,
                    onChanged: (db) => eq.setGain(i, db),
                    onChangeEnd: (_) => eq.save(),
                    onReset: () => eq.setGain(i, 0).then((_) => eq.save()),
                  ),
                ),
              );
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Text('Preamp ${_db(eq.preamp)} dB'),
        ),
        Slider(
          min: -12,
          max: 6,
          divisions: 36,
          value: eq.preamp.clamp(-12, 6),
          onChanged: eq.setPreamp,
          onChangeEnd: (_) => eq.save(),
        ),
        SwitchListTile(
          title: const Text('Prevent clipping'),
          subtitle: Text(
            eq.preventClipping
                ? 'Lowers the volume by your biggest boost '
                      '(${_db(eq.gains.fold(0.0, math.max))} dB), so boosts '
                      "don't distort"
                : 'Off: big boosts can distort; a limiter still catches peaks',
          ),
          value: eq.preventClipping,
          onChanged: eq.setPreventClipping,
        ),
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 4, 16, 0),
          child: Text('Double-tap a band to reset it to 0.'),
        ),
      ],
    );
  }
}

/// The equalizer curve on a log-frequency axis, with the 0 dB line.
class _CurvePainter extends CustomPainter {
  _CurvePainter(this.centers, this.gains, this.color, this.grid);

  final List<double> centers;
  final List<double> gains;
  final Color color;
  final Color grid;

  @override
  void paint(Canvas canvas, Size size) {
    const lo = 20.0, hi = 20000.0;
    double x(double hz) =>
        size.width * (math.log(hz / lo) / math.log(hi / lo)).clamp(0.0, 1.0);
    double y(double db) =>
        size.height / 2 - db / advancedRangeDb * size.height / 2;
    canvas.drawLine(
      Offset(0, size.height / 2),
      Offset(size.width, size.height / 2),
      Paint()..color = grid,
    );
    final shape = curve([
      for (final (i, hz) in centers.indexed) (hz, gains[i]),
    ]);
    final path = Path();
    for (var px = 0.0; px <= size.width; px += 2) {
      final hz = lo * math.pow(hi / lo, px / size.width);
      final point = Offset(px, y(shape(hz.toDouble())));
      px == 0
          ? path.moveTo(point.dx, point.dy)
          : path.lineTo(point.dx, point.dy);
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5,
    );
    for (final (i, hz) in centers.indexed) {
      canvas.drawCircle(
        Offset(x(hz), y(gains[i])),
        2.5,
        Paint()..color = color,
      );
    }
  }

  @override
  bool shouldRepaint(_CurvePainter old) =>
      old.gains != gains || old.color != color;
}
