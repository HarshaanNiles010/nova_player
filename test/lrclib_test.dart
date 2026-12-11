import 'package:flutter_test/flutter_test.dart';
import 'package:nova_player/downloads.dart';
import 'package:nova_player/song.dart';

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

  test('Deezer and iTunes covers parse, skipping missing ones', () {
    final deezer = deezerCovers({
      'data': [
        {
          'id': 1,
          'title': 'Album',
          'cover_medium': 'https://e/cover/abc/250x250.jpg',
          'cover_xl': 'https://e/cover/abc/1000x1000.jpg',
          'artist': {'name': 'Band'},
        },
        {
          'id': 2,
          'title': 'No art',
          'cover_medium': 'https://e/images/cover//250x250.jpg',
          'cover_xl': 'https://e/images/cover//1000x1000.jpg',
          'artist': {'name': 'Band'},
        },
        {
          'album': {
            'id': 3,
            'title': 'From a track',
            'cover_medium': 'https://e/cover/def/250x250.jpg',
            'cover_xl': 'https://e/cover/def/1000x1000.jpg',
          },
          'artist': {'name': 'Band'},
        },
      ],
    });
    expect(deezer.map((c) => c.title), ['Album', 'From a track']);
    expect(deezerCovers({'error': 'quota'}), isEmpty);
    final itunes = itunesCovers({
      'results': [
        {
          'collectionId': 4,
          'collectionName': 'Album',
          'artistName': 'Band',
          'artworkUrl100': 'https://a/x/100x100bb.jpg',
        },
      ],
    });
    expect(itunes.single.full.toString(), 'https://a/x/1200x1200bb.jpg');
    expect(itunes.single.preview.toString(), 'https://a/x/250x250bb.jpg');
  });

  test('a cover is used without asking only for the same album and artist', () {
    final song = Song(
      id: '1',
      title: 'Song',
      artist: 'The Band feat. Someone',
      album: 'Abbey Road',
      albumArtist: 'The Band',
      duration: Duration.zero,
      uri: Uri(),
      fileName: 'song.flac',
      mimeType: 'audio/flac',
    );
    CoverChoice choice(String title, String artist) => (
      source: 'test',
      id: '',
      title: title,
      artist: artist,
      preview: Uri(),
      full: Uri(),
    );
    expect(
      coverMatches(song, choice('Abbey Road (Remastered)', 'the band')),
      isTrue,
    );
    expect(coverMatches(song, choice('Abbey Road', '')), isTrue);
    expect(coverMatches(song, choice('Abbey Road', 'Other')), isFalse);
    expect(coverMatches(song, choice('Let It Be', 'The Band')), isFalse);
  });
}
