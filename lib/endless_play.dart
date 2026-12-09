import 'dart:math' as math;

import 'audiobooks.dart';
import 'listening_history.dart';
import 'listening_stats.dart';
import 'song.dart';

/// Songs to add when the list runs out with endless play on: like the
/// last songs played ([seeds]), nudged by your own plays and skips.
///
/// A song scores for sharing the seeds' artist, album, genres and era; songs
/// you play to the end score more, songs you skip less. Picks are drawn at
/// random weighted by score, so endless play doesn't repeat itself.
List<Song> endlessPicks({
  required List<Song> seeds,
  required List<Song> library,
  required List<PlayRecord> history,
  required Set<String> exclude,
  int count = 5,
  math.Random? random,
}) {
  if (seeds.isEmpty) return const [];
  final rng = random ?? math.Random();
  final artists = <String, int>{};
  final albums = <String>{};
  final genres = <String, int>{};
  final years = <int>[];
  for (final seed in seeds) {
    artists[seed.artist] = (artists[seed.artist] ?? 0) + 1;
    albums.add('${seed.album}\u0000${seed.albumArtist}');
    for (final genre in splitGenres(seed.genre)) {
      genres[genre.toLowerCase()] = (genres[genre.toLowerCase()] ?? 0) + 1;
    }
    if (int.tryParse(seed.year) case final year?) years.add(year);
  }
  final era = years.isEmpty
      ? null
      : years.reduce((a, b) => a + b) / years.length;

  final plays = <String, int>{};
  final skips = <String, int>{};
  for (final r in history) {
    final map = r.countsAsPlay ? plays : skips;
    map[r.songKey] = (map[r.songKey] ?? 0) + 1;
  }

  final scored = <(Song, double)>[];
  for (final song in library) {
    if (exclude.contains(song.id) || isAudiobook(song)) continue;
    var score = 0.0;
    score += 3.0 * (artists[song.artist] ?? 0) / seeds.length;
    if (albums.contains('${song.album}\u0000${song.albumArtist}')) score += 1;
    for (final genre in splitGenres(song.genre)) {
      score += 2.0 * (genres[genre.toLowerCase()] ?? 0) / seeds.length;
    }
    if ((era, int.tryParse(song.year)) case (final era?, final year?)
        when (year - era).abs() <= 5) {
      score += 0.5;
    }
    // Nothing in common: not a candidate at all.
    if (score == 0) continue;
    final played = plays[song.key] ?? 0;
    final skipped = skips[song.key] ?? 0;
    score *= (1 + math.log(1 + played) / 2) / (1 + skipped);
    scored.add((song, score));
  }

  // Weighted draw without replacement.
  final picks = <Song>[];
  while (picks.length < count && scored.isNotEmpty) {
    final total = scored.fold(0.0, (sum, entry) => sum + entry.$2);
    var target = rng.nextDouble() * total;
    var i = 0;
    while (i < scored.length - 1 && target >= scored[i].$2) {
      target -= scored[i].$2;
      i++;
    }
    picks.add(scored.removeAt(i).$1);
  }
  return picks;
}
