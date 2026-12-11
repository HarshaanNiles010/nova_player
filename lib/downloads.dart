import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';

import 'song.dart';
import 'theme.dart';

/// Themes anyone can add to by editing themes/catalog.json in the repo.
final themeCatalogUrl = Uri.parse(
  'https://raw.githubusercontent.com/HarshaanNiles010/nova_player/main/themes/catalog.json',
);

Future<Uint8List> _get(Uri url) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  try {
    final request = await client.getUrl(url);
    // LRCLIB asks apps to name themselves.
    request.headers.set(
      HttpHeaders.userAgentHeader,
      'Nova Player (https://github.com/HarshaanNiles010/nova_player)',
    );
    // connectionTimeout only covers connecting; a server that stalls after
    // that would leave a spinner up forever.
    final response = await request.close().timeout(_readTimeout);
    final bytes = await response
        .timeout(_readTimeout)
        .fold<BytesBuilder>(
          BytesBuilder(),
          (builder, chunk) => builder..add(chunk),
        );
    if (response.statusCode != 200) {
      throw HttpException('HTTP ${response.statusCode}', uri: url);
    }
    return bytes.takeBytes();
  } finally {
    client.close(force: true);
  }
}

const _readTimeout = Duration(seconds: 20);

Future<List<AppThemePreset>> fetchThemeCatalog() async =>
    parseThemeCatalog(utf8.decode(await _get(themeCatalogUrl)));

/// Skips entries that are not valid themes instead of failing the whole list.
List<AppThemePreset> parseThemeCatalog(String json) => [
  for (final item in jsonDecode(json) as List<dynamic>) ?_tryTheme(item),
];

AppThemePreset? _tryTheme(Object? item) {
  try {
    return AppThemePreset.fromJson(item as Map<String, dynamic>);
  } catch (_) {
    return null;
  }
}

/// (weight, .ttf url) pairs from a Google Fonts css2 stylesheet.
List<(int, Uri)> fontFileUrls(String css) => [
  for (final match in RegExp(
    r'font-weight:\s*(\d+);\s*src:\s*url\((https://[^)]+\.ttf)\)',
  ).allMatches(css))
    (int.parse(match[1]!), Uri.parse(match[2]!)),
];

/// Downloaded font files live in `<app files>/fonts/<family>-<weight>.ttf`.
Future<Directory> _fontDir() async {
  final files = await const MethodChannel('com.novaplayer/music_library')
      .invokeMethod<String>('getFilesDir');
  return Directory('$files/fonts').create(recursive: true);
}

String _stem(String name) =>
    name.toLowerCase().replaceAll(RegExp('[^a-z0-9]+'), '-');

/// Weight files of [name] only: "nunito-400.ttf", not "nunito-sans-400.ttf".
bool _isFileOf(File file, String name) =>
    RegExp('^${RegExp.escape(_stem(name))}-\\d+\\.ttf\$')
        .hasMatch(file.uri.pathSegments.last);

/// Downloads regular and bold of a Google Fonts family and saves the files.
/// Throws when the family does not exist or the phone is offline.
Future<void> downloadFont(String name) async {
  // Without a browser user agent, Google serves plain .ttf files.
  final css = utf8.decode(
    await _get(
      Uri.https('fonts.googleapis.com', '/css2', {
        'family': '$name:wght@400;700',
      }),
    ),
  );
  final urls = fontFileUrls(css);
  if (urls.isEmpty) throw FormatException('No font files for $name');
  // Fetch every weight before saving any, so a failed download leaves no
  // half-installed font that loads without its bold.
  final files = [for (final (weight, url) in urls) (weight, await _get(url))];
  final dir = await _fontDir();
  for (final (weight, bytes) in files) {
    await File('${dir.path}/${_stem(name)}-$weight.ttf').writeAsBytes(bytes);
  }
}

/// Fonts from other foundries, listed in fonts/catalog.json in the repo.
final fontCatalogUrl = Uri.parse(
  'https://raw.githubusercontent.com/HarshaanNiles010/nova_player/main/fonts/catalog.json',
);

/// Sites a catalog font may be downloaded from; anything else is skipped.
const fontHosts = {'typographic.systems'};

/// A font in the catalog: a zip on its foundry's site and the regular and
/// bold .ttf files inside it.
class CatalogFont {
  const CatalogFont({
    required this.name,
    required this.by,
    required this.license,
    required this.zip,
    required this.regular,
    required this.bold,
  });

