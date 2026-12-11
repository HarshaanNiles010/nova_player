import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'downloads.dart';
import 'music_library.dart';
import 'quality_scan.dart';
import 'song.dart';

/// Downloads covers for albums that have none and lyrics for songs that have
/// none, across the whole library. Started by hand from Settings. Never
/// replaces anything: songs with a cover or lyrics are skipped.
/// One album's cover, or one song's lyrics.
typedef BulkTask = ({List<Song> songs, bool cover});

/// [tasks] as JSON: [cover, [song ids]] each.
String encodeTasks(List<BulkTask> tasks) => jsonEncode([
  for (final task in tasks)
    [task.cover, for (final song in task.songs) song.id],
]);

/// [encodeTasks]' tasks, with songs no longer in [library] left out.
List<BulkTask> decodeTasks(String json, List<Song> library) {
  final byId = {for (final song in library) song.id: song};
  try {
    return [
      for (final item in jsonDecode(json) as List<dynamic>)
        if (item case [final bool cover, ...final ids])
          if ([for (final id in ids) ?byId[id]] case final songs
              when songs.isNotEmpty)
            (songs: songs, cover: cover),
    ];
  } catch (_) {
    return const []; // damaged: Start over still works
  }
}

const _leftKey = 'bulk_download_left';

class BulkDownload extends ChangeNotifier {
  BulkDownload._();

  static final instance = BulkDownload._();

  bool covers = true;
  bool lyrics = true;

  bool running = false;
  bool _stop = false;
  int done = 0;
  int total = 0;
  String current = '';
  int coversSaved = 0;
  int lyricsSaved = 0;
  int notFound = 0;
  String? stoppedBecause;

  void choose({bool? covers, bool? lyrics}) {
    this.covers = covers ?? this.covers;
    this.lyrics = lyrics ?? this.lyrics;
    notifyListeners();
  }

  /// Work not done in the last run: the sites could not be reached, or it
  /// was stopped first. [retry] does only these.
  List<BulkTask> _left = const [];
  int get left => _left.length;
  bool _restored = false;

  /// Reads back what the last run left, so Retry works after a restart.
  Future<void> restore(List<Song> library) async {
    if (_restored || running) return;
    _restored = true;
    final saved = (await SharedPreferences.getInstance()).getString(_leftKey);
    if (saved != null) _left = decodeTasks(saved, library);
    notifyListeners();
  }

  Future<void> _saveLeft(List<BulkTask> left) async =>
      (await SharedPreferences.getInstance()).setString(
        _leftKey,
        encodeTasks(left),
      );

  Future<void> start(List<Song> library) {
    final albums = <String, List<Song>>{};
    if (covers) {
      for (final song in library) {
        if (song.album == 'Unknown album') continue;
        (albums['${song.album}\u0000${song.albumArtist}'] ??= []).add(song);
      }
    }
    return _run([
      for (final album in albums.values) (songs: album, cover: true),
      if (lyrics)
        for (final song in library) (songs: [song], cover: false),
    ]);
  }

  Future<void> retry() => _run(_left);

  Future<void> _run(List<BulkTask> tasks) async {
    if (running || QualityScan.instance.running || tasks.isEmpty) return;
    running = true;
    _stop = false;
    done = coversSaved = lyricsSaved = notFound = 0;
    total = tasks.length;
    stoppedBecause = null;
    final failed = <BulkTask>[];
    notifyListeners();
    _service.setMethodCallHandler((call) async {
      if (call.method == 'stop') stop();
    });
    var offline = 0; // sites unreachable this many times in a row
    var next = 0;
    try {
      for (; next < tasks.length && !_stop && offline < 10; next++) {
        final task = tasks[next];
        final first = task.songs.first;
        current = task.cover
            ? 'Cover of ${first.album}'
            : 'Lyrics of ${first.title}';
        notifyListeners();
        unawaited(_notify());
        try {
          if (task.cover) {
            await _cover(task.songs);
          } else {
            await _lyrics(first);
          }
          offline = 0;
        } catch (_) {
          offline++;
          failed.add(task);
        }
        done++;
        // Saved as it goes, so Retry knows what is left if Nova is closed.
        if (done % 20 == 0) {
          await _saveLeft([...failed, ...tasks.skip(next + 1)]);
        }
        notifyListeners();
      }
      if (offline >= 10) {
        stoppedBecause = 'Stopped: the download sites could not be reached.';
      }
    } finally {
      _left = [...failed, ...tasks.skip(next)];
      _restored = true; // newer than anything saved
      await _saveLeft(_left);
      running = false;
      current = '';
      await _hide();
      notifyListeners();
    }
  }

