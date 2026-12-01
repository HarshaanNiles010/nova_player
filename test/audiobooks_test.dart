import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:nova_player/audiobooks.dart';
import 'package:nova_player/song.dart';

Song song(
  String file, {
  String album = 'Book',
  int track = 0,
  String genre = 'Rock',
  String folder = 'Music',
}) => Song(
  id: file,
  title: file,
  artist: 'Author',
  album: album,
  duration: const Duration(hours: 1),
  uri: Uri.parse('content://$file'),
  fileName: file,
  mimeType: 'audio/mp4',
  genre: genre,
  track: track,
  folder: folder,
);

void main() {
  test('tells books from music', () {
    expect(isAudiobook(song('a.m4b')), isTrue);
    expect(isAudiobook(song('a.mp3', genre: 'Audiobook')), isTrue);
    expect(isAudiobook(song('a.mp3', folder: 'Audiobooks/Dune')), isTrue);
    expect(isAudiobook(song('a.mp3')), isFalse);
  });

  test('chapters in track order, resuming where the book was left', () {
    final chapters = booksIn([
      song('2.mp3', track: 2, genre: 'Audiobook'),
      song('1.mp3', track: 1, genre: 'Audiobook'),
      song('song.mp3'),
    ]).values.single;
    expect([for (final c in chapters) c.fileName], ['1.mp3', '2.mp3']);
    expect(resumePoint(chapters, null), (index: 0, position: Duration.zero));
    expect(resumePoint(chapters, (chapter: '2.mp3', ms: 5000)), (
      index: 1,
      position: const Duration(seconds: 5),
    ));
    // A chapter that is gone starts the book over.
    expect(resumePoint(chapters, (chapter: 'gone.mp3', ms: 5000)).index, 0);
  });

  test('a glitch to 0 keeps the place, starting over clears it', () async {
    SharedPreferences.setMockInitialValues({});
    final ch = song('1.mp3', genre: 'Audiobook');
    final marks = Bookmarks.instance;
    await marks.save(ch, const Duration(seconds: 90));
    await marks.save(ch, Duration.zero);
    expect(marks.of(bookOf(ch))?.ms, 90000);
    await marks.clear(bookOf(ch));
    await marks.save(ch, Duration.zero);
    expect(marks.of(bookOf(ch))?.ms, 0);
  });
}