  final String name;
  final String by;
  final String license;
  final Uri zip;
  final String regular;
  final String bold;
}

Future<List<CatalogFont>> fetchFontCatalog() async =>
    parseFontCatalog(utf8.decode(await _get(fontCatalogUrl)));

/// Skips entries that are malformed or point outside [fontHosts].
List<CatalogFont> parseFontCatalog(String json) => [
  for (final item in jsonDecode(json) as List<dynamic>) ?_tryCatalogFont(item),
];

CatalogFont? _tryCatalogFont(Object? item) {
  try {
    final map = item as Map<String, dynamic>;
    final zip = Uri.parse(map['zip'] as String);
    final regular = map['regular'] as String;
    final bold = map['bold'] as String;
    if (zip.scheme != 'https' ||
        !fontHosts.contains(zip.host) ||
        !regular.endsWith('.ttf') ||
        !bold.endsWith('.ttf')) {
      return null;
    }
    return CatalogFont(
      name: map['name'] as String,
      by: map['by'] as String,
      license: map['license'] as String,
      zip: zip,
      regular: regular,
      bold: bold,
    );
  } catch (_) {
    return null;
  }
}

/// Downloads a catalog font's zip and saves its regular and bold files under
/// [CatalogFont.name], like a Google font. Throws when offline or when the
/// zip lacks either file.
Future<void> downloadCatalogFont(CatalogFont font) async {
  final files = readZipEntries(await _get(font.zip), {font.regular, font.bold});
  final regular = files[font.regular];
  final bold = files[font.bold];
  if (regular == null || bold == null) {
    throw FormatException('${font.zip} has no ${font.regular} or ${font.bold}');
  }
  final dir = await _fontDir();
  await File('${dir.path}/${_stem(font.name)}-400.ttf').writeAsBytes(regular);
  await File('${dir.path}/${_stem(font.name)}-700.ttf').writeAsBytes(bold);
}

/// The [wanted] files of a zip archive, by their path inside it. Supports
/// stored and deflated entries, which is what zip tools write.
Map<String, Uint8List> readZipEntries(Uint8List zip, Set<String> wanted) {
  final data = ByteData.sublistView(zip);
  int u16(int at) => data.getUint16(at, Endian.little);
  int u32(int at) => data.getUint32(at, Endian.little);
  // The end-of-directory record is last, after a comment of up to 64 KB.
  var end = -1;
  for (var i = zip.length - 22; i >= 0 && i >= zip.length - 22 - 0xFFFF; i--) {
    if (u32(i) == 0x06054b50) {
      end = i;
      break;
    }
  }
  if (end < 0) throw const FormatException('Not a zip file');
  final out = <String, Uint8List>{};
  var at = u32(end + 16);
  for (var n = u16(end + 10); n > 0; n--) {
    if (u32(at) != 0x02014b50) throw const FormatException('Bad zip directory');
    final method = u16(at + 10);
    final size = u32(at + 20);
    final nameLength = u16(at + 28);
    final local = u32(at + 42);
    final name = utf8.decode(zip.sublist(at + 46, at + 46 + nameLength));
    at += 46 + nameLength + u16(at + 30) + u16(at + 32);
    if (!wanted.contains(name)) continue;
    final start = local + 30 + u16(local + 26) + u16(local + 28);
    final raw = Uint8List.sublistView(zip, start, start + size);
    out[name] = switch (method) {
      0 => Uint8List.fromList(raw),
      8 => Uint8List.fromList(ZLibDecoder(raw: true).convert(raw)),
      _ => throw FormatException('Unsupported zip compression $method'),
    };
  }
  return out;
}

/// Registers a downloaded font with Flutter; false when its files are gone.
Future<bool> loadDownloadedFont(AppFont font) async {
  final dir = await _fontDir();
  final files = dir.listSync().whereType<File>().where(
    (file) => _isFileOf(file, font.name),
  );
  if (files.isEmpty) return false;
  final loader = FontLoader(font.family!);
  for (final file in files) {
    loader.addFont(file.readAsBytes().then(ByteData.sublistView));
  }
  await loader.load();
  return true;
}

Future<void> deleteFontFiles(String name) async {
  for (final file in (await _fontDir()).listSync().whereType<File>()) {
    if (_isFileOf(file, name)) {
      await file.delete();
    }
  }
}

