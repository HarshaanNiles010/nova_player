import 'package:flutter/material.dart';

import 'quality_scan.dart';
import 'song.dart';
import 'spectrum.dart';
import 'spectrum_page.dart';

/// Settings → Library quality scan: checks every lossless file for a lossy
/// encoder's cut-off and lists the ones that are not what they claim.
class QualityScanPage extends StatefulWidget {
  const QualityScanPage({super.key, required this.library});

  final List<Song> library;

  @override
  State<QualityScanPage> createState() => _QualityScanPageState();
}

class _QualityScanPageState extends State<QualityScanPage> {
  final _scan = QualityScan.instance;

  @override
  void initState() {
    super.initState();
    _scan.load();
  }

  String _left(Duration d) => d.inHours > 0
      ? 'about ${d.inHours} h ${d.inMinutes % 60} min left'
      : d.inMinutes > 0
      ? 'about ${d.inMinutes} min left'
      : 'less than a minute left';

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _scan,
      builder: (context, _) {
        final files = QualityScan.losslessFiles(widget.library);
        final byQuality = <SpectrumQuality, List<Song>>{};
        var unreadable = 0;
        for (final song in files) {
          final result = _scan.results[scanKey(song)];
          if (result == null) continue;
          if (result.cutoffHz < 0) {
            unreadable++;
          } else {
            (byQuality[QualityScan.qualityOfCutoff(song, result)] ??= []).add(
              song,
            );
          }
        }
        final checked = files
            .where((s) => _scan.results.containsKey(scanKey(s)))
            .length;
        final colors = Theme.of(context).colorScheme;
        return Scaffold(
          appBar: AppBar(
            title: const Text('Library quality scan'),
            actions: [
              if (!_scan.running && checked > 0)
                PopupMenuButton<String>(
                  onSelected: (_) => _scan.start(widget.library, again: true),
                  itemBuilder: (_) => const [
                    PopupMenuItem(
                      value: 'again',
                      child: Text('Check every file again'),
                    ),
                  ],
                ),
            ],
          ),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '$checked of ${files.length} lossless files checked',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 8),
                      LinearProgressIndicator(
                        value: files.isEmpty ? 0 : checked / files.length,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      const SizedBox(height: 8),
                      if (_scan.running) ...[
                        Text(
                          'Checking ${_scan.current?.title ?? '...'}'
                          '${_scan.remaining == null ? '' : ' · ${_left(_scan.remaining!)}'}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'You can leave this page; the scan carries on while '
                          'Nova is open. Stopping keeps what was found.',
                          style: TextStyle(color: colors.onSurfaceVariant),
                        ),
                      ] else
                        Text(
                          checked == files.length && files.isNotEmpty
                              ? 'Every lossless file is checked. New or '
                                    'changed files are checked next time.'
                              : 'Nova plays a few seconds from three places '
                                    'in each file and looks for where the '
                                    'sound stops, like the Audio spectrum.',
                          style: TextStyle(color: colors.onSurfaceVariant),
                        ),
                      const SizedBox(height: 12),
                      if (_scan.running)
                        OutlinedButton.icon(
                          onPressed: _scan.stop,
                          icon: const Icon(Icons.stop_rounded),
                          label: const Text('Stop'),
                        )
                      else if (checked < files.length)
                        FilledButton.icon(
                          onPressed: () => _scan.start(widget.library),
                          icon: const Icon(Icons.play_arrow_rounded),
                          label: Text(
                            checked == 0
                                ? 'Scan ${files.length} files'
                                : 'Scan the ${files.length - checked} left',
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              if (checked > 0) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _Count(
                      'Real lossless',
                      byQuality[SpectrumQuality.fullRange]?.length ?? 0,
                    ),
                    _Count(
                      'Probably from a lossy file',
                      byQuality[SpectrumQuality.fromLossy]?.length ?? 0,
                    ),
                    _Count(
                      'Upsampled',
                      byQuality[SpectrumQuality.upsampled]?.length ?? 0,
                    ),
                    if (unreadable > 0) _Count("Couldn't read", unreadable),
                  ],
                ),
              ],
              _Section(
                title: 'PROBABLY MADE FROM A LOSSY FILE',
                note:
                    'Lossless files whose sound stops where an MP3 or AAC '
                    "would. They sound no better than that file. A very quiet "
                    'recording can show up here too; tap one to see its full '
                    'spectrum.',
                songs: byQuality[SpectrumQuality.fromLossy] ?? const [],
                scan: _scan,
                library: widget.library,
              ),
              _Section(
                title: 'UPSAMPLED',
                note:
                    'High sample rate files with only CD-quality sound in '
                    'them: the extra size adds nothing.',
                songs: byQuality[SpectrumQuality.upsampled] ?? const [],
                scan: _scan,
                library: widget.library,
              ),
            ],
          ),
        );
      },
    );
  }
}

class _Count extends StatelessWidget {
  const _Count(this.label, this.count);

  final String label;
  final int count;

  @override
  Widget build(BuildContext context) => Chip(label: Text('$label · $count'));
}

class _Section extends StatelessWidget {
  const _Section({
    required this.title,
    required this.note,
    required this.songs,
    required this.scan,
    required this.library,
  });

  final String title;
  final String note;
  final List<Song> songs;
  final QualityScan scan;
  final List<Song> library;

  @override
  Widget build(BuildContext context) {
    if (songs.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    // Lowest cut-off first: the most obvious cases.
    final sorted = [...songs]
      ..sort(
        (a, b) => scan.results[scanKey(a)]!.cutoffHz.compareTo(
          scan.results[scanKey(b)]!.cutoffHz,
        ),
      );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 24, 4, 4),
          child: Text(
            '$title · ${songs.length}',
            style: theme.textTheme.labelLarge?.copyWith(
              color: theme.colorScheme.primary,
              fontWeight: FontWeight.w900,
              letterSpacing: 1.4,
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
          child: Text(
            note,
            style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
          ),
        ),
        for (final song in sorted)
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 4),
            title: Text(
              song.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              '${song.artist} · ${song.format} · stops at '
              '${(scan.results[scanKey(song)]!.cutoffHz / 1000).toStringAsFixed(1)} kHz',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: const Icon(Icons.graphic_eq_rounded),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => SpectrumPage(song: song, library: library),
              ),
            ),
          ),
      ],
    );
  }
}
