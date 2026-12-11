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
}
