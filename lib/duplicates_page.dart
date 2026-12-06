import 'package:flutter/material.dart';

import 'fast_scroller.dart';
import 'group_by.dart';
import 'song.dart';
import 'song_sort.dart';

/// Groups of copies of the same song; each copy can be hidden from the
/// library, which leaves the file alone.
class DuplicatesPage extends StatefulWidget {
  const DuplicatesPage({
    super.key,
    required this.groups,
    required this.isHidden,
    required this.onHide,
    required this.loadPlays,
  });

  final List<List<Song>> groups;
  final bool Function(Song song) isHidden;
  final Future<void> Function(List<Song> songs, bool hidden) onHide;

  /// Play counts by song key, for sorting by most played.
  final Future<Map<String, int>> Function() loadPlays;

  @override
  State<DuplicatesPage> createState() => _DuplicatesPageState();
}

class _DuplicatesPageState extends State<DuplicatesPage> {
  final _scrollController = ScrollController();
  SongSort _sort = SongSort.title;
  GroupBy _groupBy = GroupBy.none;
  Map<String, int> _plays = const {};

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _hideExtras() async {
    await widget.onHide([
      for (final group in widget.groups) ...group.skip(1),
    ], true);
    if (mounted) setState(() {});
  }

  Future<void> _selectSort(SongSort sort) async {
    if (sort == SongSort.mostPlayed) _plays = await widget.loadPlays();
    if (mounted) setState(() => _sort = sort);
  }

  /// Headings and duplicate sets, each set placed by its best copy.
  List<Object> get _rows {
    final setOf = Map<Song, List<Song>>.identity();
    for (final group in widget.groups) {
      setOf[group.first] = group;
    }
    final best = sortSongs(
      [for (final group in widget.groups) group.first],
      _sort,
      plays: _plays,
    );
    return [
      for (final row in groupRows(best, _groupBy, keepOrder: _sort.ranks))
        row is Song ? setOf[row]! : row,
    ];
  }

  String _details(Song song) {
    final mb = song.size / (1024 * 1024);
    return [
      song.format,
      song.durationLabel,
      if (song.size > 0) '${mb.toStringAsFixed(1)} MB',
      if (song.folder.isNotEmpty) song.folder,
    ].join(' · ');
  }

  Widget _menu<T>(
    IconData icon,
    String label,
    List<T> values,
    T current,
    String Function(T value) name,
    ValueChanged<T> onSelected,
  ) => Flexible(
    child: PopupMenuButton<T>(
      tooltip: label,
      initialValue: current,
      onSelected: onSelected,
      itemBuilder: (context) => [
        for (final value in values)
          CheckedPopupMenuItem(
            value: value,
            checked: value == current,
            child: Text(name(value)),
          ),
      ],
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 18),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                '$label: ${name(current)}',
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const Icon(Icons.arrow_drop_down_rounded),
          ],
        ),
      ),
    ),
  );

  Widget _set(List<Song> group, ColorScheme colors) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 56, 4),
        child: Text(
          '${group.first.title} · ${group.first.artist}',
          style: TextStyle(color: colors.primary),
        ),
      ),
      for (final (i, copy) in group.indexed)
        Padding(
          // Room for the scroll bar on the right.
          padding: const EdgeInsets.only(right: 40),
          child: SwitchListTile(
            title: Text(
              copy.fileName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              i == 0 ? 'Best · ${_details(copy)}' : _details(copy),
            ),
            value: !widget.isHidden(copy),
            onChanged: (shown) async {
              await widget.onHide([copy], !shown);
              if (mounted) setState(() {});
            },
          ),
        ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final groups = widget.groups;
    final colors = Theme.of(context).colorScheme;
    final rows = _rows;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Duplicates'),
        actions: [
          if (groups.isNotEmpty)
            TextButton(
              onPressed: _hideExtras,
              child: const Text('Keep best only'),
            ),
        ],
      ),
      body: groups.isEmpty
          ? const Center(child: Text('No duplicate songs found.'))
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(
                    children: [
                      _menu(
                        Icons.segment_rounded,
                        'Group by',
                        GroupBy.values,
                        _groupBy,
                        (group) => group.label,
                        (group) => setState(() => _groupBy = group),
                      ),
                      _menu(
                        Icons.sort_rounded,
                        'Sort',
                        SongSort.values,
                        _sort,
                        (sort) => sort.label,
                        _selectSort,
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: FastScroller(
                    controller: _scrollController,
                    labelAt: (fraction) {
                      // Rows differ in height, so pick by rough height
                      // (a heading ~1, each copy ~2) rather than by count.
                      double size(Object row) =>
                          row is List<Song> ? 1 + 2.0 * row.length : 1;
                      // The row at the top of the screen: the intro (~2)
                      // first, then rows, scaled by the list's full length.
                      final total =
                          2 + rows.fold(0.0, (sum, r) => sum + size(r));
                      final at = _scrollController.position;
                      var left =
                          at.pixels /
                              (at.maxScrollExtent + at.viewportDimension) *
                              total -
                          2;
                      final row = rows.firstWhere(
                        (r) => (left -= size(r)) <= 0,
                        orElse: () => rows.last,
                      );
                      return switch (row) {
                        final String group => group,
                        final AlbumHeading album => album.artist,
                        final List<Song> set when _groupBy != GroupBy.none =>
                          _groupBy.keyFor(set.first),
                        final List<Song> set => _sort.scrollLabel(
                          set.first,
                          _plays,
                        ),
                        _ => null,
                      };
                    },
                    child: ListView.builder(
                      controller: _scrollController,
                      itemCount: rows.length + 1,
                      itemBuilder: (context, index) {
                        if (index == 0) {
                          return const ListTile(
                            subtitle: Text(
                              'Same title, artist and length. The best copy '
                              'comes first: lossless, then the bigger file. '
                              'Hidden copies stay on your phone; switch them '
                              'back on any time.',
                            ),
                          );
                        }
                        return switch (rows[index - 1]) {
                          final String group => Padding(
                            padding: const EdgeInsets.fromLTRB(16, 24, 56, 0),
                            child: Text(
                              group.isEmpty ? 'Unknown' : group,
                              style: Theme.of(context).textTheme.titleLarge
                                  ?.copyWith(color: colors.primary),
                            ),
                          ),
                          final AlbumHeading album => Padding(
                            padding: const EdgeInsets.fromLTRB(24, 16, 56, 0),
                            child: Text(
                              album.album,
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                          ),
                          final List<Song> set => _set(set, colors),
                          _ => const SizedBox.shrink(),
                        };
                      },
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}
