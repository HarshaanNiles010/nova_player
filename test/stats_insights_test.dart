import 'package:flutter_test/flutter_test.dart';
import 'package:nova_player/listening_history.dart';
import 'package:nova_player/stats_insights.dart';

PlayRecord play(
  DateTime start, {
  String song = 'a.flac',
  String artist = 'A',
  int listenedMs = 200000,
  int lengthMs = 200000,
  PlaySource? source,
  bool? shuffled,
}) => PlayRecord(
  start: start,
  songId: song,
  fileName: song,
  title: song,
  artist: artist,
  album: 'Album',
  genre: 'Rock',
  listenedMs: listenedMs,
  lengthMs: lengthMs,
  source: source,
  shuffled: shuffled,
);

void main() {
  test('streaks count calendar days, and today may still be missing', () {
    final records = [
      for (final day in [1, 2, 3, 5, 6, 7, 8]) play(DateTime(2026, 3, day, 20)),
    ];
    final result = streaks(records, today: DateTime(2026, 3, 9, 8));
    expect(result.longest, 4);
    expect(result.longestEnd, DateTime(2026, 3, 8));
    expect(result.current, 4); // 5-8 March, today (9th) not over yet
    expect(streaks(records, today: DateTime(2026, 3, 10)).current, 0);
  });

  test('skips: short listens count as skips, completion is averaged', () {
    final records = [
      play(DateTime(2026, 1, 1), song: 'x.mp3', listenedMs: 5000),
      play(DateTime(2026, 1, 2), song: 'x.mp3', listenedMs: 5000),
      play(DateTime(2026, 1, 3), song: 'x.mp3'),
      play(DateTime(2026, 1, 1), song: 'y.mp3'),
    ];
    final skips = skipStats(records);
    expect(skips, hasLength(1)); // y has fewer than 3 starts
    expect(skips.single.skips, 2);
    expect(skips.single.completion, closeTo((0.025 * 2 + 1) / 3, 0.001));
  });

  test('an obsession is the busiest 7 days of one song', () {
    final records = [
      for (var i = 0; i < 12; i++) play(DateTime(2026, 4, 1 + i % 6, i)),
      play(DateTime(2026, 6, 1)),
    ];
    final found = obsessions(records);
    expect(found.single.plays, 12);
    expect(found.single.weekStart, DateTime(2026, 4, 1));
  });

  test('new vs repeat listening and artists found in a period', () {
    final records = [
      play(DateTime(2026, 1, 5), song: 'old.flac', artist: 'Old'),
      play(DateTime(2026, 2, 5), song: 'old.flac', artist: 'Old'),
      play(DateTime(2026, 2, 6), song: 'new.flac', artist: 'New'),
    ];
    final result = discovery(records, since: DateTime(2026, 2));
    expect(result.newMs, 200000);
    expect(result.repeatMs, 200000);
    expect(result.found.single.$1, 'New');
  });

  test('sessions split on breaks over 15 minutes', () {
    final start = DateTime(2026, 5, 1, 10);
    final records = [
      play(start), // ends 10:03:20
      play(start.add(const Duration(minutes: 5))),
      play(start.add(const Duration(hours: 2))),
    ];
    final result = sessions(records);
    expect(result.count, 2);
    expect(result.longestMs, 400000);
    expect(result.longestStart, start);
  });

  test('milestones record when each was passed, and the next goal', () {
    final records = [
      for (var i = 0; i < 120; i++)
        play(DateTime(2026, 1, 1).add(Duration(hours: i)), song: 's$i.flac'),
    ];
    final all = milestones(records);
    final hundred = all.firstWhere(
      (m) => m.label == 'plays' && m.target == 100,
    );
    expect(
      hundred.reached,
      DateTime(2026, 1, 1).add(const Duration(hours: 99)),
    );
    final next = all.firstWhere((m) => m.label == 'plays' && m.reached == null);
    expect((next.target, next.progress), (500, 120));
  });

  test('formats come from file names, CUE tracks included', () {
    final records = [
      play(DateTime(2026, 1, 1), song: 'a.flac'),
      play(DateTime(2026, 1, 1), song: 'b.mp3', listenedMs: 1000),
      play(DateTime(2026, 1, 1), song: 'album.flac#3'),
    ];
    expect(formatTotals(records), [('FLAC', 400000), ('MP3', 1000)]);
  });

  test('sources only count plays that kept one', () {
    final records = [
      play(DateTime(2026, 1, 1), source: PlaySource.playlist, shuffled: true),
      play(DateTime(2026, 1, 1), source: PlaySource.library, shuffled: false),
      play(DateTime(2026, 1, 1)),
    ];
    final result = sourceTotals(records);
    expect(result.totalMs, 400000);
    expect(result.shuffledMs, 200000);
  });

  test('source and shuffle survive a save, and old lines still load', () {
    final record = play(
      DateTime(2026, 1, 1),
      source: PlaySource.smart,
      shuffled: true,
    );
    final loaded = PlayRecord.fromJson(record.toJson());
    expect((loaded.source, loaded.shuffled), (PlaySource.smart, true));
    final old = play(DateTime(2026, 1, 1)).toJson();
    expect(old.containsKey('src'), isFalse);
    expect(PlayRecord.fromJson(old).source, isNull);
  });

  test('CSV quotes commas and quotes', () {
    final csv = historyCsv([
      play(DateTime(2026, 1, 1), artist: 'Crosby, Stills "and" Nash'),
    ]);
    expect(csv, contains('"Crosby, Stills ""and"" Nash"'));
    expect(csv.split('\n').first, startsWith('start,title'));
  });

  test('month to date compares with the same days last month', () {
    final records = [
      play(DateTime(2026, 11, 3)),
      play(DateTime(2026, 11, 20)), // after the 9th: not counted
      play(DateTime(2026, 12, 2)),
      play(DateTime(2026, 12, 8)),
    ];
    final result = monthToDate(records, now: DateTime(2026, 12, 9, 12));
    expect(result, (thisMonth: 400000, lastMonth: 200000));
  });
}
