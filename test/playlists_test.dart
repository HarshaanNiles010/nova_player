import 'package:flutter_test/flutter_test.dart';
import 'package:nova_player/playlists.dart';
import 'package:nova_player/song.dart';
import 'package:shared_preferences/shared_preferences.dart';

Song song(String id, String file) => Song.fromMap({
  'id': id,
  'title': file,
  'uri': 'content://media/$id',
  'fileName': file,
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});

  test('finds songs by file name after Android re-indexes their ids', () {
    final store = PlaylistStore.instance
      ..restore(
        '{"Mix": [{"id": "1", "file": "a.flac"}, "2", '
        '{"id": "3", "file": "gone.mp3"}]}',
      );
    // a.flac got a new id; "2" is an old-format bare id; gone.mp3 was deleted.
    final library = [song('99', 'a.flac'), song('2', 'b.opus')];

    expect(store.songsOf('Mix', library).map((s) => s.fileName), [
      'a.flac',
      'b.opus',
    ]);
    expect(store.contains('Mix', library.first), isTrue);
    expect(store.lengthOf('Mix'), 3);
  });

  test('finds a CUE track after re-indexing, not the whole file', () {
    final store = PlaylistStore.instance
      ..restore('{"Mix": [{"id": "1#2", "file": "a.flac#2"}]}');
    Song track(int number) => Song.fromMap({
      'id': '99#$number',
      'title': 'Track $number',
      'uri': 'content://media/99',
      'fileName': 'a.flac',
      'cueTrack': number,
    });
    expect(store.songsOf('Mix', [track(1), track(2)]).map((s) => s.title), [
      'Track 2',
    ]);
  });

  test('reorder keeps entries for songs no longer on the phone', () async {
    final store = PlaylistStore.instance
      ..restore(
        '{"Fav": [{"id": "1", "file": "a"}, {"id": "9", "file": "gone"}, '
        '{"id": "2", "file": "b"}]}',
      );
    final library = [song('1', 'a'), song('2', 'b')];
    await store.reorder('Fav', library.reversed.toList());
    expect(store.songsOf('Fav', library).map((s) => s.id), ['2', '1']);
    expect(store.lengthOf('Fav'), 3);
  });

  test('several songs are added once each and removed together', () async {
    final store = PlaylistStore.instance
      ..restore('{"Mix": [{"id": "1", "file": "a"}]}');
    final library = [song('1', 'a'), song('2', 'b'), song('3', 'c')];
    await store.addAll('Mix', library);
    expect(store.lengthOf('Mix'), 3);
    await store.removeAll('Mix', library.take(2));
    expect(store.songsOf('Mix', library).map((s) => s.id), ['3']);
  });
}
