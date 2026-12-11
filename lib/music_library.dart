import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'cue.dart';
import 'lyrics.dart';
import 'replay_gain.dart';
import 'settings_store.dart';
import 'song.dart';
import 'spectrum.dart';

class MusicLibrary {
  static const _channel = MethodChannel('com.novaplayer/music_library');
  // shortcut: FIFO cap of small thumbnails, switch to an LRU if eviction churn shows.
  static const _thumbnailCacheLimit = 400;
  static final _thumbnails = <String, Future<Uint8List?>>{};

  /// Asks for the permission the visualizer needs; true once granted.
  static Future<bool> requestAudioCapture() async =>
      await _channel.invokeMethod<bool>('requestAudioCapture') ?? false;

  /// The player output's loudness in bands, low to high, each 0 to 1.
  static Stream<List<double>> visualizer(int audioSession) =>
      const EventChannel('com.novaplayer/visualizer')
          .receiveBroadcastStream(audioSession)
          .map((levels) => (levels as List<Object?>).cast<double>());

  /// The phone's media volume, 0 to 1.
  /// The phone's Material You colors as ARGB ints, or null before Android 12.
  static Future<Map<String, int>?> wallpaperColors() async {
    try {
      return (await _channel.invokeMethod<Map<dynamic, dynamic>>(
        'getWallpaperColors',
      ))?.cast<String, int>();
    } on MissingPluginException {
      return null; // iPhone
    }
  }

  static Future<double> mediaVolume() async =>
      await _channel.invokeMethod<double>('getMediaVolume') ?? 1;

  static Future<void> setMediaVolume(double volume) =>
      _channel.invokeMethod<void>('setMediaVolume', {'volume': volume});

  static final _waveforms = <String, Future<List<double>?>>{};

  /// [song]'s real loudness bars, decoded once and cached on the device;
  /// null when the file can't be decoded.
  // shortcut: none for CUE tracks, whose file holds the whole album; decode
  // just the track's part if their real bars are wanted.
  static Future<List<double>?> waveform(Song song, int bins) =>
      _waveforms.putIfAbsent(
        '${song.id}-$bins',
        () => song.cueTrack > 0
            ? Future.value()
            : _channel
                  .invokeListMethod<double>('getWaveform', {
                    'uri': song.uri.toString(),
                    // Size in the key, so a replaced file is decoded again.
                    'key': '${song.id}-${song.size}',
                    'bins': bins,
                  })
                  .catchError((Object _) => null),
      );

  static final _spectra = <String, Future<Spectrum?>>{};

  /// [song]'s spectrogram, decoded on the phone and cached there; null when
  /// the file can't be decoded or on other platforms.
  ///
  /// [remember] false skips the in-memory copy, for the library scan; the
  /// phone still caches it, so opening the song later is instant.
  static Future<Spectrum?> spectrum(
    Song song, {
    int columns = 400,
    bool remember = true,
  }) {
    if (!remember) return _loadSpectrum(song, columns);
    final key = '${song.id}-$columns';
    // Each is 100-200 KB; the phone keeps them all on disk anyway.
    if (!_spectra.containsKey(key) && _spectra.length >= 8) {
      _spectra.remove(_spectra.keys.first);
    }
    return _spectra.putIfAbsent(key, () => _loadSpectrum(song, columns));
  }

  static Future<Spectrum?> _loadSpectrum(Song song, int columns) => _channel
      .invokeMapMethod<String, Object?>('getSpectrum', {
        'uri': song.uri.toString(),
        // Size in the key, so a replaced file is analysed again.
        'key': '${song.id}-${song.size}',
        'columns': columns,
      })
      .then(
        (map) => map == null
            ? null
            : Spectrum(
                sampleRate: map['sampleRate']! as int,
                columns: map['columns']! as int,
                rows: map['rows']! as int,
                data: map['data']! as Uint8List,
              ),
      )
      .catchError((Object _) => null);