/// Lyrics for [song] from the first open-source source that has them:
/// LRCLIB, then lyrics-api (synced), then lyrics.ovh (plain). Null when none
/// has them. Throws when no source with an answer could be reached.
///
/// [strict], for downloads nobody checks: LRCLIB only, whose matches agree
/// on the song's length; the other two match title and artist alone and can
/// give an instrumental another song's words.
Future<String?> fetchLyrics(Song song, {bool strict = false}) async {
  Object? unreachable;
  for (final source in [
    _lrclib,
    if (!strict) ...[_lyricsApi, _lyricsOvh],
  ]) {
    try {
      if (await source(song) case final lyrics?) return lyrics;
    } on HttpException {
      // Reached, but it has no lyrics for this song.
    } catch (error) {
      unreachable = error;
    }
  }
  if (unreachable != null) throw unreachable;
  return null;
}

/// LRCLIB (lrclib.net), synced when it has them.
Future<String?> _lrclib(Song song) async {
  final seconds = song.duration.inSeconds;
  try {
    final exact = await _get(
      Uri.https('lrclib.net', '/api/get', {
        'track_name': song.title,
        'artist_name': song.artist,
        'album_name': song.album,
        'duration': '$seconds',
      }),
    );
    final record = jsonDecode(utf8.decode(exact));
    // An instrumental has no words; looking further only finds wrong ones.
    if (record case {'instrumental': true}) return null;
    return lrclibLyrics(record);
  } on HttpException {
    // Not found with this album and length; search by title and artist.
  }
  final found = await _get(
    Uri.https('lrclib.net', '/api/search', {
      'track_name': song.title,
      'artist_name': song.artist,
    }),
  );
  return closestLrclibLyrics(jsonDecode(utf8.decode(found)), seconds);
}

/// lyrics-api (github.com/lujjjh/lyrics-api), synced LRC as plain text.
Future<String?> _lyricsApi(Song song) async {
  // Without the artist, a title alone matches too many other songs.
  if (song.artist == 'Unknown artist') return null;
  final text = utf8.decode(
    await _get(
      Uri.https('lyrics-api.lujjjh.com', '/', {
        'name': song.title,
        'artist': song.artist,
      }),
    ),
  );
  return text.trim().isEmpty ? null : text;
}

/// lyrics.ovh (github.com/NTag/lyrics.ovh), plain lyrics only.
Future<String?> _lyricsOvh(Song song) async {
  if (song.artist == 'Unknown artist') return null;
  final found = await _get(
    Uri(
      scheme: 'https',
      host: 'api.lyrics.ovh',
      pathSegments: ['v1', song.artist, song.title],
    ),
  );
  return lyricsOvhLyrics(jsonDecode(utf8.decode(found)));
}

/// The lyrics in a lyrics.ovh answer, without the French heading it
/// sometimes puts first.
String? lyricsOvhLyrics(Object? json) {
  if (json case {'lyrics': final String text}) {
    final lyrics = text
        .replaceFirst(RegExp(r'^Paroles de la chanson .*\r?\n'), '')
        .trim();
    return lyrics.isEmpty ? null : lyrics;
  }
  return null;
}

/// A cover that may be a song's: where it is from, its album, and its
/// artist ('' when the source does not say), with a small [preview] for
/// the picker and the [full] size to save.
typedef CoverChoice = ({
  String source,

  /// The album's id at [source], for [albumTags].
  String id,
  String title,
  String artist,
  Uri preview,
  Uri full,
});

const _coverSources = [_coverArtArchive, _deezerCovers, _itunesCovers];

/// Covers that may be [song]'s, from the Cover Art Archive (found through
/// MusicBrainz), then Deezer, then iTunes; none needs a key. Throws only when
/// no source could be reached.
Future<List<CoverChoice>> findCovers(Song song) async {
  // Without the artist, a title search matches too many other records.
  if (song.artist == 'Unknown artist') return const [];
  final choices = <Uri, CoverChoice>{};
  Object? unreachable;
  var reached = false;
  for (final source in _coverSources) {
    try {
      for (final choice in await source(song)) {
        choices.putIfAbsent(choice.full, () => choice);
      }
      reached = true;
    } catch (error) {
      unreachable = error;
    }
  }
  if (!reached && unreachable != null) throw unreachable;
  return choices.values.toList();
}