  /// Throws when no cover site could be reached.
  Future<void> _cover(List<Song> album) async {
    final first = album.first;
    if (MusicLibrary.hasCover(first) ||
        await MusicLibrary().loadThumbnail(first, 64) != null) {
      return; // has art, saved or in the file
    }
    try {
      final cover = await downloadMatchingCover(first);
      if (cover == null) {
        notFound++;
        return;
      }
      for (final track in album) {
        await MusicLibrary().saveCover(track, cover);
      }
      coversSaved++;
    } finally {
      // MusicBrainz allows one request per second.
      await Future<void>.delayed(const Duration(seconds: 1));
    }
  }

  /// Throws when no lyrics site could be reached.
  Future<void> _lyrics(Song song) async {
    if (await MusicLibrary().loadLyrics(song, remember: false) != null) {
      return;
    }
    final found = await fetchLyrics(song);
    if (found == null) {
      notFound++;
    } else {
      await MusicLibrary().saveDownloadedLyrics(song, found);
      lyricsSaved++;
    }
  }

  void stop() => _stop = true;

  // The notification that keeps Nova running meanwhile (Android); shared with
  // the quality scan, so only one of them runs at a time.
  static const _service = MethodChannel('com.novaplayer/scan');
  DateTime _shown = DateTime(0);

  Future<void> _notify() async {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    final now = DateTime.now();
    if (now.difference(_shown) < const Duration(seconds: 2)) return;
    _shown = now;
    try {
      await _service.invokeMethod<void>('show', {
        'title': 'Downloading covers and lyrics',
        'text': current,
        'done': done,
        'total': total,
      });
    } catch (_) {}
  }

  Future<void> _hide() async {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await _service.invokeMethod<void>('hide');
    } catch (_) {}
  }
}

/// Settings → Download covers and lyrics.
class BulkDownloadPage extends StatelessWidget {
  const BulkDownloadPage({super.key, required this.library});

  final List<Song> library;

  @override
  Widget build(BuildContext context) {
    final bulk = BulkDownload.instance;
    final muted = TextStyle(
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    );
    return Scaffold(
      appBar: AppBar(title: const Text('Download covers and lyrics')),
      body: ListenableBuilder(
        listenable: Listenable.merge([bulk, QualityScan.instance]),
        builder: (context, _) => ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            SwitchListTile(
              title: const Text('Album covers'),
              subtitle: const Text(
                'For albums without one, from the Cover Art Archive, '
                'Deezer or iTunes, only when the album and artist match',
              ),
              value: bulk.covers,
              onChanged: bulk.running ? null : (on) => bulk.choose(covers: on),
            ),
            SwitchListTile(
              title: const Text('Lyrics'),
              subtitle: const Text(
                'For songs without any, from LRCLIB, lyrics-api or lyrics.ovh',
              ),
              value: bulk.lyrics,
              onChanged: bulk.running ? null : (on) => bulk.choose(lyrics: on),
            ),
            const SizedBox(height: 8),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (bulk.running) ...[
                      Text(
                        '${bulk.done} of ${bulk.total} checked',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 8),
                      LinearProgressIndicator(
                        value: bulk.total == 0 ? 0 : bulk.done / bulk.total,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        bulk.current,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ] else
                      Text(
                        'Covers and lyrics you already have are never '
                        'replaced. Downloads are saved next to the songs.',
                        style: muted,
                      ),
                    if (bulk.done > 0) ...[
                      const SizedBox(height: 8),
                      Text(
                        '${bulk.coversSaved} covers and ${bulk.lyricsSaved} '
                        'lyrics saved · ${bulk.notFound} not found',
                      ),
                    ],
                    if (bulk.stoppedBecause case final reason?) ...[
                      const SizedBox(height: 8),
                      Text(reason),
                    ],
                    const SizedBox(height: 12),
                    if (bulk.running)
                      OutlinedButton.icon(
                        onPressed: bulk.stop,
                        icon: const Icon(Icons.stop_rounded),
                        label: const Text('Stop'),
                      )
                    else if (QualityScan.instance.running)
                      Text(
                        'Waiting for the quality scan to finish.',
                        style: muted,
                      )
                    else
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          if (bulk.left > 0)
                            FilledButton.icon(
                              onPressed: bulk.retry,
                              icon: const Icon(Icons.refresh_rounded),
                              label: Text('Retry ${bulk.left} left'),
                            ),
                          (bulk.left == 0
                              ? FilledButton.icon
                              : OutlinedButton.icon)(
                            onPressed: bulk.covers || bulk.lyrics
                                ? () => bulk.start(library)
                                : null,
                            icon: const Icon(Icons.download_rounded),
                            label: Text(bulk.done > 0 ? 'Start over' : 'Start'),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