  /// A quick spectrum from three slices of [song], for the library scan;
  /// null when the file can't be decoded.
  static Future<Spectrum?> quickSpectrum(Song song) => _channel
      .invokeMapMethod<String, Object?>('getQuickSpectrum', {
        'uri': song.uri.toString(),
      })
      .then(
        (map) => map == null
            ? null
            : Spectrum(
                sampleRate: map['sampleRate']! as int,
                columns: map['columns']! as int,
                rows: map['rows']! as int,
                data: map['data']! as Uint8List,
              ),
      );

  /// Bumped when a cover is saved or removed, so artwork on screen reloads.
  static final artworkChanged = ValueNotifier(0);

  /// Saved covers by lower-case song name, as content:// or file:// URIs.
  static var _covers = const <String, String>{};

  /// [song]'s saved cover, for the notification; null when it has none.
  static Uri? coverUri(Song song) {
    final uri = _covers[_base(song).toLowerCase()];
    return uri == null ? null : Uri.parse(uri);
  }

  static bool hasCover(Song song) => coverUri(song) != null;

  Future<void> _loadCovers() async {
    final found = await _channel
        .invokeMapMethod<String, String>('getCovers')
        .catchError((Object _) => null);
    _covers = found ?? const {};
  }

  /// Bumped when tags are edited or files trashed, so the library reloads.
  static final libraryChanged = ValueNotifier(0);

  /// Title, artist and album fixed in the app, applied over the files' tags.
  static var _tagEdits = <String, Map<String, String>>{};

  static String _tagKeyOf(Song song) => tagEditKey({
    'path': song.path,
    'uri': song.uri,
    'cueTrack': song.cueTrack,
  });

  static bool hasEditedTags(Song song) =>
      _tagEdits.containsKey(_tagKeyOf(song));

  /// Saves [changes] (by [Song.fromMap] key, like 'album') over each of
  /// [songs]' earlier edits; null goes back to the files' own tags.
  Future<void> editTags(List<Song> songs, Map<String, String>? changes) async {
    for (final song in songs) {
      final key = _tagKeyOf(song);
      changes == null
          ? _tagEdits.remove(key)
          : _tagEdits[key] = {...?_tagEdits[key], ...changes};
    }
    await SettingsStore().saveTagEdits(_tagEdits);
    libraryChanged.value++;
  }

  /// [quick] takes the extra folders' songs from their last scan, which is
  /// much faster but misses files changed since.
  Future<List<Song>> loadSongs({bool quick = false}) async {
    await _loadCovers();
    _tagEdits = await SettingsStore().loadTagEdits();
    final result =
        await _channel.invokeMethod<List<dynamic>>('getSongs', {
          'quick': quick,
        }) ??
        [];
    final sheets = await _channel
        .invokeListMethod<String>('getCueSheets')
        .catchError((Object _) => null);
    final maps = splitByCue(
      [for (final item in result) Map<String, dynamic>.from(item as Map)],
      [for (final text in sheets ?? const <String>[]) ?parseCue(text)],
    ).map((map) => {...map, ...?_tagEdits[tagEditKey(map)]}).toList();
    final songs = borrowArtistGenres(maps).map(Song.fromMap).toList();
    // Edited titles and CUE tracks are not where the phone's order put them.
    return inTitleOrder(songs);
  }

  /// Extra folders scanned directly, as (uri, readable name).
  Future<List<({String uri, String name})>> musicFolders() async {
    final result =
        await _channel.invokeMethod<List<dynamic>>('getMusicFolders') ?? [];
    return [
      for (final item in result.cast<Map<dynamic, dynamic>>())
        (uri: item['uri'] as String, name: item['name'] as String),
    ];
  }

  /// Opens the system folder picker; true when a folder was added.
  Future<bool> addMusicFolder() async =>
      await _channel.invokeMethod<bool>('addMusicFolder') ?? false;

  Future<void> removeMusicFolder(String uri) =>
      _channel.invokeMethod<void>('removeMusicFolder', {'uri': uri});

  /// Has Android re-index all storage; call [loadSongs] afterwards.
  Future<void> rescanStorage() => _channel.invokeMethod<void>('rescanStorage');

