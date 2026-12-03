import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'lyrics.dart';
import 'music_library.dart';
import 'player_controller.dart';
import 'song.dart';

/// Write or fix a song's lyrics, then time them by tapping along as it plays.
/// Saves "Song.lrc" next to the song, like downloaded lyrics.
class LyricsEditorPage extends StatefulWidget {
  const LyricsEditorPage({
    super.key,
    required this.song,
    required this.controller,
    this.lines = const [],
  });

  final Song song;
  final PlayerController controller;

  /// The lyrics the song has now, if any.
  final List<LyricLine> lines;

  @override
  State<LyricsEditorPage> createState() => _LyricsEditorPageState();
}

class _LyricsEditorPageState extends State<LyricsEditorPage> {
  late final _text = TextEditingController(text: editableLyrics(widget.lines));

  /// The lyrics were synced, so their text shows with its times.
  late final _wasSynced = widget.lines.any((line) => line.time != null);

  /// The lines being timed; null while editing the text.
  List<String>? _syncing;
  final _times = <Duration>[];
  final _nextLine = GlobalKey();
  bool _saving = false;

  List<String> get _typedLines => [
    for (final line in parseLyrics(_text.text))
      if (line.text.isNotEmpty) line.text,
  ];

  bool get _isCurrentSong =>
      widget.controller.currentSong?.id == widget.song.id;

  void _startSync() {
    if (!_isCurrentSong) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Play this song to time its lyrics.')),
      );
      return;
    }
    widget.controller.player.seek(Duration.zero);
    widget.controller.player.play();
    setState(() {
      _syncing = _typedLines;
      _times.clear();
    });
  }

  void _tap() {
    HapticFeedback.lightImpact();
    setState(() => _times.add(widget.controller.player.position));
    _follow();
  }

  /// Keeps the next line to tap in view.
  void _follow() => WidgetsBinding.instance.addPostFrameCallback((_) {
    final next = _nextLine.currentContext;
    if (next != null) {
      Scrollable.ensureVisible(
        next,
        alignment: 0.3,
        duration: const Duration(milliseconds: 250),
      );
    }
  });

  /// Takes back the last tap and replays from a few seconds before it.
  void _undo() {
    if (_times.isEmpty) return;
    final last = _times.removeLast();
    final back = last - const Duration(seconds: 3);
    widget.controller.player.seek(back.isNegative ? Duration.zero : back);
    setState(() {});
    _follow();
  }

  Future<void> _save() async {
    final lines = _syncing;
    final text = lines == null || _times.isEmpty
        ? _text.text.trim()
        : toLrc([
            for (var i = 0; i < lines.length; i++)
              LyricLine(i < _times.length ? _times[i] : null, lines[i]),
          ]);
    if (text.isEmpty) return;
    setState(() => _saving = true);
    try {
      await MusicLibrary().saveDownloadedLyrics(widget.song, text);
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not save the lyrics.')),
      );
    }
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final lines = _syncing;
    final colors = Theme.of(context).colorScheme;
    final timedAll = lines != null && _times.length >= lines.length;
    return Scaffold(
      appBar: AppBar(
        title: Text(lines == null ? 'Edit lyrics' : 'Tap along'),
        actions: [
          TextButton(
            onPressed: _saving ? null : _save,
            child: Text(
              lines != null && _times.isNotEmpty && !timedAll
                  ? 'Save timed lines'
                  : 'Save',
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: lines == null
            ? Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _text,
                        maxLines: null,
                        expands: true,
                        textAlignVertical: TextAlignVertical.top,
                        decoration: const InputDecoration(
                          hintText: 'Paste or type the lyrics, one line each',
                        ),
                      ),
                    ),
                    if (_wasSynced)
                      const Padding(
                        padding: EdgeInsets.only(top: 12),
                        child: Text(
                          'Keep the [time] before each line. A line without '
                          'one is not shown.',
                        ),
                      ),
                    const SizedBox(height: 12),
                    ListenableBuilder(
                      listenable: _text,
                      builder: (context, _) => FilledButton.icon(
                        onPressed: _typedLines.isEmpty ? null : _startSync,
                        icon: const Icon(Icons.timer_outlined),
                        label: const Text('Time the lines'),
                      ),
                    ),
                  ],
                ),
              )
            : Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      'Tap when each line starts. Saving keeps the lines '
                      'you timed.',
                      style: TextStyle(color: colors.onSurfaceVariant),
                    ),
                  ),
                  Expanded(
                    child: ListView.builder(
                      itemCount: lines.length,
                      itemBuilder: (context, i) => ListTile(
                        key: i == _times.length ? _nextLine : null,
                        dense: true,
                        selected: i == _times.length,
                        leading: SizedBox(
                          width: 56,
                          child: Text(
                            i < _times.length ? _clock(_times[i]) : '',
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                        title: Text(
                          lines[i],
                          style: TextStyle(
                            fontWeight: i == _times.length
                                ? FontWeight.bold
                                : null,
                          ),
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Row(
                      children: [
                        IconButton.outlined(
                          tooltip: 'Undo last tap',
                          onPressed: _times.isEmpty ? null : _undo,
                          icon: const Icon(Icons.undo_rounded),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: SizedBox(
                            height: 72,
                            child: FilledButton(
                              onPressed: timedAll ? null : _tap,
                              child: Text(
                                timedAll ? 'All lines timed' : 'Tap',
                                style: const TextStyle(fontSize: 20),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

String _clock(Duration time) =>
    '${time.inMinutes}:${(time.inSeconds % 60).toString().padLeft(2, '0')}';
