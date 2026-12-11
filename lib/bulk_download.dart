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

/// One album's cover and tags, or one song's lyrics.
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

/// The spelling most songs use for each artist, by lower-case name.
Map<String, String> commonSpellings(List<Song> library) {
  final counts = <String, Map<String, int>>{};
  for (final song in library) {
    for (final name in [song.artist, song.albumArtist]) {
      if (name == 'Unknown artist') continue;
      final spellings = counts[name.toLowerCase()] ??= {};
      spellings[name] = (spellings[name] ?? 0) + 1;
    }
  }
  return {
    for (final MapEntry(:key, :value) in counts.entries)
      key: value.entries.reduce((a, b) => b.value > a.value ? b : a).key,
  };
}

/// Tags found for [song]'s album, to fill where its file has none.
Map<String, String> fillFrom(AlbumTags tags, Song song) => {
  'year': ?tags.year,
  'genre': ?tags.genre,
  'albumArtist': ?tags.albumArtist,
  if (tags.tracks[plainTitle(song.title)] case final number?)
    'track': '$number',
};

/// Text tags to write into [song]'s file: its in-app edits when [edited],
/// its artists in their [spellings], and [fill] where the file has none.
/// None for CUE tracks, which share one file.
({Map<String, String> set, Map<String, String> fill}) fileTags(
  Song song, {
  required Map<String, String> spellings,
  required bool edited,
  Map<String, String> fill = const {},
}) {
  if (song.cueTrack > 0) return (set: const {}, fill: const {});
  final set = <String, String>{
    if (edited) ...{
      'title': song.title,
      'artist': song.artist,
      'album': song.album,
      'albumArtist': song.albumArtist,
    },
  };
  for (final (field, name) in [
    ('artist', song.artist),
    ('albumArtist', song.albumArtist),
  ]) {
    if (spellings[name.toLowerCase()] case final common? when common != name) {
      set[field] = common;
    }
  }
  return (set: set, fill: fill);
}

/// Downloads covers for albums that have none and lyrics for songs that have
/// none, for the library or one artist or album. Started by hand from
/// Settings. Never replaces downloads: songs with a cover or lyrics are
/// skipped. With [embed], then writes them and tidier tags into the files.
class BulkDownload extends ChangeNotifier {
  BulkDownload._();

  static final instance = BulkDownload._();

  bool covers = true;
  bool lyrics = true;

  /// Also write covers, lyrics and tags into the files when done.
  bool embed = false;

  bool running = false;
  bool _stop = false;
  int done = 0;
  int total = 0;
  String current = '';
  int coversSaved = 0;
  int lyricsSaved = 0;
  int notFound = 0;
  String? stoppedBecause;

  void choose({bool? covers, bool? lyrics, bool? embed}) {
    this.covers = covers ?? this.covers;
    this.lyrics = lyrics ?? this.lyrics;
    this.embed = embed ?? this.embed;
    notifyListeners();
  }

  /// The whole library, for each artist's common spelling.
  List<Song> _library = const [];

  /// Songs of the last run, and what it found to write into their files.
  List<Song> _runSongs = const [];
  final _fills = <String, Map<String, String>>{};
  final _lyricsSaved = <String>{};

  List<Song> _pendingSongs = const [];
  Map<String, ({Map<String, String> set, Map<String, String> fill})>
  _pendingTags = const {};

  /// Files waiting for [writeFiles].
  int get pendingWrite => _pendingSongs.length;
  bool writing = false;
  String? writeMessage;
  int tagsFound = 0;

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

  /// Runs for [songs], part of the whole [library].
  Future<void> start(List<Song> songs, {required List<Song> library}) {
    _library = library;
    final albums = <String, List<Song>>{};
    if (covers || embed) {
      for (final song in songs) {
        if (song.album == 'Unknown album') continue;
        (albums['${song.album}\u0000${song.albumArtist}'] ??= []).add(song);
      }
    }
    return _run([
      for (final album in albums.values) (songs: album, cover: true),
      if (lyrics)
        for (final song in songs) (songs: [song], cover: false),
    ]);
  }

  Future<void> retry({required List<Song> library}) {
    _library = library;
    return _run(_left);
  }