/// Whether [choice] is [song]'s album by its album artist, ignoring case,
/// punctuation and bracketed parts like "(Remastered)".
bool coverMatches(Song song, CoverChoice choice) {
  if (song.album == 'Unknown album') return false;
  if (_plain(choice.title) != _plain(song.album)) return false;
  // MusicBrainz: the artist was in the query.
  if (choice.artist.isEmpty) return true;
  final want = _plain(song.albumArtist);
  final got = _plain(choice.artist);
  return got.isNotEmpty && (got.contains(want) || want.contains(got));
}

String _plain(String text) => text
    .toLowerCase()
    .replaceAll(RegExp(r'[(\[][^)\]]*[)\]]'), '')
    .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), '');

Future<List<CoverChoice>> _coverArtArchive(Song song) async {
  final artist = 'artist:"${_phrase(song.artist)}"';
  final albumArtist = 'artist:"${_phrase(song.albumArtist)}"';
  final searches = [
    if (song.album != 'Unknown album')
      (
        'release-group',
        'releasegroup:"${_phrase(song.album)}" AND $albumArtist',
      ),
    ('recording', 'recording:"${_phrase(song.title)}" AND $artist'),
  ];
  final groups = <String, ({String id, String title})>{};
  for (final (i, (entity, query)) in searches.indexed) {
    // MusicBrainz allows one request per second.
    if (i > 0) await Future<void>.delayed(const Duration(seconds: 1));
    final found = await _get(
      Uri.https('musicbrainz.org', '/ws/2/$entity/', {
        'query': query,
        'fmt': 'json',
        'limit': '5',
      }),
    );
    for (final group in releaseGroups(jsonDecode(utf8.decode(found)))) {
      groups.putIfAbsent(group.id, () => group);
    }
  }
  return [
    for (final group in groups.values.take(8))
      (
        source: 'MusicBrainz',
        id: group.id,
        title: group.title,
        artist: '',
        preview: _coverArtUrl(group.id, 250),
        full: _coverArtUrl(group.id, 1200),
      ),
  ];
}

Uri _coverArtUrl(String id, int size) =>
    Uri.https('coverartarchive.org', '/release-group/$id/front-$size');

Future<List<CoverChoice>> _deezerCovers(Song song) async {
  final hasAlbum = song.album != 'Unknown album';
  final found = await _get(
    Uri.https('api.deezer.com', hasAlbum ? '/search/album' : '/search', {
      'q': hasAlbum
          ? 'artist:"${song.albumArtist}" album:"${song.album}"'
          : 'artist:"${song.artist}" track:"${song.title}"',
      'limit': '5',
    }),
  );
  return deezerCovers(jsonDecode(utf8.decode(found)));
}

/// Covers in a Deezer album or track search; albums without one are left out.
List<CoverChoice> deezerCovers(Object? json) => [
  if (json case {'data': final List<dynamic> items})
    for (final item in items)
      if (item case {'artist': {'name': final String artist}})
        if (item['album'] ?? item
            case {
              'id': final num id,
              'title': final String title,
              'cover_medium': final String preview,
              'cover_xl': final String full,
            }
            // Deezer's link for "no cover" has an empty image id.
            when !full.contains('/cover//'))
          (
            source: 'Deezer',
            id: '$id',
            title: title,
            artist: artist,
            preview: Uri.parse(preview),
            full: Uri.parse(full),
          ),
];

Future<List<CoverChoice>> _itunesCovers(Song song) async {
  final hasAlbum = song.album != 'Unknown album';
  final found = await _get(
    Uri.https('itunes.apple.com', '/search', {
      'term': hasAlbum
          ? '${song.albumArtist} ${song.album}'
          : '${song.artist} ${song.title}',
      'entity': hasAlbum ? 'album' : 'song',
      'limit': '5',
    }),
  );
  return itunesCovers(jsonDecode(utf8.decode(found)));
}

/// Covers in an iTunes album or song search, the full one 1200 pixels wide.
List<CoverChoice> itunesCovers(Object? json) => [
  if (json case {'results': final List<dynamic> items})
    for (final item in items)
      if (item case {
        'collectionId': final num id,
        'collectionName': final String title,
        'artistName': final String artist,
        'artworkUrl100': final String art,
      })
        (
          source: 'iTunes',
          id: '$id',
          title: title,
          artist: artist,
          preview: Uri.parse(art.replaceFirst('100x100bb', '250x250bb')),
          full: Uri.parse(art.replaceFirst('100x100bb', '1200x1200bb')),
        ),
];

