import 'package:flutter_test/flutter_test.dart';
import 'package:nova_player/cue.dart';
import 'package:nova_player/song.dart';

const sheet = '''
REM GENRE Rock
PERFORMER "The Band"
TITLE "Live Album"
FILE "Live Album.wav" WAVE
  TRACK 01 AUDIO
    TITLE "Opener"
    INDEX 00 00:00:00
    INDEX 01 00:00:00
  TRACK 02 AUDIO
    TITLE "Second"
    PERFORMER "Guest"
    INDEX 01 03:20:37
''';

void main() {
  test('parses album, tracks and mm:ss:ff starts', () {
    final cue = parseCue(sheet)!;
    expect(cue.file, 'Live Album.wav');
    expect(cue.album, 'Live Album');
    expect(cue.performer, 'The Band');
    expect([for (final t in cue.tracks) t.title], ['Opener', 'Second']);
    expect(cue.tracks[1].startMs, 200000 + 37 * 1000 ~/ 75);
    expect(cue.tracks[1].performer, 'Guest');
    expect(parseCue('TITLE "No file"'), isNull);
  });

  test('splits the matching file into tracks, ignoring its extension', () {
    final songs = splitByCue(
      [
        {'id': '7', 'fileName': 'Live Album.flac', 'duration': 300000},
        {'id': '8', 'fileName': 'Other.flac', 'duration': 1000},
      ],
      [parseCue(sheet)!],
    ).map(Song.fromMap).toList();
    expect(
      [for (final s in songs) s.title],
      ['Opener', 'Second', 'Unknown title'],
    );
    final second = songs[1];
    expect(second.id, '7#2');
    expect(second.artist, 'Guest');
    expect(second.album, 'Live Album');
    expect(second.start, const Duration(milliseconds: 200493));
    expect(second.duration, const Duration(milliseconds: 300000 - 200493));
    expect(second.key, 'Live Album.flac#2');
    expect(songs[0].key, isNot(second.key));
    expect(songs[2].key, 'Other.flac');
  });
}
