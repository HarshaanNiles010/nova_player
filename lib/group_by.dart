import 'song.dart';

enum GroupBy { none, artist, artistAlbum, album, genre, year, format }

extension GroupByDetails on GroupBy {
  String get label => switch (this) {
    GroupBy.none => 'None',
    GroupBy.artist => 'Artist',
    GroupBy.artistAlbum => 'Artist, then album',
    GroupBy.album => 'Album',
    GroupBy.genre => 'Genre',
    GroupBy.year => 'Year',
    GroupBy.format => 'Format',
  };

  String keyFor(Song song) => switch (this) {
    GroupBy.none => '',
    GroupBy.artist || GroupBy.artistAlbum => song.artist,
    GroupBy.album => '${song.album} · ${song.albumArtist}',
    GroupBy.genre => song.genre,
    GroupBy.year => song.year,
    GroupBy.format => song.format,
  };
}

/// Groups sorted by key (case-insensitive), or with [keepOrder] in the order
/// their first song appears; songs keep their order inside a group.
Map<String, List<Song>> groupSongs(
  List<Song> songs,
  String Function(Song song) keyFor, {
  bool keepOrder = false,
}) {
  final groups = <String, List<Song>>{};
  for (final song in songs) {
    groups.putIfAbsent(keyFor(song), () => []).add(song);
  }
  if (keepOrder) return groups;
  return Map.fromEntries(
    groups.entries.toList()
      ..sort((a, b) => a.key.toLowerCase().compareTo(b.key.toLowerCase())),
  );
}

/// Album heading inside an artist group, for [GroupBy.artistAlbum].
typedef AlbumHeading = ({String artist, String album, int count});

/// Songs, with a group-name String before each group and, for
/// [GroupBy.artistAlbum], an [AlbumHeading] before each album in an artist.
/// With [keepOrder] (a ranking sort such as most played), groups and albums
/// follow their top song and songs stay in [songs] order.
List<Object> groupRows(
  List<Song> songs,
  GroupBy groupBy, {
  bool keepOrder = false,
}) {
  if (groupBy == GroupBy.none) return songs;
  return [
    for (final artist in groupSongs(
      songs,
      groupBy.keyFor,
      keepOrder: keepOrder,
    ).entries) ...[
      artist.key,
      if (groupBy == GroupBy.artistAlbum)
        for (final album in groupSongs(
          artist.value,
          (s) => s.album,
          keepOrder: keepOrder,
        ).entries) ...[
          (artist: artist.key, album: album.key, count: album.value.length),
          ...keepOrder ? album.value : inTrackOrder(album.value),
        ]
      else
        ...artist.value,
    ],
  ];
}

/// [rows] with each run of consecutive songs cut into lists of up to
/// [columns], one list per grid row; headings stay as they are.
List<Object> gridRows(List<Object> rows, int columns) {
  final out = <Object>[];
  List<Song>? current;
  for (final row in rows) {
    if (row is Song) {
      if (current == null || current.length == columns) out.add(current = []);
      current.add(row);
    } else {
      current = null;
      out.add(row);
    }
  }
  return out;
}

/// Songs album by album, each in track order.
List<Song> inAlbumOrder(List<Song> songs) => [
  for (final album in groupSongs(
    songs,
    (song) => '${song.album}\u0000${song.albumArtist}',
  ).values)
    ...inTrackOrder(album),
];

/// An album's songs by disc and track number, so they play through in order
/// (and gaplessly); songs without a number follow, by title.
List<Song> inTrackOrder(List<Song> songs) {
  int number(Song song) => song.track == 0 ? 1 << 30 : song.track;
  return [...songs]..sort(
    (a, b) => number(a) != number(b)
        ? number(a) - number(b)
        : a.title.toLowerCase().compareTo(b.title.toLowerCase()),
  );
}