  Future<void> _run(List<BulkTask> tasks) async {
    if (running || QualityScan.instance.running || tasks.isEmpty) return;
    running = true;
    _stop = false;
    done = coversSaved = lyricsSaved = notFound = tagsFound = 0;
    total = tasks.length;
    stoppedBecause = null;
    writeMessage = null;
    _runSongs = {for (final task in tasks) ...task.songs}.toList();
    _fills.clear();
    _lyricsSaved.clear();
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
            ? 'Album ${first.album}'
            : 'Lyrics of ${first.title}';
        notifyListeners();
        unawaited(_notify());
        try {
          if (task.cover) {
            await _album(task.songs);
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
      if (embed) _preparePending();
      running = false;
      current = '';
      await _hide();
      notifyListeners();
    }
  }

  /// Looks [album] up when it lacks a cover, or (with [embed]) a year,
  /// genre or track numbers; saves the cover and keeps the tags for later.
  Future<void> _album(List<Song> album) async {
    final first = album.first;
    final needCover =
        covers &&
        !MusicLibrary.hasCover(first) &&
        await MusicLibrary().loadThumbnail(first, 64) == null;
    final needTags =
        embed &&
        album.any(
          (song) =>
              song.cueTrack == 0 &&
              (song.year == 'Unknown year' ||
                  song.genre == 'Unknown genre' ||
                  song.track == 0),
        );
    if (!needCover && !needTags) return;
    try {
      final found = await fetchMatchingAlbum(
        first,
        cover: needCover,
        tags: needTags,
      );
      if (found == null) {
        notFound++;
        return;
      }
      if (found.cover case final cover?) {
        for (final track in album) {
          await MusicLibrary().saveCover(track, cover);
        }
        coversSaved++;
      }
      if (found.tags case final tags?) {
        for (final song in album) {
          _fills[song.id] = fillFrom(tags, song);
        }
        tagsFound++;
      }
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
    final found = await fetchLyrics(song, strict: true);
    if (found == null) {
      notFound++;
    } else {
      await MusicLibrary().saveDownloadedLyrics(song, found);
      _lyricsSaved.add(song.id);
      lyricsSaved++;
    }
  }

  void stop() => _stop = true;

  /// Picks the songs of the last run with something to write: a saved
  /// cover, lyrics downloaded now, in-app tag edits, another spelling of
  /// their artist, or tags to fill.
  void _preparePending() {
    final spellings = commonSpellings(_library);
    final songs = <Song>[];
    final tags =
        <String, ({Map<String, String> set, Map<String, String> fill})>{};
    for (final song in _runSongs) {
      final t = fileTags(
        song,
        spellings: spellings,
        edited: MusicLibrary.hasEditedTags(song),
        fill: _fills[song.id] ?? const {},
      );
      final hasTags = t.set.isNotEmpty || t.fill.isNotEmpty;
      if (hasTags ||
          MusicLibrary.hasCover(song) ||
          _lyricsSaved.contains(song.id)) {
        songs.add(song);
        if (hasTags) tags[song.id] = t;
      }
    }
    _pendingSongs = songs;
    _pendingTags = tags;
  }

  /// Writes the last run's covers, lyrics and tags into the files; Android
  /// asks first, once for every 500 files.
  Future<void> writeFiles() => _writing(() async {
    final done = await _writeChunks(_pendingSongs, tags: _pendingTags);
    if (!done.declined) {
      _pendingSongs = const [];
      _pendingTags = const {};
    }
    return done.declined && done.written == 0
        ? 'Nothing written: Android was not allowed to change the files.'
        : _wrote(done);
  });

  /// Deletes the lyrics Nova downloaded for [songs], and takes them out of
  /// the files it wrote them into.
  Future<void> removeLyrics(List<Song> songs) => _writing(() async {
    final found = await MusicLibrary().removeDownloadedLyrics(songs);
    if (found.removed == 0) return 'No downloaded lyrics to remove.';
    final removed =
        'Removed downloaded lyrics from ${found.removed} '
        '${found.removed == 1 ? 'song' : 'songs'}';
    if (found.inFiles.isEmpty) return '$removed.';
    final done = await _writeChunks(found.inFiles, clearLyrics: true);
    return done.declined && done.written == 0
        ? '$removed. The files still have them: Android was not allowed to '
              'change them.'
        : '$removed. ${_wrote(done)}';
  });

  String _wrote(
    ({int written, int unchanged, String? error, bool declined}) done,
  ) =>
      'Wrote into ${done.written} ${done.written == 1 ? 'file' : 'files'}'
      '${done.unchanged > 0 ? ', ${done.unchanged} already up to date' : ''}'
      '${done.error == null ? '' : '. Some could not be written: ${done.error}'}';

  Future<void> _writing(Future<String> Function() work) async {
    if (writing || running) return;
    writing = true;
    writeMessage = null;
    notifyListeners();
    var changed = false;
    try {
      writeMessage = await work();
      changed = true;
    } on PlatformException catch (e) {
      writeMessage = e.message ?? 'Could not write into the files.';
    } finally {
      writing = false;
      // The files' new tags show once the library reads them again.
      if (changed) MusicLibrary.libraryChanged.value++;
      notifyListeners();
    }
  }

  /// [songs] through [MusicLibrary.writeIntoFiles], 500 at a time.
  Future<({int written, int unchanged, String? error, bool declined})>
  _writeChunks(
    List<Song> songs, {
    Map<String, ({Map<String, String> set, Map<String, String> fill})> tags =
        const {},
    bool clearLyrics = false,
  }) async {
    var written = 0;
    var unchanged = 0;
    String? error;
    for (var i = 0; i < songs.length; i += 500) {
      final answer = await MusicLibrary().writeIntoFiles(
        songs.sublist(i, i + 500 > songs.length ? songs.length : i + 500),
        tags: tags,
        clearLyrics: clearLyrics,
      );
      if (answer == null) {
        return (
          written: written,
          unchanged: unchanged,
          error: error,
          declined: true,
        );
      }
      written += answer.written;
      unchanged += answer.unchanged;
      error ??= answer.error;
    }
    return (
      written: written,
      unchanged: unchanged,
      error: error,
      declined: false,
    );
  }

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

/// An artist or album to download for, instead of the whole library.
typedef BulkScope = ({
  String label,
  String detail,
  bool album,
  bool Function(Song) has,
});

/// Artists and albums in [library] whose name contains [query], ignoring
/// case; names that start with it first, at most [limit].
List<BulkScope> findScopes(List<Song> library, String query, {int limit = 10}) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return const [];
  // Keyed lower-case: tags often spell one artist two ways.
  final artists = <String, Map<String, int>>{};
  final albums = <(String, String), Map<String, int>>{};
  void count(Map<String, int> spellings, String name) =>
      spellings[name] = (spellings[name] ?? 0) + 1;
  for (final song in library) {
    for (final artist in {song.artist, song.albumArtist}) {
      if (artist != 'Unknown artist' && artist.toLowerCase().contains(q)) {
        count(artists[artist.toLowerCase()] ??= {}, artist);
      }
    }
    if (song.album != 'Unknown album' && song.album.toLowerCase().contains(q)) {
      final key = (song.album.toLowerCase(), song.albumArtist.toLowerCase());
      count(albums[key] ??= {}, '${song.album}\u0000${song.albumArtist}');
    }
  }
  String songs(int n) => n == 1 ? '1 song' : '$n songs';
  // The spelling most songs use, and how many songs in all.
  (String, int) best(Map<String, int> spellings) => (
    spellings.entries.reduce((a, b) => b.value > a.value ? b : a).key,
    spellings.values.fold(0, (a, b) => a + b),
  );
  final found = <(String, BulkScope)>[
    for (final MapEntry(key: lower, value: spellings) in artists.entries)
      if (best(spellings) case (final name, final n))
        (
          name,
          (
            label: name,
            detail: 'Artist · ${songs(n)}',
            album: false,
            has: (s) =>
                s.artist.toLowerCase() == lower ||
                s.albumArtist.toLowerCase() == lower,
          ),
        ),
    for (final MapEntry(key: (album, by), value: spellings) in albums.entries)
      if (best(spellings) case (final name, final n))
        if (name.split('\u0000') case [final title, final artist])
          (
            title,
            (
              label: title,
              detail: 'Album by $artist · ${songs(n)}',
              album: true,
              has: (s) =>
                  s.album.toLowerCase() == album &&
                  s.albumArtist.toLowerCase() == by,
            ),
          ),
  ];
  int rank((String, BulkScope) e) => e.$1.toLowerCase().startsWith(q) ? 0 : 1;
  found.sort((a, b) {
    final r = rank(a).compareTo(rank(b));
    return r != 0 ? r : a.$1.toLowerCase().compareTo(b.$1.toLowerCase());
  });
  return [for (final (_, scope) in found.take(limit)) scope];
}

/// Settings → Download covers and lyrics.
class BulkDownloadPage extends StatefulWidget {
  const BulkDownloadPage({super.key, required this.library});

  final List<Song> library;

  @override
  State<BulkDownloadPage> createState() => _BulkDownloadPageState();
}

class _BulkDownloadPageState extends State<BulkDownloadPage>
    with WidgetsBindingObserver {
  /// Null until known, and on platforms without the setting.
  bool? _allFiles;

  Future<void> _checkAllFiles() async {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    final granted = await MusicLibrary().hasAllFilesAccess();
    if (mounted) setState(() => _allFiles = granted);
  }

  // Back from Android's settings: the switch there may have changed.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _checkAllFiles();
  }

  final _search = TextEditingController();

  /// Null: the whole library.
  BulkScope? _scope;

  var _wasRunning = false;

  @override
  void initState() {
    super.initState();
    BulkDownload.instance.addListener(_runChanged);
    WidgetsBinding.instance.addObserver(this);
    _checkAllFiles();
  }

  /// A run that ends with this page open asks to write right away; Android
  /// can only ask while Nova is on screen, else the button waits.
  void _runChanged() {
    final bulk = BulkDownload.instance;
    if (_wasRunning &&
        !bulk.running &&
        bulk.pendingWrite > 0 &&
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
      bulk.writeFiles();
    }
    _wasRunning = bulk.running;
  }

  @override
  void dispose() {
    BulkDownload.instance.removeListener(_runChanged);
    WidgetsBinding.instance.removeObserver(this);
    _search.dispose();
    super.dispose();
  }

  Future<void> _removeLyrics(BulkScope scope) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Remove downloaded lyrics of ${scope.label}?'),
        content: const Text(
          'Lyrics that came with the files or from your lyrics folder stay. '
          'You can download them again afterwards.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (sure == true) await BulkDownload.instance.removeLyrics(_songs);
  }

  var _settingCover = false;

  /// Saves a picked image as [scope]'s cover, and with "Write into the
  /// files" on, puts it inside the songs too.
  Future<void> _coverFromPhone(BulkScope scope) async {
    final messenger = ScaffoldMessenger.of(context);
    void say(String text) =>
        messenger.showSnackBar(SnackBar(content: Text(text)));
    setState(() => _settingCover = true);
    try {
      final image = await MusicLibrary().pickImage();
      if (image == null) return;
      final songs = _songs;
      for (final song in songs) {
        await MusicLibrary().saveCover(song, image);
      }
      if (!BulkDownload.instance.embed) {
        return say('Cover set for ${scope.label}');
      }
      final done = await MusicLibrary().writeIntoFiles(songs);
      say(switch (done) {
        null => 'Cover set for ${scope.label}; the files were not changed',
        (written: 0, unchanged: _, error: final String error) =>
          'Cover set, but not written into the files: $error',
        (written: final n, unchanged: final same, error: _) =>
          'Cover set for ${scope.label}; written into '
              '$n ${n == 1 ? 'file' : 'files'}'
              '${same > 0 ? ', $same already had it' : ''}',
      });
    } on PlatformException catch (e) {
      say(e.message ?? 'Could not use that image.');
    } finally {
      if (mounted) setState(() => _settingCover = false);
    }
  }

  List<Song> get _songs => switch (_scope) {
    final scope? => widget.library.where(scope.has).toList(),
    null => widget.library,
  };

  Widget _scopePicker(BulkDownload bulk) {
    if (_scope case final scope?) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ListTile(
            leading: const Icon(Icons.filter_alt_outlined),
            title: Text('Only ${scope.label}'),
            subtitle: Text(scope.detail),
            trailing: IconButton(
              tooltip: 'Whole library',
              onPressed: bulk.running
                  ? null
                  : () => setState(() => _scope = null),
              icon: const Icon(Icons.close_rounded),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.speaker_notes_off_outlined),
            title: const Text('Remove downloaded lyrics'),
            subtitle: const Text(
              'Deletes the lyrics Nova downloaded for these songs, and takes '
              'them out of the files it wrote them into',
            ),
            enabled: !bulk.running && !bulk.writing,
            onTap: () => _removeLyrics(scope),
          ),
          if (scope.album)
            ListTile(
              leading: const Icon(Icons.add_photo_alternate_outlined),
              title: const Text('Use an image from your phone'),
              subtitle: const Text(
                'As this album\'s cover, in place of any downloaded one',
              ),
              enabled: !bulk.running && !bulk.writing && !_settingCover,
              onTap: () => _coverFromPhone(scope),
            ),
        ],
      );
    }
    final matches = findScopes(widget.library, _search.text);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: TextField(
            controller: _search,
            enabled: !bulk.running,
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search_rounded),
              hintText: 'Search an artist or album',
              helperText: 'Leave empty to do the whole library',
            ),
            onChanged: (_) => setState(() {}),
          ),
        ),
        for (final match in matches)
          ListTile(
            leading: Icon(
              match.album ? Icons.album_outlined : Icons.person_outline_rounded,
            ),
            title: Text(
              match.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              match.detail,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            onTap: () => setState(() {
              _scope = match;
              _search.clear();
              FocusManager.instance.primaryFocus?.unfocus();
            }),
          ),
        if (_search.text.trim().isNotEmpty && matches.isEmpty)
          const ListTile(title: Text('No artist or album matches')),
      ],
    );
  }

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
            _scopePicker(bulk),
            const SizedBox(height: 8),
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
                'For songs without any, from LRCLIB, only when the song '
                'length matches; instrumentals are skipped',
              ),
              value: bulk.lyrics,
              onChanged: bulk.running ? null : (on) => bulk.choose(lyrics: on),
            ),
            SwitchListTile(
              title: const Text('Write into the files'),
              subtitle: const Text(
                'When done, put covers and lyrics inside the songs, fill in '
                'missing year, genre, album artist and track number, write '
                'your tag edits, and use one spelling per artist. Android '
                'asks first; each file is changed on a copy',
              ),
              value: bulk.embed,
              onChanged: bulk.running || bulk.writing
                  ? null
                  : (on) => bulk.choose(embed: on),
            ),
            if (bulk.embed && _allFiles == false)
              ListTile(
                leading: const Icon(Icons.admin_panel_settings_outlined),
                title: const Text('Stop Android asking every time'),
                subtitle: const Text(
                  'Turn on "All files access" for Nova; it can then change '
                  'songs without asking. It can also read and change your '
                  'other files, so only allow it if you are happy with that.',
                ),
                trailing: const Icon(Icons.open_in_new_rounded),
                onTap: MusicLibrary().openAllFilesAccess,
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
                    if (bulk.tagsFound > 0) ...[
                      const SizedBox(height: 4),
                      Text('Missing tags found for ${bulk.tagsFound} albums'),
                    ],
                    if (bulk.writing) ...[
                      const SizedBox(height: 12),
                      ValueListenableBuilder(
                        valueListenable: MusicLibrary.writeProgress,
                        builder: (context, progress, _) => Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            LinearProgressIndicator(
                              value: progress == null || progress.$2 == 0
                                  ? null
                                  : progress.$1 / progress.$2,
                              borderRadius: BorderRadius.circular(4),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              progress == null
                                  ? 'Waiting for Android to allow it...'
                                  : 'Writing into the files: '
                                        '${progress.$1} of ${progress.$2}',
                            ),
                          ],
                        ),
                      ),
                    ] else if (bulk.pendingWrite > 0 && !bulk.running) ...[
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        onPressed: bulk.writeFiles,
                        icon: const Icon(Icons.save_as_outlined),
                        label: Text(
                          'Write into ${bulk.pendingWrite} '
                          '${bulk.pendingWrite == 1 ? 'file' : 'files'}',
                        ),
                      ),
                    ],
                    if (bulk.writeMessage case final message?) ...[
                      const SizedBox(height: 8),
                      Text(message),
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
                    else if (bulk.writing)
                      const SizedBox.shrink()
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
                              onPressed: () =>
                                  bulk.retry(library: widget.library),
                              icon: const Icon(Icons.refresh_rounded),
                              label: Text('Retry ${bulk.left} left'),
                            ),
                          (bulk.left == 0
                              ? FilledButton.icon
                              : OutlinedButton.icon)(
                            onPressed: bulk.covers || bulk.lyrics || bulk.embed
                                ? () => bulk.start(
                                    _songs,
                                    library: widget.library,
                                  )
                                : null,
                            icon: const Icon(Icons.download_rounded),
                            label: Text(
                              _scope != null
                                  ? 'Start for ${_scope!.label}'
                                  : bulk.done > 0
                                  ? 'Start over'
                                  : 'Start',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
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