/// Throws [HttpException] when that cover is not there.
Future<Uint8List> downloadCover(CoverChoice choice) => _get(choice.full);

/// What a site knows about an album, for filling in missing tags; tracks
/// are numbered by [plainTitle].
typedef AlbumTags = ({
  String? year,
  String? genre,
  String? albumArtist,
  Map<String, int> tracks,
});

/// [text] lower-case without punctuation or bracketed parts, for matching
/// names across sites and tags.
String plainTitle(String text) => _plain(text);

/// [song]'s album on the sites, in [findCovers]' order: the first cover
/// found when [cover], and when [tags], the first site's tags with gaps
/// (often MusicBrainz's genre) filled from the next sites that match.
/// Null when no site has a match.
Future<({Uint8List? cover, AlbumTags? tags})?> fetchMatchingAlbum(
  Song song, {
  required bool cover,
  required bool tags,
}) async {
  if (song.artist == 'Unknown artist' || !(cover || tags)) return null;
  Uint8List? image;
  AlbumTags? merged;
  bool wantCover() => cover && image == null;
  bool wantTags() =>
      tags &&
      (merged == null ||
          merged.year == null ||
          merged.genre == null ||
          merged.tracks.isEmpty);
  for (final source in _coverSources) {
    if (!wantCover() && !wantTags()) break;
    final List<CoverChoice> choices;
    try {
      choices = await source(song);
    } catch (_) {
      continue; // unreachable or busy: try the next source
    }
    for (final choice in choices) {
      if (!coverMatches(song, choice)) continue;
      var used = false;
      if (wantCover()) {
        try {
          image = await downloadCover(choice);
          used = true;
        } on HttpException {
          // Listed without an image (the Cover Art Archive lacks some).
        }
      }
      if (wantTags()) {
        try {
          if (await albumTags(choice) case final found?) {
            merged = mergeAlbumTags(merged, found);
            used = true;
          }
        } catch (_) {}
      }
      if (used) break; // one album per site
    }
  }
  if (image == null && merged == null) return null;
  return (cover: image, tags: merged);
}

/// [first]'s tags, with what it lacks taken from [then].
AlbumTags mergeAlbumTags(AlbumTags? first, AlbumTags then) => first == null
    ? then
    : (
        year: first.year ?? then.year,
        genre: first.genre ?? then.genre,
        albumArtist: first.albumArtist ?? then.albumArtist,
        // Numbers from two releases may differ; only one site's are used.
        tracks: first.tracks.isEmpty ? then.tracks : first.tracks,
      );

/// [choice]'s year, genre, album artist and track numbers from its site.
Future<AlbumTags?> albumTags(CoverChoice choice) async {
  switch (choice.source) {
    case 'MusicBrainz':
      // One request a second, after the searches before it.
      await Future<void>.delayed(const Duration(seconds: 1));
      return musicBrainzAlbumTags(
        jsonDecode(
          utf8.decode(
            await _get(
              Uri.https('musicbrainz.org', '/ws/2/release', {
                'release-group': choice.id,
                'inc': 'recordings+artist-credits+genres',
                'limit': '1',
                'fmt': 'json',
              }),
            ),
          ),
        ),
      );
    case 'iTunes':
      return itunesAlbumTags(
        jsonDecode(
          utf8.decode(
            await _get(
              Uri.https('itunes.apple.com', '/lookup', {
                'id': choice.id,
                'entity': 'song',
              }),
            ),
          ),
        ),
      );
    case 'Deezer':
      return deezerAlbumTags(
        jsonDecode(
          utf8.decode(
            await _get(Uri.https('api.deezer.com', '/album/${choice.id}')),
          ),
        ),
      );
  }
  return null;
}

String? _year(Object? date) =>
    date is String && RegExp(r'^\d{4}').hasMatch(date)
    ? date.substring(0, 4)
    : null;

