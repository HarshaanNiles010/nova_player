import 'package:flutter_test/flutter_test.dart';
import 'package:nova_player/bulk_download.dart';
import 'package:nova_player/downloads.dart';
import 'package:nova_player/song.dart';

Song song(
  String id, {
  String title = 'Song',
  String artist = 'Band',
  String? albumArtist,
  int cueTrack = 0,
}) => Song(
  id: id,
  title: title,
  artist: artist,
  album: 'Album',
  albumArtist: albumArtist,
  duration: Duration.zero,
  uri: Uri(),
  fileName: '$id.flac',
  mimeType: 'audio/flac',
  cueTrack: cueTrack,
);

void main() {
  test('each artist gets the spelling most songs use', () {
    final spellings = commonSpellings([
      song('1', artist: "World's End Girlfriend"),
      song('2', artist: "World's End Girlfriend"),
      song('3', artist: "world's end girlfriend"),
    ]);
    expect(spellings["world's end girlfriend"], "World's End Girlfriend");
  });

  test('what goes into a file: edits, spelling, tags to fill', () {
    final spellings = {'band': 'Band', 'the band': 'The Band'};
    final odd = song('1', artist: 'the band');
    final t = fileTags(
      odd,
      spellings: spellings,
      edited: false,
      fill: {'year': '2001'},
    );
    expect(t.set, {'artist': 'The Band', 'albumArtist': 'The Band'});
    expect(t.fill, {'year': '2001'});
    final edited = fileTags(song('2'), spellings: spellings, edited: true);
    expect(edited.set, {
      'title': 'Song',
      'artist': 'Band',
      'album': 'Album',
      'albumArtist': 'Band',
    });
    expect(
      fileTags(song('3'), spellings: spellings, edited: false).set,
      isEmpty,
    );
    final cue = fileTags(
      song('4', artist: 'the band', cueTrack: 2),
      spellings: spellings,
      edited: true,
      fill: {'year': '2001'},
    );
    expect(cue.set, isEmpty);
    expect(cue.fill, isEmpty);
  });

  test('album tags from MusicBrainz, iTunes and Deezer', () {
    final mb = musicBrainzAlbumTags({
      'releases': [
        {
          'date': '2016-10-21',
          'artist-credit': [
            {'name': 'Swans', 'joinphrase': ''},
          ],
          'genres': [
            {'name': 'noise rock', 'count': 1},
            {'name': 'experimental rock', 'count': 5},
          ],
          'media': [
            {
              'tracks': [
                {'title': 'Cloud of Forgetting', 'position': 1},
                {'title': 'The Glowing Man (Edit)', 'position': 5},
              ],
            },
          ],
        },
      ],
    })!;
    expect(
      (mb.year, mb.genre, mb.albumArtist),
      ('2016', 'Experimental Rock', 'Swans'),
    );
    expect(mb.tracks[plainTitle('The Glowing Man')], 5);

    final it = itunesAlbumTags({
      'results': [
        {
          'wrapperType': 'collection',
          'releaseDate': '2014-05-12T07:00:00Z',
          'primaryGenreName': 'Rock',
          'artistName': 'Band',
        },
        {'wrapperType': 'track', 'trackName': 'Song', 'trackNumber': 3},
      ],
    })!;
    expect((it.year, it.genre, it.albumArtist), ('2014', 'Rock', 'Band'));
    expect(fillFrom(it, song('1')), {
      'year': '2014',
      'genre': 'Rock',
      'albumArtist': 'Band',
      'track': '3',
    });

    final dz = deezerAlbumTags({
      'title': 'Album',
      'release_date': '1999-01-01',
      'genres': {
        'data': [
          {'name': 'Pop'},
        ],
      },
      'artist': {'name': 'Band'},
      'tracks': {
        'data': [
          {'title': 'Intro'},
          {'title': 'Song'},
        ],
      },
    })!;
    expect(
      (dz.year, dz.genre, dz.tracks[plainTitle('Song')]),
      ('1999', 'Pop', 2),
    );
    expect(musicBrainzAlbumTags({'releases': []}), isNull);
    expect(itunesAlbumTags({'results': []}), isNull);
  });

  test('gaps in one site\'s tags are filled from the next', () {
    final merged = mergeAlbumTags(
      (year: '2016', genre: null, albumArtist: 'Swans', tracks: {'a': 1}),
      (year: '2015', genre: 'Rock', albumArtist: 'SWANS', tracks: {'a': 9}),
    );
    expect(
      (merged.year, merged.genre, merged.albumArtist, merged.tracks['a']),
      ('2016', 'Rock', 'Swans', 1),
    );
  });
}
