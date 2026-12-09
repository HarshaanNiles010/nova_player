import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nova_player/backup.dart';
import 'package:nova_player/listening_history.dart';
import 'package:nova_player/scrobbler.dart';
import 'package:shared_preferences/shared_preferences.dart';

PlayRecord listen({int listenedMs = 200000, int lengthMs = 300000}) =>
    PlayRecord(
      start: DateTime.utc(2026, 12, 9, 10),
      songId: '1',
      fileName: 'a.flac',
      title: 'Song',
      artist: 'Artist',
      album: 'Unknown album',
      genre: '',
      listenedMs: listenedMs,
      lengthMs: lengthMs,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a listen counts after half the song or 4 minutes', () {
    expect(scrobbles(listen(listenedMs: 149000, lengthMs: 300000)), isFalse);
    expect(scrobbles(listen(listenedMs: 150000, lengthMs: 300000)), isTrue);
    expect(scrobbles(listen(listenedMs: 240000, lengthMs: 900000)), isTrue);
  });

  test('a listen is sent with its time, and no placeholder album', () {
    final json = listenJson(listen());
    expect(
      json['listened_at'],
      DateTime.utc(2026, 12, 9, 10).millisecondsSinceEpoch ~/ 1000,
    );
    final track = json['track_metadata']! as Map<String, Object>;
    expect(track['track_name'], 'Song');
    expect(track.containsKey('release_name'), isFalse);
  });

  test('tokens stay out of backups and survive a restore', () async {
    final dir = await Directory.systemTemp.createTemp('nova');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.novaplayer/music_library'),
          (call) async => dir.path,
        );
    SharedPreferences.setMockInitialValues({
      'theme_id': 'obel',
      '${secretKeyPrefix}listenbrainz_token': 'abc',
    });
    final backup = await createBackup();
    expect(backup, isNot(contains('abc')));
    expect(backup, contains('obel'));

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('theme_id', 'changed');
    await restoreBackup(backup);
    expect(prefs.getString('theme_id'), 'obel');
    expect(prefs.getString('${secretKeyPrefix}listenbrainz_token'), 'abc');
    await dir.delete(recursive: true);
  });
}
