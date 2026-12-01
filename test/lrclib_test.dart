import 'package:flutter_test/flutter_test.dart';
import 'package:nova_player/downloads.dart';

void main() {
  test('lyrics.ovh drops its French heading and empty answers', () {
    expect(
      lyricsOvhLyrics({
        'lyrics':
            'Paroles de la chanson Yellow par Coldplay\r\nLook at the stars',
      }),
      'Look at the stars',
    );
    expect(lyricsOvhLyrics({'lyrics': '  '}), isNull);
    expect(lyricsOvhLyrics({'error': 'No lyrics found'}), isNull);
  });

  test('synced lyrics win over plain, empty ones are skipped', () {
    expect(
      lrclibLyrics({'syncedLyrics': '[00:01.00]Hi', 'plainLyrics': 'Hi'}),
      '[00:01.00]Hi',
    );
    expect(lrclibLyrics({'syncedLyrics': ' ', 'plainLyrics': 'Hi'}), 'Hi');
    expect(lrclibLyrics({'instrumental': true}), isNull);
    expect(lrclibLyrics('not a record'), isNull);
  });

  test('search takes the closest length within 3 seconds', () {
    final results = [
      {'duration': 250, 'plainLyrics': 'live'},
      {'duration': 202, 'plainLyrics': 'near'},
      {'duration': 200, 'plainLyrics': 'exact'},
      {'duration': 200, 'instrumental': true},
    ];
    expect(closestLrclibLyrics(results, 200), 'exact');
    expect(closestLrclibLyrics(results, 230), isNull);
    expect(closestLrclibLyrics(null, 200), isNull);
  });

  test('cover lookup keeps confident MusicBrainz matches, each once', () {
    expect(
      releaseGroups({
        'release-groups': [
          {'id': 'album', 'title': 'Album', 'score': 100},
          {'id': 'weak', 'title': 'Weak', 'score': 60},
        ],
      }),
      [(id: 'album', title: 'Album')],
    );
    Map<String, Object> release(String id) => {
      'release-group': {'id': id, 'title': id.toUpperCase()},
    };
    expect(
      releaseGroups({
        'recordings': [
          {
            'score': 100,
            'releases': [release('lp'), release('lp'), release('single')],
          },
          {
            'score': 40,
            'releases': [release('cover version')],
          },
        ],
      }).map((choice) => choice.id),
      ['lp', 'single'],
    );
    expect(releaseGroups('not json'), isEmpty);
  });
}
