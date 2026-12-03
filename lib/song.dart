class Song {
  const Song({
    required this.id,
    required this.title,
    required this.artist,
    required this.album,
    String? albumArtist,
    required this.duration,
    required this.uri,
    required this.fileName,
    required this.mimeType,
    this.genre = 'Unknown genre',
    this.year = 'Unknown year',
    this.track = 0,
    this.dateAdded = 0,
    this.size = 0,
    this.folder = '',
    this.path = '',
    this.start = Duration.zero,
    this.cueTrack = 0,
    this.audiobook = false,
  }) : albumArtist = albumArtist ?? artist;

  factory Song.fromMap(Map<String, dynamic> map) {
    String clean(Object? value, String fallback) {
      final text = value?.toString().trim() ?? '';
      return text.isEmpty || text == '<unknown>' ? fallback : text;
    }

    final artist = clean(map['artist'], 'Unknown artist');
    return Song(
      id: map['id'].toString(),
      title: clean(map['title'], 'Unknown title'),
      artist: artist,
      album: clean(map['album'], 'Unknown album'),
      albumArtist: clean(map['albumArtist'], artist),
      duration: Duration(milliseconds: (map['duration'] as num?)?.toInt() ?? 0),
      uri: Uri.parse(map['uri'].toString()),
      fileName: clean(map['fileName'], ''),
      mimeType: clean(map['mimeType'], ''),
      genre: clean(map['genre'], 'Unknown genre'),
      year: switch ((map['year'] as num?)?.toInt()) {
        final int year when year > 0 => '$year',
        _ => 'Unknown year',
      },
      track: (map['track'] as num?)?.toInt() ?? 0,
      dateAdded: (map['dateAdded'] as num?)?.toInt() ?? 0,
      size: (map['size'] as num?)?.toInt() ?? 0,
      folder: map['folder']?.toString() ?? '',
      path: map['path']?.toString() ?? '',
      start: Duration(milliseconds: (map['startMs'] as num?)?.toInt() ?? 0),
      cueTrack: (map['cueTrack'] as num?)?.toInt() ?? 0,
      audiobook: map['audiobook'] == true,
    );
  }

  final String id;
  final String title;
  final String artist;
  final String album;

  /// The album's artist tag, or [artist] when the file has none. Albums are
  /// told apart by it, so two artists' "Greatest Hits" stay separate.
  final String albumArtist;
  final Duration duration;
  final Uri uri;
  final String fileName;
  final String mimeType;
  final String genre;
  final String year;

  /// Disc * 1000 + track number, as Android stores it (0 if unknown).
  final int track;

  /// When the file was added to the phone, in epoch milliseconds (0 if unknown).
  final int dateAdded;

  /// File size in bytes (0 if unknown).
  final int size;

  /// Folder the file is in, like "Music/Album" ('' if unknown).
  final String folder;

  /// Full file path, like "/storage/3738-3432/Music/song.flac" ('' if
  /// unknown).
  final String path;

  /// Where this song starts in its file; non-zero for a CUE sheet track,
  /// which plays [duration] from there.
  final Duration start;

  /// Track number in the file's CUE sheet, 0 when the file is one song.
  final int cueTrack;

  /// Android's media index marks it as an audiobook (Android 10+).
  final bool audiobook;

  /// Whether [other] is on the same album as this song.
  bool sameAlbum(Song other) =>
      other.album == album && other.albumArtist == albumArtist;

  /// Identifies the song across re-indexing, like [PlayRecord.songKey].
  String get key => cueTrack > 0
      ? '$fileName#$cueTrack'
      : fileName.isNotEmpty
      ? fileName
      : id;

  String get format {
    final dot = fileName.lastIndexOf('.');
    if (dot >= 0 && dot < fileName.length - 1) {
      return fileName.substring(dot + 1).toUpperCase();
    }
    final slash = mimeType.lastIndexOf('/');
    return slash >= 0 ? mimeType.substring(slash + 1).toUpperCase() : 'AUDIO';
  }

  /// Fast-scroll section: first letter of the title, '#' for digits/symbols.
  String get indexLetter => indexLetterOf(title);

  String get durationLabel {
    final minutes = duration.inMinutes;
    final seconds = duration.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }
}

/// Whether [a] and [b] list the same songs, none of whose files changed.
bool sameFiles(List<Song> a, List<Song> b) {
  (String, String, int, int) file(Song song) =>
      (song.id, song.title, song.size, song.dateAdded);
  return a.length == b.length && a.map(file).toSet().containsAll(b.map(file));
}

/// Identifies a file for tag edits: its path, which survives re-indexing
/// and, unlike the file name, is never shared by two songs.
String tagEditKey(Map<String, dynamic> map) {
  final file = '${map['path'] ?? ''}'.isNotEmpty
      ? '${map['path']}'
      : '${map['uri']}';
  final track = (map['cueTrack'] as num?)?.toInt() ?? 0;
  return track > 0 ? '$file#$track' : file;
}

/// First letter of [text] ignoring leading symbols; '#' for digits/symbols.
String indexLetterOf(String text) {
  final match = RegExp(r'[\p{L}\p{N}]', unicode: true).firstMatch(text);
  final char = match?.group(0)?.toUpperCase() ?? '#';
  return RegExp(r'\p{L}', unicode: true).hasMatch(char) ? char : '#';
}

const _accents = {
  'à': 'a',
  'á': 'a',
  'â': 'a',
  'ã': 'a',
  'ä': 'a',
  'å': 'a',
  'æ': 'ae',
  'ç': 'c',
  'è': 'e',
  'é': 'e',
  'ê': 'e',
  'ë': 'e',
  'ì': 'i',
  'í': 'i',
  'î': 'i',
  'ï': 'i',
  'ñ': 'n',
  'ò': 'o',
  'ó': 'o',
  'ô': 'o',
  'õ': 'o',
  'ö': 'o',
  'ø': 'o',
  'œ': 'oe',
  'ù': 'u',
  'ú': 'u',
  'û': 'u',
  'ü': 'u',
  'ý': 'y',
  'ÿ': 'y',
  'ß': 'ss',
  'ё': 'е',
};

/// Lower case without accents, so "Pensées" and "pensees" compare equal.
// shortcut: common Latin accents and ё only; use full Unicode folding if
// other scripts' marks need it.
String foldForSearch(String text) =>
    text.toLowerCase().split('').map((char) => _accents[char] ?? char).join();

/// Whether every word of [query] appears somewhere in [song]'s title, artist
/// or album, in any order, ignoring case and accents.
bool searchMatches(Song song, String query) =>
    textMatches('${song.title} ${song.artist} ${song.album}', query);

/// Whether every word of [query] appears somewhere in [text], like
/// [searchMatches].
bool textMatches(String text, String query) {
  final haystack = foldForSearch(text);
  return foldForSearch(query)
      .split(RegExp(r'\s+'))
      .where((word) => word.isNotEmpty)
      .every(haystack.contains);
}