/// A MusicBrainz release browse (one release of the album).
AlbumTags? musicBrainzAlbumTags(Object? json) {
  if (json case {'releases': [final Map<String, dynamic> release, ...]}) {
    final credits = release['artist-credit'] as List<dynamic>? ?? const [];
    final genres = [...?(release['genres'] as List<dynamic>?)]
      ..sort(
        (a, b) => ((b as Map)['count'] as num? ?? 0).compareTo(
          (a as Map)['count'] as num? ?? 0,
        ),
      );
    return (
      year: _year(release['date']),
      genre: genres.isEmpty ? null : _titleCase((genres.first as Map)['name']),
      albumArtist: credits.isEmpty
          ? null
          : [
              for (final credit in credits)
                if (credit case {'name': final String name})
                  '$name${credit['joinphrase'] ?? ''}',
            ].join(),
      tracks: {
        for (final medium in release['media'] as List<dynamic>? ?? const [])
          for (final track
              in (medium as Map)['tracks'] as List<dynamic>? ?? const [])
            if (track case {
              'title': final String title,
              'position': final int position,
            })
              _plain(title): position,
      },
    );
  }
  return null;
}

/// An iTunes lookup of an album with its songs.
AlbumTags? itunesAlbumTags(Object? json) {
  if (json case {'results': final List<dynamic> results}) {
    final album = results
        .whereType<Map<dynamic, dynamic>>()
        .where((r) => r['wrapperType'] == 'collection')
        .firstOrNull;
    if (album == null) return null;
    return (
      year: _year(album['releaseDate']),
      genre: album['primaryGenreName'] as String?,
      albumArtist: album['artistName'] as String?,
      tracks: {
        for (final r in results)
          if (r case {
            'wrapperType': 'track',
            'trackName': final String title,
            'trackNumber': final int number,
          })
            _plain(title): number,
      },
    );
  }
  return null;
}

/// A Deezer album, numbered in its track order.
AlbumTags? deezerAlbumTags(Object? json) {
  if (json case {
    'title': String _,
    'tracks': {'data': final List<dynamic> data},
  }) {
    return (
      year: _year(json['release_date']),
      genre: switch (json['genres']) {
        {'data': [{'name': final String name}, ...]} => name,
        _ => null,
      },
      albumArtist: switch (json['artist']) {
        {'name': final String name} => name,
        _ => null,
      },
      tracks: {
        for (final (i, track) in data.indexed)
          if (track case {'title': final String title}) _plain(title): i + 1,
      },
    );
  }
  return null;
}

String? _titleCase(Object? text) => text is String && text.isNotEmpty
    ? text
          .split(' ')
          .map((w) => w.isEmpty ? w : w[0].toUpperCase() + w.substring(1))
          .join(' ')
    : null;

/// [text] inside a quoted MusicBrainz (Lucene) phrase.
String _phrase(String text) =>
    text.replaceAll(r'\', r'\\').replaceAll('"', r'\"');

/// Release groups in a MusicBrainz release-group or recording search that
/// score 90 or more, in order, each once.
List<({String id, String title})> releaseGroups(Object? json) {
  if (json is! Map<String, dynamic>) return const [];
  final found = <String, ({String id, String title})>{};
  void add(Object? group) {
    if (group case {'id': final String id, 'title': final String title}) {
      found.putIfAbsent(id, () => (id: id, title: title));
    }
  }

  for (final group in json['release-groups'] as List<dynamic>? ?? const []) {
    if (group case {'score': final int score} when score >= 90) add(group);
  }
  for (final recording in json['recordings'] as List<dynamic>? ?? const []) {
    if (recording
        case {
          'score': final int score,
          'releases': final List<dynamic> releases,
        }
        when score >= 90) {
      for (final release in releases) {
        if (release case {'release-group': final group}) add(group);
      }
    }
  }
  return found.values.toList();
}

/// The lyrics of one LRCLIB record, synced first.
String? lrclibLyrics(Object? record) {
  if (record is! Map<String, dynamic>) return null;
  for (final key in ['syncedLyrics', 'plainLyrics']) {
    if (record[key] case final String text when text.trim().isNotEmpty) {
      return text;
    }
  }
  return null;
}

/// Lyrics of the search result whose length is closest to [seconds], within
/// 3 seconds, so a live or extended version is not used.
String? closestLrclibLyrics(Object? results, int seconds) {
  if (results is! List<dynamic>) return null;
  final candidates = [
    for (final record in results)
      if (record case {'duration': final num length}
          when (length - seconds).abs() <= 3 && lrclibLyrics(record) != null)
        (record, (length - seconds).abs()),
  ]..sort((a, b) => a.$2.compareTo(b.$2));
  return candidates.isEmpty ? null : lrclibLyrics(candidates.first.$1);
}
