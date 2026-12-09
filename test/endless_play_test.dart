import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:nova_player/endless_play.dart';
import 'package:nova_player/listening_history.dart';
import 'package:nova_player/song.dart';

Song song(
  String file, {
  String artist = 'A',
  String genre = 'Rock',
  String year = '2010',
}) => Song(
  id: file,
  title: file,
  artist: artist,
  album: 'Album $artist',
  duration: const Duration(minutes: 3),
  uri: Uri.parse('content://$file'),
  fileName: file,
  mimeType: 'audio/flac',
  genre: genre,
  year: year,
);

PlayRecord skip(String file) => PlayRecord(
  start: DateTime(2026, 1, 1),
  songId: file,
  fileName: file,
  title: file,
  artist: 'A',
  album: '',
  genre: '',
  listenedMs: 2000,
  lengthMs: 180000,
);

void main() {
  final seed = song('seed.flac');
  final sameArtist = song('a2.flac');
  final sameGenre = song('b.flac', artist: 'B');
  final unrelated = song('c.flac', artist: 'C', genre: 'Jazz', year: '1960');

  test('picks only related songs, never the excluded ones', () {
    final picks = endlessPicks(
      seeds: [seed],
      library: [seed, sameArtist, sameGenre, unrelated],
      history: const [],
      exclude: {seed.id},
      random: math.Random(1),
    );
    expect(picks.toSet(), {sameArtist, sameGenre});
  });

  test('songs you skip come up far less often', () {
    var skippedFirst = 0;
    for (var i = 0; i < 200; i++) {
      final picks = endlessPicks(
        seeds: [seed],
        library: [song('x.flac'), song('y.flac')],
        history: [for (var n = 0; n < 5; n++) skip('x.flac')],
        exclude: const {},
        count: 1,
        random: math.Random(i),
      );
      if (picks.single.id == 'x.flac') skippedFirst++;
    }
    expect(skippedFirst, lessThan(50));
  });

  test('nothing to seed from, nothing picked', () {
    expect(
      endlessPicks(
        seeds: const [],
        library: [sameArtist],
        history: const [],
        exclude: const {},
      ),
      isEmpty,
    );
  });
}
