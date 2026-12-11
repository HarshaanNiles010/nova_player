import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:nova_player/queues.dart';
import 'package:nova_player/song.dart';

Song song(String id) => Song(
  id: id,
  title: id,
  artist: 'A',
  album: 'B',
  duration: const Duration(minutes: 3),
  uri: Uri.parse('content://$id'),
  fileName: '$id.flac',
  mimeType: 'audio/flac',
);

void main() {
  test('a queue survives a save', () {
    final queue = NamedQueue('Gym', ['1', '2'], index: 1, positionMs: 4000);
    final loaded = NamedQueue.fromJson(queue.toJson());
    expect((loaded.name, loaded.index, loaded.positionMs), ('Gym', 1, 4000));
    expect(loaded.ids, ['1', '2']);
  });

  test('deleted songs drop out, and the playing one is found again', () {
    final queue = NamedQueue('Q', ['1', '2', '3'], index: 2);
    final resolved = QueueSet.resolve(queue, [song('1'), song('3')])!;
    expect([for (final s in resolved.songs) s.id], ['1', '3']);
    expect(resolved.index, 1);
  });

  test('the playing song gone: start at the top; nothing left: null', () {
    final queue = NamedQueue('Q', ['1', '2'], index: 1);
    expect(QueueSet.resolve(queue, [song('1')])!.index, 0);
    expect(QueueSet.resolve(queue, [song('9')]), isNull);
  });

  test(
    'songs go to a queue that is not playing, or a new waiting one',
    () async {
      SharedPreferences.setMockInitialValues({});
      final set = QueueSet.instance
        ..queues = [
          NamedQueue('Q1', ['1']),
          NamedQueue('Q2', ['2']),
        ]
        ..active = 0;
      await set.addTo(1, [song('3'), song('4')]);
      expect(set.queues[1].ids, ['2', '3', '4']);
      expect(await set.addNew([song('5')]), isTrue);
      expect(set.queues.last.name, 'Queue 3');
      expect(set.queues.last.ids, ['5']);
      expect(set.active, 0);
    },
  );
}
