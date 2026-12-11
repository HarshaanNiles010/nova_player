import 'package:flutter_test/flutter_test.dart';
import 'package:nova_player/smart_playlists.dart';
import 'package:nova_player/song.dart';

Song song(
  String id, {
  String genre = 'Unknown genre',
  String year = 'Unknown year',
  String artist = 'Unknown artist',
}) => Song(
  id: id,
  title: id,
  artist: artist,
  album: 'Album',
  duration: const Duration(minutes: 3),
  uri: Uri(),
  fileName: '$id.flac',
  mimeType: 'audio/flac',
  genre: genre,
  year: year,
);

void main() {
  final thursdayNight = DateTime(2026, 12, 10, 22);
  String name(List<Song> songs, {List<String> taken = const []}) =>
      suggestPlaylistName(songs, taken: taken, now: thursdayNight);

  test('two main genres are mixed', () {
    final n = name([
      for (var i = 0; i < 6; i++) song('r$i', genre: 'Post-Rock'),
      for (var i = 0; i < 4; i++) song('a$i', genre: 'Ambient'),
    ]);
    expect(n, startsWith('Post-Rock & Ambient '));
  });

  test('one genre from one decade names both', () {
    final n = name([
      for (var i = 0; i < 4; i++) song('s$i', genre: 'Shoegaze', year: '201$i'),
    ]);
    expect(n, startsWith('2010s Shoegaze '));
  });

  test('no genres: the main artist, else the decade, else the time', () {
    expect(
      name([song('1', artist: 'Swans'), song('2', artist: 'Swans')]),
      'Mostly Swans',
    );
    expect(
      name([song('1', year: '1994'), song('2', year: '1999')]),
      startsWith('1990s '),
    );
    expect(name([song('1'), song('2')]), startsWith('Thursday Night '));
  });

  test('never repeats a name already taken', () {
    final songs = [song('1', artist: 'Swans'), song('2', artist: 'Swans')];
    expect(name(songs, taken: ['mostly swans']), 'Mostly Swans 2');
    expect(
      name(songs, taken: ['Mostly Swans', 'Mostly Swans 2']),
      'Mostly Swans 3',
    );
  });
}
