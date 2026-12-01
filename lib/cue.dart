/// One track of a CUE sheet.
typedef CueTrack = ({int number, String title, String? performer, int startMs});

/// A CUE sheet: the audio file it splits and its tracks, in order.
typedef CueSheet = ({
  String file,
  String? album,
  String? performer,
  List<CueTrack> tracks,
});

/// Parses a CUE sheet; null when it names no file or has no timed tracks.
// shortcut: one FILE per sheet (the usual whole-album rip); multi-file
// sheets keep only the first file's tracks.
CueSheet? parseCue(String text) {
  String? file, album, performer;
  final tracks = <CueTrack>[];
  int? number;
  String? title, trackPerformer;
  String unquote(String value) {
    final v = value.trim();
    return v.length >= 2 && v.startsWith('"') && v.endsWith('"')
        ? v.substring(1, v.length - 1)
        : v;
  }

  for (final raw in text.split(RegExp(r'\r?\n'))) {
    final line = raw.trim();
    final space = line.indexOf(' ');
    if (space < 0) continue;
    final command = line.substring(0, space).toUpperCase();
    final rest = line.substring(space + 1);
    switch (command) {
      case 'FILE':
        if (file != null) return _sheet(file, album, performer, tracks);
        // FILE "name.flac" WAVE: the name is quoted, the type follows.
        final quoted = RegExp(r'^"(.*)"').firstMatch(rest);
        file = quoted?.group(1) ?? rest.split(' ').first;
      case 'TRACK':
        number = int.tryParse(rest.split(' ').first);
        title = null;
        trackPerformer = null;
      case 'TITLE':
        number == null ? album = unquote(rest) : title = unquote(rest);
      case 'PERFORMER':
        number == null
            ? performer = unquote(rest)
            : trackPerformer = unquote(rest);
      case 'INDEX':
        final parts = rest.trim().split(RegExp(r'\s+'));
        if (number == null || parts.length < 2 || parts[0] != '01') break;
        final time = parts[1].split(':').map(int.tryParse).toList();
        if (time.length != 3 || time.contains(null)) break;
        // mm:ss:ff, 75 frames a second.
        final ms = (time[0]! * 60 + time[1]!) * 1000 + time[2]! * 1000 ~/ 75;
        tracks.add((
          number: number,
          title: title ?? 'Track $number',
          performer: trackPerformer,
          startMs: ms,
        ));
    }
  }
  return file == null ? null : _sheet(file, album, performer, tracks);
}

CueSheet? _sheet(
  String file,
  String? album,
  String? performer,
  List<CueTrack> tracks,
) => tracks.isEmpty
    ? null
    : (file: file, album: album, performer: performer, tracks: tracks);

String _base(String fileName) {
  final dot = fileName.lastIndexOf('.');
  return (dot > 0 ? fileName.substring(0, dot) : fileName).toLowerCase();
}

/// Song maps (as from the native library) with each file a CUE sheet splits
/// replaced by one map per track. Matched by name without extension, since
/// sheets often still name the .wav the rip was made from.
List<Map<String, dynamic>> splitByCue(
  List<Map<String, dynamic>> songs,
  List<CueSheet> sheets,
) {
  if (sheets.isEmpty) return songs;
  final byBase = {for (final sheet in sheets) _base(sheet.file): sheet};
  return [
    for (final song in songs)
      if (byBase[_base('${song['fileName'] ?? ''}')] case final sheet?)
        ..._tracksOf(song, sheet)
      else
        song,
  ];
}

Iterable<Map<String, dynamic>> _tracksOf(
  Map<String, dynamic> song,
  CueSheet sheet,
) sync* {
  final length = (song['duration'] as num?)?.toInt() ?? 0;
  final tracks = sheet.tracks;
  for (var i = 0; i < tracks.length; i++) {
    final track = tracks[i];
    final end = i + 1 < tracks.length ? tracks[i + 1].startMs : length;
    if (end <= track.startMs) continue; // sheet longer than the file
    yield {
      ...song,
      'id': '${song['id']}#${track.number}',
      'title': track.title,
      'artist': track.performer ?? sheet.performer ?? song['artist'],
      'albumArtist': sheet.performer ?? song['albumArtist'] ?? song['artist'],
      'album': sheet.album ?? song['album'],
      'track': track.number,
      'duration': end - track.startMs,
      'startMs': track.startMs,
      'cueTrack': track.number,
    };
  }
}
