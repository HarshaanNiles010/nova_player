import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'listening_history.dart';
import 'listening_stats.dart';
import 'music_home_page.dart';
import 'music_library.dart';
import 'player_controller.dart';
import 'song.dart';
import 'stats_insights.dart';

enum _Period { month, year, all, custom }

extension on _Period {
  String get label => switch (this) {
    _Period.month => 'This month',
    _Period.year => 'This year',
    _Period.all => 'All time',
    _Period.custom => 'In these dates',
  };

  String get short => switch (this) {
    _Period.month => 'Month',
    _Period.year => 'Year',
    _Period.all => 'All',
    _Period.custom => 'Dates',
  };

  DateTime? get since {
    final now = DateTime.now();
    return switch (this) {
      _Period.month => DateTime(now.year, now.month),
      _Period.year => DateTime(now.year),
      _Period.all || _Period.custom => null,
    };
  }
}

/// Wrapped-style listening stats from the play log.
class StatsPage extends StatefulWidget {
  const StatsPage({super.key, required this.player, required this.library});

  final PlayerController player;
  final List<Song> library;

  @override
  State<StatsPage> createState() => _StatsPageState();
}

class _StatsPageState extends State<StatsPage> {
  late Future<List<PlayRecord>> _records = _load();
  var _period = _Period.year;
  DateTimeRange? _range;

  DateTime? get _since =>
      _period == _Period.custom ? _range?.start : _period.since;

  /// The day after the range's last day, so that day counts in full.
  DateTime? get _until => _period == _Period.custom && _range != null
      ? DateTime(_range!.end.year, _range!.end.month, _range!.end.day + 1)
      : null;

  Future<void> _pickRange(List<PlayRecord> records) async {
    final now = DateTime.now();
    final first = records.isEmpty
        ? DateTime(now.year)
        : records.map((r) => r.start).reduce((a, b) => a.isBefore(b) ? a : b);
    final range = await showDateRangePicker(
      context: context,
      firstDate: DateTime(first.year, first.month, first.day),
      lastDate: now,
      initialDateRange: _range,
    );
    if (range != null) {
      setState(() {
        _range = range;
        _period = _Period.custom;
      });
    }
  }