  /// Moves the files of [songs] to the phone's trash after it asks the
  /// user, or with [restore] brings them back; false when they say no.
  /// Android deletes trashed files for good after 30 days.
  Future<bool> trashSongs(List<Song> songs, {bool restore = false}) async {
    final done =
        await _channel.invokeMethod<bool>('trashSongs', {
          // CUE tracks share a file.
          'uris': {for (final song in songs) song.uri.toString()}.toList(),
          'trash': !restore,
        }) ??
        false;
    if (done) libraryChanged.value++;
    return done;
  }

  /// Files done and in all, while [writeIntoFiles] runs; null otherwise.
  static final writeProgress = ValueNotifier<(int, int)?>(null);

  /// Writes each song's lyrics and downloaded cover into its file's tags,
  /// after the user allows it. Null when they decline. [tags] by song id:
  /// text tags to always [set], and to [fill] only where the file has none
  /// (keys: title, artist, album, albumArtist, year, genre, track).
  /// [clearLyrics] takes the lyrics out of the files instead. Files that
  /// already hold all of it are left alone and counted as [unchanged].
  Future<({int written, int unchanged, String? error})?> writeIntoFiles(
    List<Song> songs, {
    Map<String, ({Map<String, String> set, Map<String, String> fill})> tags =
        const {},
    bool clearLyrics = false,
  }) async {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'writeProgress') {
        final args = call.arguments as Map;
        writeProgress.value = (args['done'] as int, args['total'] as int);
      }
    });
    try {
      return await _writeIntoFiles(songs, tags, clearLyrics);
    } finally {
      writeProgress.value = null;
    }
  }

  Future<({int written, int unchanged, String? error})?> _writeIntoFiles(
    List<Song> songs,
    Map<String, ({Map<String, String> set, Map<String, String> fill})> tags,
    bool clearLyrics,
  ) async {
    final answer = await _channel.invokeMapMethod<String, Object?>(
      'writeIntoFiles',
      {
        'songs': [
          for (final song in songs)
            {
              'uri': song.uri.toString(),
              'fileName': song.fileName,
              'path': song.path,
              // One CUE track's lyrics do not belong to the whole file.
              'lyrics': song.cueTrack > 0 || clearLyrics
                  ? null
                  : await loadLyrics(song, remember: false),
              if (clearLyrics) 'clearLyrics': true,
              if (tags[song.id] case final t?) ...{
                'set': t.set,
                'fill': t.fill,
              },
            },
        ],
      },
    );
    if (answer == null) return null;
    return (
      written: answer['written'] as int,
      unchanged: answer['unchanged'] as int? ?? 0,
      error: answer['error'] as String?,
    );
  }

  /// Deletes the lyrics Nova downloaded for [songs] into its own storage,
  /// and returns how many, with the songs whose files hold those same lyrics, which Nova
  /// wrote there, for [writeIntoFiles] with clearLyrics. Lyrics the files
  /// or a lyrics folder had of their own are kept.
  Future<({int removed, List<Song> inFiles})> removeDownloadedLyrics(
    List<Song> songs,
  ) async {
    final inFiles = <Song>[];
    var removed = 0;
    for (final song in songs) {
      if (song.cueTrack > 0) continue;
      final file = await _appLyrics('${_lyricsBase(song)}.lrc');
      if (!await file.exists()) continue;
      final saved = (await file.readAsString()).trim();
      final found = await _channel
          .invokeMethod<String>('getLyrics', {
            'uri': song.uri.toString(),
            'fileName': _lyricsFileName(song),
          })
          .catchError((Object _) => null);
      if (found != null && found.trim() == saved) inFiles.add(song);
      await file.delete();
      removed++;
      _lyrics.remove(song.id);
    }
    return (removed: removed, inFiles: inFiles);
  }

  /// Whether Nova has "All files access", so writing into files needs no
  /// question from Android each time (Android 11 and newer).
  Future<bool> hasAllFilesAccess() async =>
      await _channel
          .invokeMethod<bool>('hasAllFilesAccess')
          .catchError((Object _) => false) ??
      false;

  /// Opens Android's "All files access" setting for Nova.
  Future<void> openAllFilesAccess() =>
      _channel.invokeMethod<void>('openAllFilesAccess');

  /// The launcher icon in use, one of appIcons' names.
  Future<String> getAppIcon() async =>
      await _channel
          .invokeMethod<String>('getAppIcon')
          .catchError((Object _) => 'Default') ??
      'Default';

  /// Switches the launcher icon; the launcher may take a moment to update.
  Future<void> setAppIcon(String name) =>
      _channel.invokeMethod<void>('setAppIcon', {'name': name});

  /// Lets the user pick an image, as a JPEG at most 1200 pixels across;
  /// null when cancelled.
  Future<Uint8List?> pickImage() =>
      _channel.invokeMethod<Uint8List>('pickImage');

  /// Lets the user pick where to save [text]; false when cancelled.
  Future<bool> saveTextFile(String name, String mimeType, String text) async =>
      await _channel.invokeMethod<String>('saveTextFile', {
        'name': name,
        'mimeType': mimeType,
        'text': text,
      }) !=
      null;

  /// Lets the user pick a file and returns its text; null when cancelled.
  Future<String?> openTextFile() =>
      _channel.invokeMethod<String>('openTextFile');

  /// Closes and reopens the app, so restored settings load from scratch.
  Future<void> restartApp() => _channel.invokeMethod<void>('restartApp');

  static final _lyrics = <String, Future<String?>>{};

  /// Lyrics text (often LRC): embedded in the file, else a matching .lrc in
  /// the lyrics folder, else downloaded ones. Cached per song for this session.
  static final _replayGainTags = <String, Future<Map<String, String>>>{};
  static final _audioInfo = <String, Future<Map<String, Object?>>>{};

  /// [song]'s ReplayGain tags; empty when it has none or on other platforms.
  Future<Map<String, String>> loadReplayGainTags(Song song) =>
      _replayGainTags[song.id] ??= _channel
          .invokeMapMethod<String, String>('getTags', {
            'uri': song.uri.toString(),
            'keys': replayGainKeys,
          })
          .catchError((Object _) => null)
          .then((tags) => tags ?? const {});

  /// [song]'s sample rate, bit depth and bitrate, those the phone can tell.
  Future<Map<String, Object?>> loadAudioInfo(Song song) =>
      _audioInfo[song.id] ??= _channel
          .invokeMapMethod<String, Object?>('getAudioInfo', {
            'uri': song.uri.toString(),
          })
          .catchError((Object _) => null)
          .then((info) => info ?? const {});

  static Future<bool> bitPerfectSupported() async =>
      defaultTargetPlatform == TargetPlatform.android &&
      (await _channel.invokeMethod<bool>('bitPerfectSupported') ?? false);

  /// Asks for bit-perfect USB output at this format, or turns it off;
  /// returns what Android set up (active, device, sampleRate, encoding, reason).
  static Future<Map<String, Object?>> setBitPerfect({
    required bool enabled,
    int sampleRate = 0,
    int bits = 0,
  }) async =>
      await _channel.invokeMapMethod<String, Object?>('setBitPerfect', {
        'enabled': enabled,
        'sampleRate': sampleRate,
        'bits': bits,
      }) ??
      const {};

  /// The folder automatic backups go to, or null when they are off.
  Future<String?> backupFolder() =>
      _channel.invokeMethod<String>('getBackupFolder');

  /// Asks for a folder for automatic backups; returns the one now set.
  Future<String?> pickBackupFolder() =>
      _channel.invokeMethod<String>('pickBackupFolder');

  Future<void> clearBackupFolder() =>
      _channel.invokeMethod<void>('clearBackupFolder');

  /// Saves [text] as [name] in the backup folder, keeping the newest [keep]
  /// automatic backups; false when that fails.
  Future<bool> writeAutoBackup(String name, String text, int keep) async =>
      await _channel.invokeMethod<bool>('writeAutoBackup', {
        'name': name,
        'text': text,
        'keep': keep,
      }) ??
      false;

  /// [lines] in Latin letters; null when the phone cannot (before Android 10).
  Future<List<String>?> romanize(List<String> lines) =>
      _channel.invokeListMethod<String>('romanize', {'lines': lines});

  /// Opens the share sheet for a PNG image.
  Future<void> shareImage(Uint8List bytes) =>
      _channel.invokeMethod<void>('shareImage', {'bytes': bytes});

  /// [remember] false skips the in-memory copy, for library-wide passes
  /// that would otherwise keep every song's lyrics until Nova restarts.
  Future<String?> loadLyrics(Song song, {bool remember = true}) => remember
      ? _lyrics[song.id] ??= _readLyrics(song)
      : _lyrics[song.id] ?? _readLyrics(song);

  Future<String?> _readLyrics(Song song) => _channel
      .invokeMethod<String>('getLyrics', {
        'uri': song.uri.toString(),
        'fileName': _lyricsFileName(song),
      })
      .catchError((Object _) => null)
      .then((found) async {
        final saved = await _readAppLyrics('${_lyricsBase(song)}.lrc');
        // Lyrics saved in the app win, unless only the others are synced.
        return saved == null ||
                found != null && isSyncedLyrics(found) && !isSyncedLyrics(saved)
            ? found
            : saved;
      });

  /// Saves downloaded lyrics as "Song.lrc" for "Song.flac"; see [_store].
  Future<void> saveDownloadedLyrics(Song song, String lyrics) async {
    await _store(song, '${_lyricsBase(song)}.lrc', lyrics);
    // Only refreshes a held copy; the rest are read from disk when needed.
    if (_lyrics.containsKey(song.id)) _lyrics[song.id] = Future.value(lyrics);
  }

  /// A saved English translation ("Song.en.lrc"), or null.
  Future<String?> loadStoredTranslation(Song song) async =>
      await _channel
          .invokeMethod<String>('getStoredTranslation', {
            'fileName': _lyricsFileName(song),
          })
          .catchError((Object _) => null) ??
      await _readAppLyrics('${_lyricsBase(song)}.en.lrc');

  Future<void> saveTranslation(Song song, String lrc) =>
      _store(song, '${_lyricsBase(song)}.en.lrc', lrc);

  /// Into the lyrics folder, next to the song when it is inside it, so the
  /// lyrics stay with the music; else in the app's storage.
  Future<void> _store(Song song, String name, String text) async {
    final saved = await _channel
        .invokeMethod<bool>('saveLyrics', {
          'path': song.path,
          'name': name,
          'text': text,
        })
        .catchError((Object _) => false);
    if (saved ?? false) return;
    final file = await _appLyrics(name);
    await file.parent.create(recursive: true);
    await file.writeAsString(text);
  }

  Future<String?> _readAppLyrics(String name) async {
    final file = await _appLyrics(name);
    return await file.exists() ? file.readAsString() : null;
  }

  Future<File> _appLyrics(String name) async {
    final files = await _channel.invokeMethod<String>('getFilesDir');
    return File('$files/lyrics/$name');
  }

  // shortcut: keyed by file name like the lyrics folder, so two different
  // songs with the same file name share lyrics; key by song id if that bites.
  static String _base(Song song) {
    final name = song.fileName.contains('.')
        ? song.fileName.substring(0, song.fileName.lastIndexOf('.'))
        : song.fileName;
    return name.replaceAll('/', '_');
  }

  /// [_base], with the track number for CUE tracks, which share a file.
  static String _lyricsBase(Song song) => song.cueTrack > 0
      ? '${_base(song)} - ${'${song.cueTrack}'.padLeft(2, '0')}'
      : _base(song);

  /// The file name whose matching .lrc is [song]'s.
  static String _lyricsFileName(Song song) =>
      song.cueTrack > 0 ? '${_lyricsBase(song)}.cue' : song.fileName;

  /// Name of the picked .lrc folder, or null when none is set.
  Future<String?> lyricsFolder() => _channel
      .invokeMethod<String>('getLyricsFolder')
      .catchError((Object _) => null);

  /// Opens the system folder picker; returns the folder now in use.
  Future<String?> pickLyricsFolder() async {
    final folder = await _channel.invokeMethod<String>('pickLyricsFolder');
    _lyrics.clear(); // songs without lyrics may have some now
    return folder;
  }

  Future<void> clearLyricsFolder() async {
    await _channel.invokeMethod<void>('clearLyricsFolder');
    _lyrics.clear();
  }

  /// Saves a downloaded cover as "Song.jpg" for "Song.flac", next to the song
  /// like lyrics (see [_store]); it then shows instead of the embedded one.
  Future<void> saveCover(Song song, Uint8List bytes) async {
    final name = '${_base(song)}.jpg';
    final saved = await _channel
        .invokeMethod<bool>('saveCover', {
          'path': song.path,
          'name': name,
          'bytes': bytes,
        })
        .catchError((Object _) => false);
    if (!(saved ?? false)) {
      final files = await _channel.invokeMethod<String>('getFilesDir');
      final file = File('$files/covers/$name');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes);
    }
    await _coverChanged(song);
  }

  /// Deletes [song]'s saved cover, so the art inside the file shows again.
  Future<void> removeCover(Song song) async {
    final name = '${_base(song)}.jpg';
    await _channel
        .invokeMethod<bool>('deleteCover', {'name': name})
        .catchError((Object _) => false);
    final file = File(
      '${await _channel.invokeMethod<String>('getFilesDir')}/covers/$name',
    );
    if (await file.exists()) await file.delete();
    await _coverChanged(song);
  }

  Future<void> _coverChanged(Song song) async {
    await _loadCovers();
    _thumbnails.removeWhere((key, _) => key.startsWith('${song.uri}@'));
    artworkChanged.value++;
  }

  /// Downscaled artwork of at least [size] pixels, cached across rebuilds:
  /// a saved cover, else the one in the file.
  Future<Uint8List?> loadThumbnail(Song song, int size) {
    final key = '${song.uri}@$size';
    final cached = _thumbnails[key];
    if (cached != null) return cached;
    if (_thumbnails.length >= _thumbnailCacheLimit) {
      _thumbnails.remove(_thumbnails.keys.first);
    }
    return _thumbnails[key] = _channel
        .invokeMethod<Uint8List>('getArtwork', {
          'uri': song.uri.toString(),
          'fileName': song.fileName,
          'size': size,
        })
        .catchError((Object _) => null);
  }
}

