import 'dart:math' as math;

import 'listening_history.dart';
import 'song.dart';

/// Deeper looks at the play log, for the stats page. All work on records
/// already saved, except [sourceTotals], which only newer plays carry.

DateTime dayOf(DateTime time) => DateTime(time.year, time.month, time.day);

/// Records that started in [since, until); either end may be open.
List<PlayRecord> recordsIn(
  List<PlayRecord> records, {
  DateTime? since,
  DateTime? until,
}) => [
  for (final r in records)
    if ((since == null || !r.start.isBefore(since)) &&
        (until == null || r.start.isBefore(until)))
      r,
];

/// Milliseconds listened on each day.
Map<DateTime, int> msByDay(List<PlayRecord> records) {
  final days = <DateTime, int>{};
  for (final r in records) {
    final day = dayOf(r.start);
    days[day] = (days[day] ?? 0) + r.listenedMs;
  }
  return days;
}

/// Days in a row with at least one counted play. The current streak is still
/// alive when only today is missing, since today isn't over.
({int current, int longest, DateTime? longestEnd}) streaks(
  List<PlayRecord> records, {
  DateTime? today,
}) {
  final days = {
    for (final r in records)
      if (r.countsAsPlay) dayOf(r.start),
  }.toList()..sort();
  var longest = 0, run = 0;
  DateTime? longestEnd, previous;
  for (final day in days) {
    // Calendar days, so a clock change doesn't break a streak.
    run =
        previous != null &&
            DateTime(previous.year, previous.month, previous.day + 1) == day
        ? run + 1
        : 1;
    if (run > longest) {
      longest = run;
      longestEnd = day;
    }
    previous = day;
  }
  final now = dayOf(today ?? DateTime.now());
  final set = days.toSet();
  var cursor = set.contains(now)
      ? now
      : DateTime(now.year, now.month, now.day - 1);
  var current = 0;
  while (set.contains(cursor)) {
    current++;
    cursor = DateTime(cursor.year, cursor.month, cursor.day - 1);
  }
  return (current: current, longest: longest, longestEnd: longestEnd);
}

/// Milliseconds by weekday (0 = Monday) and hour of day.
List<List<int>> weekHourGrid(List<PlayRecord> records) {
  final grid = List.generate(7, (_) => List.filled(24, 0));
  for (final r in records) {
    grid[r.start.weekday - 1][r.start.hour] += r.listenedMs;
  }
  return grid;
}

class SongSkips {
  const SongSkips(this.sample, this.starts, this.skips, this.completion);

  /// A record of the song, for its title, artist and artwork.
  final PlayRecord sample;
  final int starts;

  /// Starts that never counted as a play.
  final int skips;

  /// How much of the song is heard on average, 0 to 1.
  final double completion;

  double get skipRate => skips / starts;
}

/// Songs started at least [minStarts] times, most skipped first.
List<SongSkips> skipStats(List<PlayRecord> records, {int minStarts = 3}) {
  final bySong = <String, List<PlayRecord>>{};
  for (final r in records) {
    (bySong[r.songKey] ??= []).add(r);
  }
  final list = [
    for (final plays in bySong.values)
      if (plays.length >= minStarts)
        SongSkips(
          plays.last,
          plays.length,
          plays.where((r) => !r.countsAsPlay).length,
          plays
                  .map(
                    (r) => r.lengthMs <= 0
                        ? 1.0
                        : math.min(1.0, r.listenedMs / r.lengthMs),
                  )
                  .reduce((a, b) => a + b) /
              plays.length,
        ),
  ];
  return list..sort(
    (a, b) => a.skipRate != b.skipRate
        ? b.skipRate.compareTo(a.skipRate)
        : b.starts.compareTo(a.starts),
  );
}