  Future<void> _exportCsv() async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final csv = historyCsv(await _records);
      final day = DateTime.now().toIso8601String().substring(0, 10);
      final saved = await MusicLibrary().saveTextFile(
        'nova-history-$day.csv',
        'text/csv',
        csv,
      );
      if (saved) {
        messenger.showSnackBar(
          const SnackBar(content: Text('History saved as CSV')),
        );
      }
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(content: Text('The CSV could not be saved.')),
      );
    }
  }

  void _openArtist(String artist) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => ArtistStatsPage(
        artist: artist,
        player: widget.player,
        library: widget.library,
      ),
    ),
  );

  Future<List<PlayRecord>> _load() async => [
    ...await ListeningHistory.instance.load(),
    ?widget.player.currentListen,
  ];

  Song? _songFor(PlayRecord record) {
    for (final song in widget.library) {
      if (song.id == record.songId ||
          (record.fileName.isNotEmpty && song.key == record.fileName)) {
        return song;
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'YOUR STATS',
          style: TextStyle(fontSize: 14, letterSpacing: 2.4),
        ),
        actions: [
          IconButton(
            tooltip: 'Year in review',
            onPressed: () async {
              final records = await _records;
              if (!context.mounted) return;
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) =>
                      RecapPage(records: records, songFor: _songFor),
                ),
              );
            },
            icon: const Icon(Icons.auto_awesome_rounded),
          ),
          IconButton(
            tooltip: 'Export history as CSV',
            onPressed: _exportCsv,
            icon: const Icon(Icons.table_view_rounded),
          ),
        ],
      ),
      body: FutureBuilder<List<PlayRecord>>(
        future: _records,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return const Center(child: Text('Could not read your history.'));
          }
          final records = snapshot.data;
          if (records == null) {
            return const Center(child: CircularProgressIndicator());
          }
          final stats = computeStats(records, since: _since, until: _until);
          return RefreshIndicator(
            onRefresh: () async {
              setState(() => _records = _load());
              await _records;
            },
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
              children: [
                SegmentedButton<_Period>(
                  segments: [
                    for (final period in _Period.values)
                      ButtonSegment(value: period, label: Text(period.short)),
                  ],
                  selected: {_period},
                  showSelectedIcon: false,
                  onSelectionChanged: (value) => value.first == _Period.custom
                      ? _pickRange(records)
                      : setState(() => _period = value.first),
                ),
                if (_period == _Period.custom && _range != null)
                  TextButton.icon(
                    onPressed: () => _pickRange(records),
                    icon: const Icon(Icons.date_range_rounded),
                    label: Text(
                      '${MaterialLocalizations.of(context).formatMediumDate(_range!.start)}'
                      ' – ${MaterialLocalizations.of(context).formatMediumDate(_range!.end)}',
                    ),
                  ),
                const SizedBox(height: 20),
                if (stats.isEmpty)
                  _EmptyStats(period: _period)
                else
                  ..._cards(context, stats),
                ..._insights(context, records),
              ],
            ),
          );
        },
      ),
    );
  }

  /// Sections beyond the top lists. Streaks, the calendar and milestones
  /// cover all time; the rest follow the chosen period.
  List<Widget> _insights(BuildContext context, List<PlayRecord> all) {
    final colors = Theme.of(context).colorScheme;
    final dates = MaterialLocalizations.of(context);
    final inRange = recordsIn(all, since: _since, until: _until);
    final streak = streaks(all);
    final days = msByDay(all);
    final months = monthlyTotals(all);
    final found = discovery(all, since: _since, until: _until);
    final repeats = obsessions(inRange).take(3).toList();
    final skips = skipStats(inRange).where((s) => s.skips > 0).take(5);
    final split = sessions(inRange);
    final formats = formatTotals(inRange);
    final sources = sourceTotals(inRange);
    final goals = milestones(all);
    final inRangeMs = inRange.fold(0, (sum, r) => sum + r.listenedMs);
    final losslessMs = [
      for (final (format, ms) in formats)
        if (losslessExtensions.contains(format)) ms,
    ].fold(0, (a, b) => a + b);
    String percent(int part, int whole) =>
        whole == 0 ? '0%' : '${(part * 100 / whole).round()}%';

    return [
      const _SectionTitle('STREAKS'),
      Row(
        children: [
          _SmallStat(label: 'DAYS IN A ROW NOW', value: '${streak.current}'),
          const SizedBox(width: 12),
          _SmallStat(label: 'LONGEST STREAK', value: '${streak.longest}'),
        ],
      ),
      if (streak.longestEnd case final end? when streak.longest > 1)
        _Note('Your longest run ended on ${dates.formatMediumDate(end)}.'),
      const _SectionTitle('LISTENING CALENDAR'),
      _Calendar(days: days, onDay: (day) => _showDay(context, all, day)),
      const _Note('Tap a day to see what you played.'),
      if (inRangeMs > 0) ...[
        const _SectionTitle('WHEN YOU LISTEN'),
        _Heatmap(grid: weekHourGrid(inRange)),
      ],
      const _SectionTitle('MONTH BY MONTH'),
      _MonthBars(months: months),
      if (monthToDate(all) case (:final thisMonth, :final lastMonth)
          when lastMonth > 0)
        _Note(_trend(thisMonth, lastMonth)),
      if (found.newMs + found.repeatMs > 0) ...[
        const _SectionTitle('NEW VS FAVOURITES'),
        _SplitBar(
          parts: [
            ('New to you', found.newMs, colors.primary),
            ('Heard before', found.repeatMs, colors.secondary),
          ],
        ),
        for (final (artist, first, ms) in found.found.take(5))
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 4),
            leading: const Icon(Icons.explore_rounded),
            title: Text(artist, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text('Found on ${dates.formatMediumDate(first)}'),
            trailing: Text('${_minutes(ms)} min'),
            onTap: () => _openArtist(artist),
          ),
      ],
      if (repeats.isNotEmpty) ...[
        const _SectionTitle('ON REPEAT'),
        for (final (i, o) in repeats.indexed)
          _RankRow(
            rank: i + 1,
            song: _songFor(o.sample),
            title: o.sample.title,
            subtitle: 'Week of ${dates.formatMediumDate(o.weekStart)}',
            trailing: '${o.plays} plays in 7 days',
          ),
      ],
      if (skips.isNotEmpty) ...[
        const _SectionTitle('MOST SKIPPED'),
        for (final (i, skip) in skips.indexed)
          _RankRow(
            rank: i + 1,
            song: _songFor(skip.sample),
            title: skip.sample.title,
            subtitle:
                '${skip.sample.artist} · you hear '
                '${(skip.completion * 100).round()}% of it',
            trailing: '${skip.skips} of ${skip.starts} skipped',
          ),
      ],
      if (split.count > 0) ...[
        const _SectionTitle('SESSIONS'),
        Row(
          children: [
            _SmallStat(label: 'SESSIONS', value: _thousands(split.count)),
            const SizedBox(width: 12),
            _SmallStat(
              label: 'AVERAGE',
              value: '${_minutes(split.averageMs)} min',
            ),
            const SizedBox(width: 12),
            _SmallStat(label: 'LONGEST', value: _duration(split.longestMs)),
          ],
        ),
        if (split.longestStart case final start?)
          _Note(
            'Your longest session started ${dates.formatMediumDate(start)} '
            'at ${TimeOfDay.fromDateTime(start).format(context)}. A break of '
            'over 15 minutes starts a new session.',
          ),
      ],
      if (formats.isNotEmpty) ...[
        const _SectionTitle('SOUND QUALITY'),
        _SplitBar(
          parts: [
            for (final (i, (format, ms)) in formats.take(4).indexed)
              (format, ms, _seriesColor(colors, i)),
          ],
        ),
        _Note(
          '${percent(losslessMs, inRangeMs)} of your listening was in a '
          'lossless format. Use Audio spectrum on a song to check whether a '
          'FLAC is truly lossless.',
        ),
      ],
      const _SectionTitle('HOW YOU LISTEN'),
      if (sources.totalMs == 0)
        const _Note(
          'Nova keeps where each song was started from now on, so this '
          'fills in as you listen.',
        )
      else ...[
        _SplitBar(
          parts: [
            for (final (i, (source, ms)) in sources.bySource.indexed)
              (source.label, ms, _seriesColor(colors, i)),
          ],
        ),
        _Note(
          '${percent(sources.shuffledMs, sources.totalMs)} on shuffle. '
          'Counts plays since this was added.',
        ),
      ],
      const _SectionTitle('MILESTONES'),
      for (final goal in goals.where((g) => g.reached == null))
        _GoalRow(goal: goal),
      for (final goal in goals.reversed.where((g) => g.reached != null).take(4))
        ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 4),
          leading: Icon(Icons.emoji_events_rounded, color: colors.primary),
          title: Text('${_thousands(goal.target)} ${goal.label}'),
          trailing: Text(dates.formatMediumDate(goal.reached!)),
        ),
    ];
  }

  void _showDay(BuildContext context, List<PlayRecord> all, DateTime day) {
    final played = [
      for (final r in all)
        if (dayOf(r.start) == day && r.listenedMs >= 1000) r,
    ]..sort((a, b) => a.start.compareTo(b.start));
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheet) => SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.6,
        child: Column(
          children: [
            Text(
              '${MaterialLocalizations.of(context).formatFullDate(day)} · '
              '${_minutes(played.fold(0, (sum, r) => sum + r.listenedMs))} min',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            Expanded(
              child: played.isEmpty
                  ? const Center(child: Text('No music that day.'))
                  : ListView(
                      children: [
                        for (final r in played)
                          ListTile(
                            leading: Text(
                              TimeOfDay.fromDateTime(r.start).format(context),
                            ),
                            title: Text(
                              r.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(
                              r.artist,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            trailing: r.countsAsPlay
                                ? null
                                : const Text('skipped'),
                          ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _cards(BuildContext context, ListeningStats stats) {
    final colors = Theme.of(context).colorScheme;
    final minutes = (stats.totalMs / 60000).round();
    final topGenre = stats.topGenres.firstOrNull;
    return [
      _HeroCard(
        background: colors.primary,
        foreground: colors.onPrimary,
        label: 'MINUTES LISTENED',
        value: _minutes(stats.totalMs),
        detail: minutes >= 120
            ? 'That\'s ${_thousands(minutes ~/ 60)} hours across '
                  '${stats.daysListened} ${stats.daysListened == 1 ? 'day' : 'days'}.'
            : 'Across ${stats.daysListened} '
                  '${stats.daysListened == 1 ? 'day' : 'days'}.',
      ),
      const SizedBox(height: 12),
      Row(
        children: [
          _SmallStat(label: 'PLAYS', value: _thousands(stats.plays)),
          const SizedBox(width: 12),
          _SmallStat(label: 'SONGS', value: _thousands(stats.uniqueSongs)),
          const SizedBox(width: 12),
          _SmallStat(label: 'ARTISTS', value: _thousands(stats.uniqueArtists)),
        ],
      ),
      if (topGenre != null) ...[
        const SizedBox(height: 12),
        _HeroCard(
          background: colors.secondary,
          foreground: colors.onSecondary,
          label: 'TOP GENRE',
          value: topGenre.label,
          detail: '${_minutes(topGenre.ms)} minutes of it.',
        ),
      ],
      if (stats.topSongs.isNotEmpty) ...[
        const _SectionTitle('TOP SONGS'),
        for (final (i, entry) in stats.topSongs.indexed)
          _RankRow(
            rank: i + 1,
            song: _songFor(entry.sample),
            title: entry.label,
            subtitle: entry.detail,
            trailing: '${entry.plays} ${entry.plays == 1 ? 'play' : 'plays'}',
          ),
      ],
      if (stats.topArtists.isNotEmpty) ...[
        const _SectionTitle('TOP ARTISTS'),
        for (final (i, entry) in stats.topArtists.indexed)
          _RankRow(
            rank: i + 1,
            song: _songFor(entry.sample),
            title: entry.label,
            trailing: '${_minutes(entry.ms)} min',
            onTap: () => _openArtist(entry.label),
          ),
      ],
      if (stats.topAlbums.isNotEmpty) ...[
        const _SectionTitle('TOP ALBUMS'),
        for (final (i, entry) in stats.topAlbums.indexed)
          _RankRow(
            rank: i + 1,
            song: _songFor(entry.sample),
            title: entry.label,
            subtitle: entry.detail,
            trailing: '${_minutes(entry.ms)} min',
          ),
      ],
      if (stats.topGenres.length > 1) ...[
        const _SectionTitle('TOP GENRES'),
        for (final (i, entry) in stats.topGenres.indexed)
          _RankRow(
            rank: i + 1,
            title: entry.label,
            trailing: '${_minutes(entry.ms)} min',
          ),
      ],
      const SizedBox(height: 12),
      if (stats.peakHour case final hour?)
        _HeroCard(
          background: colors.surfaceContainerHigh,
          foreground: colors.onSurface,
          label: 'PEAK LISTENING HOUR',
          value: _hourLabel(hour),
          detail: _hourMood(hour),
        ),
      if (stats.topDay case final day?) ...[
        const SizedBox(height: 12),
        _HeroCard(
          background: colors.surfaceContainerHigh,
          foreground: colors.onSurface,
          label: 'BIGGEST DAY',
          value: MaterialLocalizations.of(context).formatMediumDate(day),
          detail: '${_minutes(stats.topDayMs)} minutes of music.',
        ),
      ],
    ];
  }
}

String _thousands(int value) => value.toString().replaceAllMapped(
  RegExp(r'\B(?=(\d{3})+(?!\d))'),
  (_) => ',',
);

/// Whole minutes, with "<1" so a short listen doesn't read as nothing.
String _minutes(int ms) =>
    ms > 0 && ms < 60000 ? '<1' : _thousands((ms / 60000).round());

String _hourLabel(int hour) {
  final h = hour % 12 == 0 ? 12 : hour % 12;
  return '$h ${hour < 12 ? 'AM' : 'PM'}';
}

String _hourMood(int hour) => switch (hour) {
  >= 5 && < 9 => 'Early bird. Music with your morning.',
  >= 9 && < 17 => 'Daytime listener. Music keeps you going.',
  >= 17 && < 22 => 'Evening wind-down is your time.',
  _ => 'Night owl. The best songs come out after dark.',
};

/// A year of listening as a row of swipeable slides, ending in a shareable card.
class RecapPage extends StatefulWidget {
  const RecapPage({super.key, required this.records, required this.songFor});

  final List<PlayRecord> records;
  final Song? Function(PlayRecord record) songFor;

  @override
  State<RecapPage> createState() => _RecapPageState();
}

class _RecapPageState extends State<RecapPage> {
  late final _years = recapYears(widget.records);
  late int? _year = _years.firstOrNull;
  final _cardKey = GlobalKey();
  int _page = 0;

  Future<void> _share() async {
    try {
      final card =
          _cardKey.currentContext!.findRenderObject() as RenderRepaintBoundary;
      final image = await card.toImage(pixelRatio: 3);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      await MusicLibrary().shareImage(png!.buffer.asUint8List());
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not share the card.')),
      );
    }
  }

  List<Widget> _slides(BuildContext context, ListeningStats stats, int year) {
    final colors = Theme.of(context).colorScheme;
    final hours = stats.totalMs ~/ 3600000;
    Widget ranked(
      String label,
      List<StatEntry> entries,
      Color background,
      Color foreground,
      String Function(StatEntry entry) detail,
    ) => _RecapSlide(
      background: background,
      foreground: foreground,
      label: label,
      value: entries.first.label,
      detail: detail(entries.first),
      song: widget.songFor(entries.first.sample),
      runnersUp: [for (final entry in entries.skip(1)) entry.label],
    );

    final so = year == DateTime.now().year ? ' SO FAR' : '';
    return [
      _RecapSlide(
        background: colors.primary,
        foreground: colors.onPrimary,
        label: 'YOUR $year$so',
        value: '${_minutes(stats.totalMs)} minutes',
        detail: hours >= 2
            ? 'That\'s ${_thousands(hours)} hours of music, over '
                  '${stats.daysListened} days.'
            : 'Over ${stats.daysListened} '
                  '${stats.daysListened == 1 ? 'day' : 'days'}.',
      ),
      if (stats.topSongs.isNotEmpty)
        ranked(
          'SONG OF THE YEAR',
          stats.topSongs,
          colors.surfaceContainerHigh,
          colors.onSurface,
          (e) =>
              '${e.detail}. ${_thousands(e.plays)} '
              '${e.plays == 1 ? 'play' : 'plays'}.',
        ),
      if (stats.topArtists.isNotEmpty)
        ranked(
          'ARTIST OF THE YEAR',
          stats.topArtists,
          colors.secondary,
          colors.onSecondary,
          (e) => '${_minutes(e.ms)} minutes together.',
        ),
      if (stats.topAlbums.isNotEmpty)
        ranked(
          'ALBUM OF THE YEAR',
          stats.topAlbums,
          colors.surfaceContainerHigh,
          colors.onSurface,
          (e) => '${e.detail}. ${_minutes(e.ms)} minutes.',
        ),
      if (stats.topGenres.isNotEmpty)
        _RecapSlide(
          background: colors.primary,
          foreground: colors.onPrimary,
          label: 'YOUR SOUND',
          value: stats.topGenres.first.label,
          detail: '${_minutes(stats.topGenres.first.ms)} minutes of it.',
          runnersUp: [for (final e in stats.topGenres.skip(1)) e.label],
        ),
      if (stats.peakHour case final hour?)
        _RecapSlide(
          background: colors.secondary,
          foreground: colors.onSecondary,
          label: 'YOUR HOUR',
          value: _hourLabel(hour),
          detail:
              '${_hourMood(hour)}'
              '${stats.topDay == null ? '' : ' Biggest day: ${MaterialLocalizations.of(context).formatMediumDate(stats.topDay!)}, ${_minutes(stats.topDayMs)} minutes.'}',
        ),
      _recapCard(context, stats, year),
    ];
  }

  Widget _recapCard(BuildContext context, ListeningStats stats, int year) {
    final colors = Theme.of(context).colorScheme;
    Widget row(String label, String? value) => value == null
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    color: colors.onSurfaceVariant,
                    fontSize: 11,
                    letterSpacing: 1.6,
                  ),
                ),
                Text(
                  value,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: colors.onSurface,
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          );
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            RepaintBoundary(
              key: _cardKey,
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(24),
                color: colors.surfaceContainerHigh,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'MY $year IN MUSIC',
                      style: TextStyle(
                        color: colors.primary,
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 2.4,
                      ),
                    ),
                    const SizedBox(height: 20),
                    row('MINUTES', _minutes(stats.totalMs)),
                    row('SONG', stats.topSongs.firstOrNull?.label),
                    row('ARTIST', stats.topArtists.firstOrNull?.label),
                    row('ALBUM', stats.topAlbums.firstOrNull?.label),
                    row('GENRE', stats.topGenres.firstOrNull?.label),
                    Text(
                      'NOVA PLAYER',
                      style: TextStyle(
                        color: colors.onSurfaceVariant,
                        fontSize: 10,
                        letterSpacing: 2.4,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (Theme.of(context).platform == TargetPlatform.android) ...[
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _share,
                icon: const Icon(Icons.ios_share_rounded),
                label: const Text('Share'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final year = _year;
    final slides = year == null
        ? const <Widget>[]
        : _slides(
            context,
            computeStats(
              widget.records,
              since: DateTime(year),
              until: DateTime(year + 1),
            ),
            year,
          );
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'YEAR IN REVIEW',
          style: TextStyle(fontSize: 14, letterSpacing: 2.4),
        ),
        actions: [
          if (_years.length > 1)
            PopupMenuButton<int>(
              tooltip: 'Choose a year',
              initialValue: year,
              onSelected: (value) => setState(() {
                _year = value;
                _page = 0;
              }),
              itemBuilder: (context) => [
                for (final value in _years)
                  CheckedPopupMenuItem(
                    value: value,
                    checked: value == year,
                    child: Text('$value'),
                  ),
              ],
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text('$year'),
              ),
            ),
        ],
      ),
      body: year == null
          ? const Center(child: Text('Listen to some music and come back.'))
          : Column(
              children: [
                Expanded(
                  child: PageView(
                    // A new year starts again from its first slide.
                    key: ValueKey(year),
                    onPageChanged: (page) => setState(() => _page = page),
                    children: slides,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 8, bottom: 16),
                  child: SafeArea(
                    top: false,
                    child: Text(
                      '${_page + 1} of ${slides.length}, swipe to continue',
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}

class _RecapSlide extends StatelessWidget {
  const _RecapSlide({
    required this.background,
    required this.foreground,
    required this.label,
    required this.value,
    required this.detail,
    this.song,
    this.runnersUp = const [],
  });

  final Color background;
  final Color foreground;
  final String label;
  final String value;
  final String detail;
  final Song? song;
  final List<String> runnersUp;

  @override
  Widget build(BuildContext context) {
    final song = this.song;
    return Container(
      margin: const EdgeInsets.all(16),
      padding: const EdgeInsets.all(28),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(24),
      ),
      alignment: Alignment.centerLeft,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: TextStyle(
                color: foreground.withValues(alpha: 0.8),
                fontSize: 13,
                fontWeight: FontWeight.w800,
                letterSpacing: 2,
              ),
            ),
            const SizedBox(height: 24),
            if (song != null) ...[
              NovaArtwork(song: song, size: 220),
              const SizedBox(height: 24),
            ],
            Text(
              value,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.displaySmall
                  ?.copyWith(color: foreground, fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 12),
            Text(detail, style: TextStyle(color: foreground, fontSize: 16)),
            if (runnersUp.isNotEmpty) ...[
              const SizedBox(height: 24),
              for (final (i, name) in runnersUp.indexed)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(
                    '${i + 2}. $name',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: foreground.withValues(alpha: 0.8)),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _EmptyStats extends StatelessWidget {
  const _EmptyStats({required this.period});

  final _Period period;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 80),
      child: Column(
        children: [
          Icon(
            Icons.insights_rounded,
            size: 56,
            color: Theme.of(context).colorScheme.primary,
          ),
          const SizedBox(height: 16),
          Text(
            'Nothing yet ${period == _Period.all ? '' : period.label.toLowerCase()}',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          const Text(
            'Play some music. Your stats build up as you listen.',
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}

class _HeroCard extends StatelessWidget {
  const _HeroCard({
    required this.background,
    required this.foreground,
    required this.label,
    required this.value,
    required this.detail,
  });

  final Color background;
  final Color foreground;
  final String label;
  final String value;
  final String detail;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              color: foreground.withValues(alpha: 0.8),
              fontSize: 12,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.6,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            value,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.displaySmall
                ?.copyWith(color: foreground, fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 8),
          Text(detail, style: TextStyle(color: foreground)),
        ],
      ),
    );
  }
}

class _SmallStat extends StatelessWidget {
  const _SmallStat({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                value,
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              label,
              style: theme.textTheme.labelSmall?.copyWith(letterSpacing: 1.2),
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 28, 4, 8),
      child: Text(
        text,
        style: theme.textTheme.labelLarge?.copyWith(
          color: theme.colorScheme.primary,
          fontWeight: FontWeight.w900,
          letterSpacing: 1.6,
        ),
      ),
    );
  }
}

class _RankRow extends StatelessWidget {
  const _RankRow({
    required this.rank,
    required this.title,
    required this.trailing,
    this.subtitle = '',
    this.song,
    this.onTap,
  });

  final VoidCallback? onTap;
  final int rank;
  final String title;
  final String subtitle;
  final String trailing;
  final Song? song;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListTile(
      onTap: onTap,
      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
      leading: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 28,
            child: Text(
              '$rank',
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w900,
                color: theme.colorScheme.primary,
              ),
            ),
          ),
          if (song case final song?) ...[
            const SizedBox(width: 6),
            NovaArtwork(song: song, size: 44),
          ],
        ],
      ),
      title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: subtitle.isEmpty
          ? null
          : Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: Text(trailing, style: theme.textTheme.labelMedium),
    );
  }
}

String _duration(int ms) {
  final minutes = ms ~/ 60000;
  return minutes < 60 ? '$minutes min' : '${minutes ~/ 60} h ${minutes % 60} m';
}

String _trend(int now, int before) {
  final change = ((now - before) * 100 / before).round();
  return change == 0
      ? 'The same as this point last month.'
      : change > 0
      ? '$change% more than by this day last month.'
      : '${-change}% less than by this day last month.';
}

/// Distinct colors for the parts of a bar.
Color _seriesColor(ColorScheme colors, int i) => [
  colors.primary,
  colors.secondary,
  colors.tertiary,
  colors.outline,
  colors.primaryContainer,
][i % 5];

class _Note extends StatelessWidget {
  const _Note(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
    child: Text(
      text,
      style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
    ),
  );
}

/// One square per day for the last year, darker for more listening, like
/// GitHub's contribution graph. Scrolls, newest weeks on the right.
class _Calendar extends StatelessWidget {
  const _Calendar({required this.days, required this.onDay});

  final Map<DateTime, int> days;
  final ValueChanged<DateTime> onDay;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final today = dayOf(DateTime.now());
    // Columns are weeks starting on Monday; the last one holds today.
    final lastMonday = DateTime(
      today.year,
      today.month,
      today.day - (today.weekday - 1),
    );
    const weeks = 53;
    final busiest = days.values.fold(1, (a, b) => a > b ? a : b);
    return SizedBox(
      height: 7 * 16.0,
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        reverse: true,
        itemCount: weeks,
        itemBuilder: (context, back) {
          final monday = DateTime(
            lastMonday.year,
            lastMonday.month,
            lastMonday.day - 7 * back,
          );
          return Column(
            children: [
              for (var d = 0; d < 7; d++)
                Builder(
                  builder: (context) {
                    final day = DateTime(
                      monday.year,
                      monday.month,
                      monday.day + d,
                    );
                    if (day.isAfter(today)) {
                      return const SizedBox.square(dimension: 16);
                    }
                    final ms = days[day] ?? 0;
                    // Square root, so lighter days still show.
                    final level = ms == 0
                        ? 0.0
                        : 0.2 + 0.8 * _sqrt(ms / busiest);
                    return GestureDetector(
                      onTap: () => onDay(day),
                      child: Tooltip(
                        message:
                            '${MaterialLocalizations.of(context).formatMediumDate(day)}: '
                            '${_minutes(ms)} min',
                        child: Container(
                          width: 13,
                          height: 13,
                          margin: const EdgeInsets.all(1.5),
                          decoration: BoxDecoration(
                            color: ms == 0
                                ? colors.surfaceContainerHigh
                                : colors.primary.withValues(alpha: level),
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                      ),
                    );
                  },
                ),
            ],
          );
        },
      ),
    );
  }
}

double _sqrt(double x) => x <= 0 ? 0 : math.sqrt(x);

/// Weekdays down, hours across, brighter for more listening.
class _Heatmap extends StatelessWidget {
  const _Heatmap({required this.grid});

  final List<List<int>> grid;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final label = Theme.of(context).textTheme.labelSmall;
    final busiest = grid.expand((row) => row).fold(1, (a, b) => a > b ? a : b);
    const names = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    return Column(
      children: [
        for (var d = 0; d < 7; d++)
          Row(
            children: [
              SizedBox(width: 40, child: Text(names[d], style: label)),
              for (var h = 0; h < 24; h++)
                Expanded(
                  child: AspectRatio(
                    aspectRatio: 1,
                    child: Container(
                      margin: const EdgeInsets.all(1),
                      decoration: BoxDecoration(
                        color: grid[d][h] == 0
                            ? colors.surfaceContainerHigh
                            : colors.primary.withValues(
                                alpha: 0.15 + 0.85 * grid[d][h] / busiest,
                              ),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        Row(
          children: [
            const SizedBox(width: 40),
            for (final hour in ['12 AM', '6 AM', '12 PM', '6 PM'])
              Expanded(child: Text(hour, style: label)),
          ],
        ),
      ],
    );
  }
}

/// Minutes per month as bars, oldest on the left.
class _MonthBars extends StatelessWidget {
  const _MonthBars({required this.months});

  final List<(DateTime, int)> months;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final label = Theme.of(context).textTheme.labelSmall;
    final busiest = months.fold(1, (a, m) => a > m.$2 ? a : m.$2);
    const letters = 'JFMAMJJASOND';
    return SizedBox(
      height: 140,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (final (i, (month, ms)) in months.indexed)
            Expanded(
              child: Tooltip(
                message:
                    '${MaterialLocalizations.of(context).formatMonthYear(month)}: '
                    '${_minutes(ms)} min',
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Container(
                      height: 110 * ms / busiest + 2,
                      margin: const EdgeInsets.symmetric(horizontal: 3),
                      decoration: BoxDecoration(
                        color: i == months.length - 1
                            ? colors.primary
                            : colors.primary.withValues(alpha: 0.5),
                        borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(4),
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(letters[month.month - 1], style: label),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// One bar split into labelled parts, with a legend.
class _SplitBar extends StatelessWidget {
  const _SplitBar({required this.parts});

  final List<(String label, int ms, Color color)> parts;

  @override
  Widget build(BuildContext context) {
    final total = parts.fold(0, (sum, p) => sum + p.$2);
    if (total == 0) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: SizedBox(
            height: 18,
            child: Row(
              // Stretched, or the childless boxes have no height.
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (_, ms, color) in parts)
                  if (ms > 0)
                    Expanded(
                      flex: (ms * 1000 / total).ceil(),
                      child: ColoredBox(color: color),
                    ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 16,
          runSpacing: 4,
          children: [
            for (final (label, ms, color) in parts)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      color: color,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text('$label ${(ms * 100 / total).round()}%'),
                ],
              ),
          ],
        ),
      ],
    );
  }
}

class _GoalRow extends StatelessWidget {
  const _GoalRow({required this.goal});

  final Milestone goal;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Next: ${_thousands(goal.target)} ${goal.label} · '
            '${_thousands(goal.progress)} so far',
          ),
          const SizedBox(height: 6),
          LinearProgressIndicator(
            value: goal.progress / goal.target,
            borderRadius: BorderRadius.circular(4),
          ),
        ],
      ),
    );
  }
}

/// Lifetime stats for one artist.
class ArtistStatsPage extends StatelessWidget {
  const ArtistStatsPage({
    super.key,
    required this.artist,
    required this.player,
    required this.library,
  });

  final String artist;
  final PlayerController player;
  final List<Song> library;

  @override
  Widget build(BuildContext context) {
    final dates = MaterialLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(artist)),
      body: FutureBuilder(
        future: ListeningHistory.instance.load(),
        builder: (context, snapshot) {
          final records = snapshot.data;
          if (records == null) {
            return const Center(child: CircularProgressIndicator());
          }
          final stats = artistStats(
            [...records, ?player.currentListen],
            artist,
            library,
          );
          Song? songFor(PlayRecord r) => library
              .where((s) => s.id == r.songId || s.key == r.fileName)
              .firstOrNull;
          if (stats.ms == 0) {
            return const Center(child: Text('You haven\'t played them yet.'));
          }
          return ListView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
            children: [
              Row(
                children: [
                  _SmallStat(label: 'MINUTES', value: _minutes(stats.ms)),
                  const SizedBox(width: 12),
                  _SmallStat(label: 'PLAYS', value: _thousands(stats.plays)),
                ],
              ),
              if (stats.songsInLibrary > 0) ...[
                const _SectionTitle('YOUR LIBRARY'),
                LinearProgressIndicator(
                  value: stats.songsHeard / stats.songsInLibrary,
                  borderRadius: BorderRadius.circular(4),
                ),
                _Note(
                  'You have heard ${stats.songsHeard} of their '
                  '${stats.songsInLibrary} songs you own.',
                ),
              ],
              if (stats.first case final first?)
                _Note(
                  'First played ${dates.formatMediumDate(first)}, last '
                  '${dates.formatMediumDate(stats.last!)}.',
                ),
              const _SectionTitle('YOUR TOP SONGS BY THEM'),
              for (final (i, (sample, plays))
                  in stats.topSongs.take(10).indexed)
                _RankRow(
                  rank: i + 1,
                  song: songFor(sample),
                  title: sample.title,
                  subtitle: sample.album,
                  trailing: '$plays ${plays == 1 ? 'play' : 'plays'}',
                ),
            ],
          );
        },
      ),
    );
  }
}