/// [songs] by title, ignoring case; ties keep their order.
List<Song> inTitleOrder(List<Song> songs) {
  final keyed =
      [
        for (final (i, song) in songs.indexed)
          (song.title.toLowerCase(), i, song),
      ]..sort((a, b) {
        final title = a.$1.compareTo(b.$1);
        return title != 0 ? title : a.$2 - b.$2;
      });
  return [for (final (_, _, song) in keyed) song];
}

/// Songs without a genre tag take the most common genre among their artist's
/// other songs, so fewer land in "Unknown genre". The files are not changed.
List<Map<String, dynamic>> borrowArtistGenres(List<Map<String, dynamic>> maps) {
  String? genreOf(Map<String, dynamic> map) => switch (map['genre']
      ?.toString()
      .trim()) {
    final String genre when genre.isNotEmpty && genre != '<unknown>' => genre,
    _ => null,
  };
  final counts = <Object?, Map<String, int>>{};
  for (final map in maps) {
    if (genreOf(map) case final genre?) {
      final artist = counts.putIfAbsent(map['artist'], () => {});
      artist[genre] = (artist[genre] ?? 0) + 1;
    }
  }
  return [
    for (final map in maps)
      if (genreOf(map) == null && counts[map['artist']] != null)
        {
          ...map,
          'genre': counts[map['artist']]!.entries
              .reduce((a, b) => b.value > a.value ? b : a)
              .key,
        }
      else
        map,
  ];
}
