import 'package:flutter_test/flutter_test.dart';
import 'package:nova_player/bulk_download.dart';
import 'package:nova_player/song.dart';

Song song(String id) => Song(
  id: id,
  title: id,
  artist: 'Band',
  album: 'Album',
  duration: Duration.zero,
  uri: Uri(),
  fileName: '$id.flac',
  mimeType: 'audio/flac',
);

void main() {
  test('the Retry list reads back, without songs gone from the library', () {
    final a = song('a'), b = song('b'), c = song('c');
    final json = encodeTasks([
      (songs: [a, b], cover: true),
      (songs: [c], cover: false),
    ]);
    final back = decodeTasks(json, [a, c]);
    expect(back.map((t) => '${t.cover} ${t.songs.map((s) => s.id)}'), [
      'true (a)',
      'false (c)',
    ]);
    expect(decodeTasks(json, [b]).single.songs.single.id, 'b');
    expect(decodeTasks('not json', [a]), isEmpty);
  });

  test('search finds artists and albums, names starting with it first', () {
    Song track(String id, String artist, String album) => Song(
      id: id,
      title: id,
      artist: artist,
      album: album,
      duration: Duration.zero,
      uri: Uri(),
      fileName: '$id.flac',
      mimeType: 'audio/flac',
    );
    final library = [
      track('1', 'Swans', 'The Glowing Man'),
      track('2', 'Swans', 'The Glowing Man'),
      track('3', 'Black Swan Lane', 'Staring'),
      track('4', 'Grouper', 'Swan Song'),
    ];
    final found = findScopes(library, 'swan');
    expect(found.map((s) => s.label), [
      'Swan Song',
      'Swans',
      'Black Swan Lane',
    ]);
    expect(found[1].detail, 'Artist · 2 songs');
    expect(library.where(found[0].has).map((s) => s.id), ['4']);
    expect(findScopes(library, '  '), isEmpty);
    final mixed = findScopes([
      track('5', 'Lane', 'X'),
      track('6', 'lane', 'X'),
      track('7', 'Lane', 'X'),
    ], 'lane');
    expect(mixed.map((s) => (s.label, s.detail)), [
      ('Lane', 'Artist · 3 songs'),
    ]);
  });
}