/// Milliseconds per calendar month for the [months] months up to [now],
/// oldest first.
List<(DateTime month, int ms)> monthlyTotals(
  List<PlayRecord> records, {
  int months = 12,
  DateTime? now,
}) {
  final end = now ?? DateTime.now();
  final starts = [
    for (var i = months - 1; i >= 0; i--) DateTime(end.year, end.month - i),
  ];
  final totals = {for (final m in starts) m: 0};
  for (final r in records) {
    final month = DateTime(r.start.year, r.start.month);
    if (totals[month] case final ms?) totals[month] = ms + r.listenedMs;
  }
  return [for (final m in starts) (m, totals[m]!)];
}

/// This month so far, and last month up to the same day, for a fair
/// comparison early in the month.
({int thisMonth, int lastMonth}) monthToDate(
  List<PlayRecord> records, {
  DateTime? now,
}) {
  final end = now ?? DateTime.now();
  final thisStart = DateTime(end.year, end.month);
  final lastStart = DateTime(end.year, end.month - 1);
  // Same day number last month, capped at that month's length.
  final lastLength = DateTime(end.year, end.month, 0).day;
  final lastEnd = lastStart.add(
    end.difference(thisStart) -
        Duration(days: math.max(0, end.day - lastLength)),
  );
  var thisMonth = 0, lastMonth = 0;
  for (final r in records) {
    if (!r.start.isBefore(thisStart) && !r.start.isAfter(end)) {
      thisMonth += r.listenedMs;
    } else if (!r.start.isBefore(lastStart) && r.start.isBefore(lastEnd)) {
      lastMonth += r.listenedMs;
    }
  }
  return (thisMonth: thisMonth, lastMonth: lastMonth);
}

/// First-time listening vs old favourites in [since, until), and the artists
/// first heard then, biggest first.
({int newMs, int repeatMs, List<(String artist, DateTime first, int ms)> found})
discovery(List<PlayRecord> all, {DateTime? since, DateTime? until}) {
  final firstSong = <String, DateTime>{};
  final firstArtist = <String, DateTime>{};
  for (final r in all) {
    if (!r.countsAsPlay) continue;
    if (firstSong[r.songKey] case final t
        when t == null || r.start.isBefore(t)) {
      firstSong[r.songKey] = r.start;
    }
    if (firstArtist[r.artist] case final t
        when t == null || r.start.isBefore(t)) {
      firstArtist[r.artist] = r.start;
    }
  }
  bool inRange(DateTime t) =>
      (since == null || !t.isBefore(since)) &&
      (until == null || t.isBefore(until));
  var newMs = 0, repeatMs = 0;
  final artistMs = <String, int>{};
  for (final r in recordsIn(all, since: since, until: until)) {
    final first = firstSong[r.songKey];
    // A song is new for the whole period it was first heard in.
    if (first != null && inRange(first)) {
      newMs += r.listenedMs;
    } else {
      repeatMs += r.listenedMs;
    }
    if (firstArtist[r.artist] case final t? when inRange(t)) {
      artistMs[r.artist] = (artistMs[r.artist] ?? 0) + r.listenedMs;
    }
  }
  final found = [
    for (final MapEntry(:key, :value) in artistMs.entries)
      (key, firstArtist[key]!, value),
  ]..sort((a, b) => b.$3.compareTo(a.$3));
  return (newMs: newMs, repeatMs: repeatMs, found: found);
}

class Obsession {
  const Obsession(this.sample, this.plays, this.weekStart);

  final PlayRecord sample;
  final int plays;
  final DateTime weekStart;
}

/// Songs played at least [minPlays] times within some 7 days, most first.
List<Obsession> obsessions(List<PlayRecord> records, {int minPlays = 10}) {
  final bySong = <String, List<PlayRecord>>{};
  for (final r in records) {
    if (r.countsAsPlay) (bySong[r.songKey] ??= []).add(r);
  }
  final found = <Obsession>[];
  for (final plays in bySong.values) {
    if (plays.length < minPlays) continue;
    plays.sort((a, b) => a.start.compareTo(b.start));
    var best = 0, bestStart = 0, left = 0;
    for (var right = 0; right < plays.length; right++) {
      while (plays[right].start.difference(plays[left].start).inDays >= 7) {
        left++;
      }
      if (right - left + 1 > best) {
        best = right - left + 1;
        bestStart = left;
      }
    }
    if (best >= minPlays) {
      found.add(
        Obsession(plays[bestStart], best, dayOf(plays[bestStart].start)),
      );
    }
  }
  return found..sort((a, b) => b.plays.compareTo(a.plays));
}

