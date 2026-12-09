import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'listening_history.dart';
import 'player_controller.dart';
import 'song.dart';

/// Audiobooks: ones Android marks as such, .m4b files, the "Audiobook"
/// genre, or files in a folder whose name has "audiobook" in it. They are kept out of the music library.
bool isAudiobook(Song song) =>
    song.audiobook ||
    song.format == 'M4B' ||
    song.genre.toLowerCase().contains('audiobook') ||
    song.folder.toLowerCase().contains('audiobook');

/// A book is an album (by its album artist); its files are its chapters.
String bookOf(Song song) => '${song.albumArtist}\u0000${song.album}';

/// Each book with its chapters in order, books by title.
Map<String, List<Song>> booksIn(List<Song> songs) {
  final books = <String, List<Song>>{};
  for (final song in songs.where(isAudiobook)) {
    (books[bookOf(song)] ??= []).add(song);
  }
  for (final chapters in books.values) {
    chapters.sort((a, b) {
      final byTrack = a.track.compareTo(b.track);
      return byTrack != 0 ? byTrack : a.fileName.compareTo(b.fileName);
    });
  }
  return Map.fromEntries(
    books.entries.toList()..sort(
      (a, b) => a.value.first.album.toLowerCase().compareTo(
        b.value.first.album.toLowerCase(),
      ),
    ),
  );
}

/// Where each book was left: its chapter (by [Song.key]) and position.
class Bookmarks extends ChangeNotifier {
  Bookmarks._();

  // shortcut: one app-wide store, like PlaylistStore.
  static final instance = Bookmarks._().._load();

  static const _key = 'audiobook_bookmarks';
  Map<String, ({String chapter, int ms})> _marks = {};

  ({String chapter, int ms})? of(String book) => _marks[book];

  Future<void> save(Song song, Duration position) async {
    final mark = (chapter: song.key, ms: position.inMilliseconds);
    final old = _marks[bookOf(song)];
    if (old == mark) return;
    // Pausing from a headset or the notification briefly reports 0; never
    // let that throw away the place in the chapter. [clear] starts over.
    if (old?.chapter == mark.chapter && mark.ms < 1000 && old!.ms > mark.ms) {
      return;
    }
    _marks[bookOf(song)] = mark;
    notifyListeners();
    await _store();
  }

  /// Forgets where [book] was left, so it starts over.
  Future<void> clear(String book) async {
    if (_marks.remove(book) == null) return;
    notifyListeners();
    await _store();
  }

  Future<void> _store() async =>
      (await SharedPreferences.getInstance()).setString(
        _key,
        jsonEncode({
          for (final MapEntry(:key, :value) in _marks.entries)
            key: {'c': value.chapter, 'ms': value.ms},
        }),
      );

  Future<void> _load() async {
    final json = (await SharedPreferences.getInstance()).getString(_key);
    if (json == null) return;
    _marks = {
      for (final MapEntry(:key, :value)
          in (jsonDecode(json) as Map<String, dynamic>).entries)
        key: (chapter: value['c'] as String, ms: value['ms'] as int),
    };
    notifyListeners();
  }
}

/// The chapter to resume [chapters] at and where in it; the start when the
/// book was never played or its chapter is gone.
({int index, Duration position}) resumePoint(
  List<Song> chapters,
  ({String chapter, int ms})? mark,
) {
  final index = mark == null
      ? -1
      : chapters.indexWhere((song) => song.key == mark.chapter);
  return index < 0
      ? (index: 0, position: Duration.zero)
      : (index: index, position: Duration(milliseconds: mark!.ms));
}

class AudiobooksPage extends StatelessWidget {
  const AudiobooksPage({super.key, required this.songs, required this.player});

  /// The whole library; only its audiobooks are shown.
  final List<Song> songs;
  final PlayerController player;

  Future<void> _play(
    BuildContext context,
    List<Song> chapters, {
    bool fromStart = false,
  }) async {
    if (fromStart) await Bookmarks.instance.clear(bookOf(chapters.first));
    final at = resumePoint(
      chapters,
      Bookmarks.instance.of(bookOf(chapters.first)),
    );
    await player.playAt(
      at.index,
      order: chapters,
      position: at.position,
      source: PlaySource.audiobook,
    );
  }

  @override
  Widget build(BuildContext context) {
    final books = booksIn(songs).values.toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Audiobooks')),
      body: books.isEmpty
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(32),
                child: Text(
                  'No audiobooks yet. Nova treats .m4b files, songs with the '
                  'genre "Audiobook", and files in a folder named Audiobooks '
                  'as books. Each album is one book.',
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : ListenableBuilder(
              listenable: Bookmarks.instance,
              builder: (context, _) => ListView.builder(
                itemCount: books.length,
                itemBuilder: (context, i) {
                  final chapters = books[i];
                  final first = chapters.first;
                  final mark = Bookmarks.instance.of(bookOf(first));
                  final at = resumePoint(chapters, mark);
                  final where = mark == null
                      ? 'Not started'
                      : chapters.length > 1
                      ? 'Chapter ${at.index + 1} of ${chapters.length} · '
                            '${_clock(at.position)}'
                      : '${_clock(at.position)} of '
                            '${_clock(first.duration)}';
                  return ListTile(
                    leading: const Icon(Icons.menu_book_rounded),
                    title: Text(first.album),
                    subtitle: Text('${first.albumArtist}\n$where'),
                    isThreeLine: true,
                    onTap: () => _play(context, chapters),
                    trailing: mark == null
                        ? null
                        : IconButton(
                            tooltip: 'Start over',
                            onPressed: () =>
                                _play(context, chapters, fromStart: true),
                            icon: const Icon(Icons.replay_rounded),
                          ),
                  );
                },
              ),
            ),
    );
  }
}

String _clock(Duration time) {
  final h = time.inHours;
  final m = time.inMinutes % 60;
  final s = (time.inSeconds % 60).toString().padLeft(2, '0');
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$s' : '$m:$s';
}
