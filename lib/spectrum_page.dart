import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'music_library.dart';
import 'song.dart';
import 'spectrum.dart';

/// Spectrograms of one song, or two side by side to compare files, such as a
/// FLAC and an MP3 of the same song.
class SpectrumPage extends StatefulWidget {
  const SpectrumPage({super.key, required this.song, required this.library});

  final Song song;

  /// Songs offered for comparing.
  final List<Song> library;

  @override
  State<SpectrumPage> createState() => _SpectrumPageState();
}

class _SpectrumPageState extends State<SpectrumPage> {
  Song? _other;

  Future<void> _pickOther() async {
    final picked = await showModalBottomSheet<Song>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _SongPicker(song: widget.song, library: widget.library),
    );
    if (picked != null) setState(() => _other = picked);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Audio spectrum'),
        actions: [
          TextButton.icon(
            onPressed: _pickOther,
            icon: const Icon(Icons.compare_arrows_rounded),
            label: Text(_other == null ? 'Compare' : 'Change'),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          _SpectrumCard(song: widget.song),
          if (_other case final other?) ...[
            const SizedBox(height: 16),
            _SpectrumCard(
              song: other,
              onClose: () => setState(() => _other = null),
            ),
          ] else
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Text(
                'Brighter means louder. Lossy files like MP3 cut off the '
                'highest sounds, so their picture stops short of the top. '
                'Tap Compare to see another file of this song next to it.',
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _SpectrumCard extends StatelessWidget {
  const _SpectrumCard({required this.song, this.onClose});

  final Song song;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    song.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                if (onClose != null)
                  IconButton(
                    tooltip: 'Stop comparing',
                    onPressed: onClose,
                    icon: const Icon(Icons.close_rounded),
                  ),
              ],
            ),
            FutureBuilder(
              future: MusicLibrary().loadAudioInfo(song),
              builder: (context, info) => Text(
                [
                  song.format,
                  if (info.data?['sampleRate'] case final int rate)
                    '${(rate / 1000).toStringAsFixed(1)} kHz',
                  if (info.data?['bits'] case final int bits when bits > 0)
                    '$bits-bit',
                  if (info.data?['bitrate'] case final int bitrate)
                    '${(bitrate / 1000).round()} kbps',
                ].join(' · '),
                style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
              ),
            ),
            const SizedBox(height: 12),
            FutureBuilder(
              future: MusicLibrary.spectrum(song),
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const SizedBox(
                    height: 220,
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CircularProgressIndicator(),
                          SizedBox(height: 12),
                          Text('Reading the whole song...'),
                        ],
                      ),
                    ),
                  );
                }
                final spectrum = snapshot.data;
                if (spectrum == null) {
                  return const SizedBox(
                    height: 80,
                    child: Center(child: Text('This file could not be read.')),
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _Spectrogram(spectrum: spectrum),
                    const SizedBox(height: 12),
                    Text(spectrumVerdict(song.format, spectrum)),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

/// Black, through blue, purple, red and yellow, to white, like Spek.
const _palette = [
  Color(0xFF000000),
  Color(0xFF0B0B4A),
  Color(0xFF5A0E8C),
  Color(0xFFC0185A),
  Color(0xFFF2611D),
  Color(0xFFF7D23E),
  Color(0xFFFFFFFF),
];

Color _heat(double t) {
  final scaled = t.clamp(0.0, 1.0) * (_palette.length - 1);
  final i = scaled.floor().clamp(0, _palette.length - 2);
  return Color.lerp(_palette[i], _palette[i + 1], scaled - i)!;
}

Future<ui.Image> _image(Spectrum spectrum) {
  final pixels = Uint8List(spectrum.columns * spectrum.rows * 4);
  final colors = [for (var v = 0; v < 256; v++) _heat(v / 255)];
  for (var c = 0; c < spectrum.columns; c++) {
    for (var row = 0; row < spectrum.rows; row++) {
      final color = colors[spectrum.level(c, row)];
      // Row 0 is 0 Hz, drawn at the bottom.
      final at = ((spectrum.rows - 1 - row) * spectrum.columns + c) * 4;
      pixels[at] = (color.r * 255).round();
      pixels[at + 1] = (color.g * 255).round();
      pixels[at + 2] = (color.b * 255).round();
      pixels[at + 3] = 255;
    }
  }
  return ui.ImmutableBuffer.fromUint8List(pixels).then((buffer) async {
    final descriptor = ui.ImageDescriptor.raw(
      buffer,
      width: spectrum.columns,
      height: spectrum.rows,
      pixelFormat: ui.PixelFormat.rgba8888,
    );
    final codec = await descriptor.instantiateCodec();
    return (await codec.getNextFrame()).image;
  });
}

class _Spectrogram extends StatefulWidget {
  const _Spectrogram({required this.spectrum});

  final Spectrum spectrum;

  @override
  State<_Spectrogram> createState() => _SpectrogramState();
}

class _SpectrogramState extends State<_Spectrogram> {
  late final Future<ui.Image> _picture = _image(widget.spectrum);

  @override
  Widget build(BuildContext context) {
    final spectrum = widget.spectrum;
    final labelStyle = Theme.of(context).textTheme.labelSmall;
    final top = spectrum.nyquist / 1000;
    final step = top > 30 ? 10 : 5;
    const height = 220.0;
    return SizedBox(
      height: height,
      child: Row(
        children: [
          // Frequency axis in kHz.
          SizedBox(
            width: 40,
            child: Stack(
              children: [
                for (var khz = 0; khz <= top; khz += step)
                  Positioned(
                    right: 6,
                    bottom: (khz / top * height - 6).clamp(0, height - 14),
                    child: Text('${khz}k', style: labelStyle),
                  ),
              ],
            ),
          ),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: FutureBuilder(
                future: _picture,
                builder: (context, image) => Stack(
                  fit: StackFit.expand,
                  children: [
                    if (image.data case final picture?)
                      RawImage(
                        image: picture,
                        fit: BoxFit.fill,
                        filterQuality: FilterQuality.medium,
                      )
                    else
                      const ColoredBox(color: Colors.black),
                    // No line at the top edge for a full-range file.
                    if (spectrum.cutoffHz < spectrum.nyquist * 0.99)
                      CustomPaint(
                        painter: _CutoffPainter(
                          spectrum.cutoffHz / spectrum.nyquist,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A dashed line where the sound stops.
class _CutoffPainter extends CustomPainter {
  const _CutoffPainter(this.fraction);

  final double fraction;

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height * (1 - fraction.clamp(0.0, 1.0));
    final paint = Paint()
      ..color = Colors.white70
      ..strokeWidth = 1.5;
    for (var x = 0.0; x < size.width; x += 10) {
      canvas.drawLine(Offset(x, y), Offset(x + 5, y), paint);
    }
  }

  @override
  bool shouldRepaint(_CutoffPainter old) => old.fraction != fraction;
}

/// Library songs to compare with; other files of the same title come first.
class _SongPicker extends StatefulWidget {
  const _SongPicker({required this.song, required this.library});

  final Song song;
  final List<Song> library;

  @override
  State<_SongPicker> createState() => _SongPickerState();
}

class _SongPickerState extends State<_SongPicker> {
  var _query = '';

  @override
  Widget build(BuildContext context) {
    final title = widget.song.title.toLowerCase();
    final query = _query.toLowerCase();
    final others = widget.library
        .where(
          (song) =>
              song.id != widget.song.id &&
              (query.isEmpty ||
                  song.title.toLowerCase().contains(query) ||
                  song.artist.toLowerCase().contains(query)),
        )
        .toList();
    // Stable sort: same-title files first, library order otherwise.
    final sameTitle = others.where((s) => s.title.toLowerCase() == title);
    final rest = others.where((s) => s.title.toLowerCase() != title);
    final shown = [...sameTitle, ...rest];
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.8,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: TextField(
              decoration: const InputDecoration(
                hintText: 'Search songs',
                prefixIcon: Icon(Icons.search_rounded),
              ),
              onChanged: (value) => setState(() => _query = value.trim()),
            ),
          ),
          Expanded(
            child: ListView.builder(
              itemCount: shown.length,
              itemBuilder: (context, index) {
                final song = shown[index];
                return ListTile(
                  title: Text(
                    song.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    '${song.artist} · ${song.format}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: song.title.toLowerCase() == title
                      ? const Icon(Icons.content_copy_rounded)
                      : null,
                  onTap: () => Navigator.pop(context, song),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