class Milestone {
  const Milestone(this.label, this.target, this.reached, this.progress);

  final String label;
  final int target;

  /// When it was passed; null when not yet.
  final DateTime? reached;

  /// The count so far, for one not yet reached.
  final int progress;
}

const _playGoals = [100, 500, 1000, 2500, 5000, 10000, 25000, 50000, 100000];
const _hourGoals = [10, 50, 100, 250, 500, 1000, 2500, 5000, 10000];
const _songGoals = [100, 250, 500, 1000, 2500, 5000, 10000];

/// Lifetime milestones for plays, hours and different songs: every one
/// passed, and the next of each kind.
List<Milestone> milestones(List<PlayRecord> records) {
  final sorted = [...records]..sort((a, b) => a.start.compareTo(b.start));
  final reached = <Milestone>[];
  var plays = 0, ms = 0;
  final songs = <String>{};
  var nextPlay = 0, nextHour = 0, nextSong = 0;
  for (final r in sorted) {
    ms += r.listenedMs;
    if (r.countsAsPlay) {
      plays++;
      songs.add(r.songKey);
    }
    while (nextPlay < _playGoals.length && plays >= _playGoals[nextPlay]) {
      reached.add(Milestone('plays', _playGoals[nextPlay++], r.start, plays));
    }
    while (nextHour < _hourGoals.length &&
        ms >= _hourGoals[nextHour] * 3600000) {
      reached.add(Milestone('hours', _hourGoals[nextHour++], r.start, ms));
    }
    while (nextSong < _songGoals.length &&
        songs.length >= _songGoals[nextSong]) {
      reached.add(Milestone('songs', _songGoals[nextSong++], r.start, 0));
    }
  }
  return [
    ...reached,
    if (nextPlay < _playGoals.length)
      Milestone('plays', _playGoals[nextPlay], null, plays),
    if (nextHour < _hourGoals.length)
      Milestone('hours', _hourGoals[nextHour], null, ms ~/ 3600000),
    if (nextSong < _songGoals.length)
      Milestone('songs', _songGoals[nextSong], null, songs.length),
  ];
}

/// Listening split into sessions: a break of over [gap] starts a new one.
({int count, int averageMs, int longestMs, DateTime? longestStart}) sessions(
  List<PlayRecord> records, {
  Duration gap = const Duration(minutes: 15),
}) {
  final sorted = [...records]..sort((a, b) => a.start.compareTo(b.start));
  var count = 0, totalMs = 0, longestMs = 0, currentMs = 0;
  DateTime? longestStart, currentStart, lastEnd;
  void close() {
    if (currentStart == null) return;
    count++;
    totalMs += currentMs;
    if (currentMs > longestMs) {
      longestMs = currentMs;
      longestStart = currentStart;
    }
  }

  for (final r in sorted) {
    if (lastEnd == null || r.start.difference(lastEnd) > gap) {
      close();
      currentStart = r.start;
      currentMs = 0;
    }
    currentMs += r.listenedMs;
    final end = r.start.add(Duration(milliseconds: r.listenedMs));
    if (lastEnd == null || end.isAfter(lastEnd)) lastEnd = end;
  }
  close();
  return (
    count: count,
    averageMs: count == 0 ? 0 : totalMs ~/ count,
    longestMs: longestMs,
    longestStart: longestStart,
  );
}

const losslessExtensions = {'FLAC', 'WAV', 'ALAC', 'AIFF', 'AIF', 'APE', 'WV'};

/// Milliseconds per file format, biggest first.
List<(String format, int ms)> formatTotals(List<PlayRecord> records) {
  final totals = <String, int>{};
  for (final r in records) {
    final format = r.format.isEmpty ? 'Other' : r.format;
    totals[format] = (totals[format] ?? 0) + r.listenedMs;
  }
  return [for (final MapEntry(:key, :value) in totals.entries) (key, value)]
    ..sort((a, b) => b.$2.compareTo(a.$2));
}

/// Milliseconds per [PlaySource], biggest first, and how much was shuffled;
/// only plays logged since sources were kept count.
({List<(PlaySource source, int ms)> bySource, int shuffledMs, int totalMs})
sourceTotals(List<PlayRecord> records) {
  final totals = <PlaySource, int>{};
  var shuffledMs = 0, totalMs = 0;
  for (final r in records) {
    final source = r.source;
    if (source == null) continue;
    totals[source] = (totals[source] ?? 0) + r.listenedMs;
    totalMs += r.listenedMs;
    if (r.shuffled ?? false) shuffledMs += r.listenedMs;
  }
  return (
    bySource: [
      for (final MapEntry(:key, :value) in totals.entries) (key, value),
    ]..sort((a, b) => b.$2.compareTo(a.$2)),
    shuffledMs: shuffledMs,
    totalMs: totalMs,
  );
}

class ArtistStats {
  const ArtistStats({
    required this.ms,
    required this.plays,
    required this.first,
    required this.last,
    required this.topSongs,
    required this.songsHeard,
    required this.songsInLibrary,
  });

  final int ms;
  final int plays;
  final DateTime? first;
  final DateTime? last;

  /// Song records and their play counts, most played first.
  final List<(PlayRecord sample, int plays)> topSongs;
  final int songsHeard;
  final int songsInLibrary;
}

/// Lifetime stats for one artist; [library] gives how much of them you own.
ArtistStats artistStats(
  List<PlayRecord> records,
  String artist,
  List<Song> library,
) {
  final mine = [
    for (final r in records)
      if (r.artist == artist) r,
  ];
  final plays = <String, (PlayRecord, int)>{};
  var ms = 0, count = 0;
  DateTime? first, last;
  for (final r in mine) {
    ms += r.listenedMs;
    if (!r.countsAsPlay) continue;
    count++;
    final (_, n) = plays[r.songKey] ?? (r, 0);
    plays[r.songKey] = (r, n + 1);
    if (first == null || r.start.isBefore(first)) first = r.start;
    if (last == null || r.start.isAfter(last)) last = r.start;
  }
  final owned = {
    for (final song in library)
      if (song.artist == artist) song.key,
  };
  return ArtistStats(
    ms: ms,
    plays: count,
    first: first,
    last: last,
    topSongs: plays.values.toList()..sort((a, b) => b.$2.compareTo(a.$2)),
    songsHeard: plays.keys.where(owned.contains).length,
    songsInLibrary: owned.length,
  );
}

/// The log as CSV, one row per listen, for a spreadsheet.
String historyCsv(List<PlayRecord> records) {
  String cell(Object? value) {
    final text = '${value ?? ''}';
    return text.contains(RegExp(r'[",\n\r]'))
        ? '"${text.replaceAll('"', '""')}"'
        : text;
  }

  final rows = [
    'start,title,artist,album,genre,format,listened_seconds,length_seconds,'
        'counted_as_play,source,shuffled',
    for (final r in records)
      [
        r.start.toIso8601String(),
        r.title,
        r.artist,
        r.album,
        r.genre,
        r.format,
        (r.listenedMs / 1000).toStringAsFixed(1),
        (r.lengthMs / 1000).toStringAsFixed(1),
        r.countsAsPlay,
        r.source?.label,
        r.shuffled,
      ].map(cell).join(','),
  ];
  return '${rows.join('\n')}\n';
}
