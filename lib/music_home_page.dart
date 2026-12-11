import 'dart:async';
import 'dart:io' show HttpException;
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';

import 'package:flutter/rendering.dart';

import 'audiobooks.dart';
import 'backup.dart';
import 'bulk_download.dart';
import 'downloads.dart';
import 'duplicates.dart';
import 'duplicates_page.dart';
import 'advanced_eq.dart';
import 'equalizer_page.dart';
import 'fast_scroller.dart';
import 'group_by.dart';
import 'listening_history.dart';
import 'lyrics.dart';
import 'lyrics_editor_page.dart';
import 'lyrics_translation.dart';
import 'm3u.dart';
import 'app_icons.dart';
import 'music_library.dart';
import 'player_controller.dart';
import 'ratings.dart';
import 'playlists.dart';
import 'queue_mode.dart';
import 'replay_gain.dart';
import 'rule_playlist_editor.dart';
import 'rule_playlists.dart';
import 'search_bar_style.dart';
import 'look.dart';
import 'settings_store.dart';
import 'smart_playlists.dart';
import 'smart_shuffle.dart';
import 'song.dart';
import 'song_sort.dart';
import 'stats_page.dart';
import 'theme.dart';
import 'quality_scan.dart';
import 'quality_scan_page.dart';
import 'queues.dart';
import 'spectrum.dart';
import 'spectrum_page.dart';
import 'theme_editor_page.dart';
import 'translation_models_page.dart';
import 'waveform.dart';

class MusicHomePage extends StatefulWidget {
  const MusicHomePage({super.key, required this.themeController});

  final ThemeController themeController;

  @override
  State<MusicHomePage> createState() => _MusicHomePageState();
}

class _MusicHomePageState extends State<MusicHomePage>
    with _SongSelection<MusicHomePage> {
  final _library = MusicLibrary();
  final _player = PlayerController();
  final _settings = SettingsStore();
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  final _searchController = TextEditingController();
  final _scrollController = ScrollController();
  final _listKey = GlobalKey();
  List<Song> _songs = const [];

  /// Every song found, including ones hidden from [_songs].
  List<Song> _allSongs = const [];
  Set<String> _hidden = {};
  bool _loading = true;
  String? _error;
  String _query = '';
  GroupBy _groupBy = GroupBy.none;
  SearchBarStyle get _searchBarStyle => lookOptions.value.searchBar;
  SongSort _sort = SongSort.title;
  LevellingMode _levelling = LevellingMode.off;

  /// [_songs] in the chosen order; the library itself stays in title order.
  List<Song> _sortedSongs = const [];

  /// Plays per [Song.key], for sorting by most played.
  Map<String, int> _plays = const {};

  /// List position to return to when the search is cleared.
  double _beforeSearch = 0;

  /// Space the floating bar covers at the top of the list.
  static const _floatingInset = 72.0;

  /// How much of the list's bottom the floating mini player covers.
  static const _floatingMiniInset = 100.0;

  bool get _floatingMini =>
      lookOptions.value.miniPlayer == MiniPlayerStyle.floating &&
      _player.currentSong != null &&
      !selecting;

  // A banner would leave the list no room on a sideways phone with a keyboard.
  SearchBarStyle get _barStyle =>
      _searchBarStyle == SearchBarStyle.banner &&
          MediaQuery.orientationOf(context) == Orientation.landscape
      ? SearchBarStyle.floating
      : _searchBarStyle;

  Map<String, List<Song>> _groupsOf(List<Song> songs) =>
      groupSongs(songs, _groupBy.keyFor, keepOrder: _sort.ranks);

  /// Playback order matching the list on screen; cached so playAt keeps the
  /// same instance and does not reload the player on every tap.
  List<Song> _playOrder = const [];

  @override
  List<Song> get selectableSongs => groupRows(
    _visibleSongs,
    _groupBy,
    keepOrder: _sort.ranks,
  ).whereType<Song>().toList();

  @override
  PlayerController get selectionPlayer => _player;

  void _updatePlayOrder() {
    _sortedSongs = sortSongs(_songs, _sort, plays: _plays);
    _playOrder = _groupBy == GroupBy.none
        ? _sortedSongs
        : groupRows(
            _sortedSongs,
            _groupBy,
            keepOrder: _sort.ranks,
          ).whereType<Song>().toList();
  }

  List<Object> get _rows {
    final rows = groupRows(_visibleSongs, _groupBy, keepOrder: _sort.ranks);
    return lookOptions.value.listLayout == ListLayout.grid
        ? gridRows(rows, _gridColumns)
        : rows;
  }

  static const _gridColumns = 2;

  Future<void> _selectGroupBy(GroupBy group) async {
    setState(() {
      _groupBy = group;
      _updatePlayOrder();
    });
    if (_scrollController.hasClients) _scrollController.jumpTo(0);
    await _settings.saveGroupBy(group);
  }

  Future<void> _selectSort(SongSort sort) async {
    if (sort == SongSort.mostPlayed) _plays = await _loadPlays();
    if (!mounted) return;
    setState(() {
      _sort = sort;
      _updatePlayOrder();
    });
    if (_scrollController.hasClients) _scrollController.jumpTo(0);
    await _settings.saveSongSort(sort);
  }

  Future<Map<String, int>> _loadPlays() async {
    final plays = <String, int>{};
    for (final record in await ListeningHistory.instance.load()) {
      if (record.countsAsPlay) {
        plays[record.songKey] = (plays[record.songKey] ?? 0) + 1;
      }
    }
    return plays;
  }

  /// Results start from the top; clearing the search returns to the old place.
  void _search(String value) {
    final before = _query.trim();
    final after = value.trim();
    if (before.isEmpty && after.isNotEmpty && _scrollController.hasClients) {
      _beforeSearch = _scrollController.offset;
    }
    setState(() => _query = value);
    if (before == after) return;
    // After the frame: the list has to be laid out with its new length first.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;
      _scrollController.jumpTo(
        (after.isEmpty ? _beforeSearch : 0.0).clamp(
          0.0,
          _scrollController.position.maxScrollExtent,
        ),
      );
    });
  }

  List<Song> get _visibleSongs {
    final query = _query.trim();
    if (query.isEmpty) return _sortedSongs;
    return _sortedSongs
        .where((song) => searchMatches(song, query))
        .toList(growable: false);
  }

  @override
  void initState() {
    super.initState();
    MusicLibrary.libraryChanged.addListener(_reloadSongs);
    lookOptions.addListener(_lookChanged);
    // The floating mini player and back-to-top button move when a song
    // first loads or the player empties.
    _player.addListener(_songPresenceChanged);
    _initialize();
    // Later, so it never slows the start; errors only mean no backup this time.
    Future.delayed(
      const Duration(seconds: 20),
      () => runAutoBackup().catchError((Object _) => false),
    );
  }

  /// Reads the library again without the loading spinner, keeping the scroll.
  Future<void> _reloadSongs() async {
    try {
      _allSongs = await _library.loadSongs(quick: true);
      await _showSongs();
    } catch (_) {
      _showMessage('The music library could not be read.');
    }
  }

  Future<void> _initialize() async {
    // Before anything plays: a newer checkpoint would overwrite the leftover one.
    await ListeningHistory.instance.recoverPending();
    await _player.setQueueMode(await _settings.loadQueueMode());
    _levelling = await _settings.loadLevelling();
    final playback = await _settings.loadPlayback();
    await _player.setPlayback(
      speed: playback.speed,
      pitch: playback.pitch,
      skipSilence: playback.skipSilence,
    );
    await _player.setLevelling(_levelling);
    await _player.setSmartShuffle(await _settings.loadSmartShuffle());
    await _player.setEndlessPlay(await _settings.loadEndlessPlay());
    if (await _settings.loadBitPerfect()) await _player.setBitPerfect(true);
    _groupBy = await _settings.loadGroupBy();
    _sort = await _settings.loadSongSort();
    if (_sort == SongSort.mostPlayed) _plays = await _loadPlays();
    _hidden = await _settings.loadHidden();
    unawaited(restoreEqualizer(_player.equalizer, _player.player));
    await _loadLibrary(quick: true);
    unawaited(_checkFolders());
  }

  /// Walks the extra folders, which takes seconds, after the songs from their
  /// last scan are already on screen.
  Future<void> _checkFolders() async {
    try {
      if (_songs.isEmpty || (await _library.musicFolders()).isEmpty) return;
      final found = await _library.loadSongs();
      // Unchanged: leave the list and what is playing alone.
      if (sameFiles(found, _allSongs)) return;
      _allSongs = found;
      await _showSongs();
    } catch (_) {
      // The songs on screen stay; a refresh reports what is wrong.
    }
  }

  bool _sessionRestored = false;

  /// Brings back the queue, shuffle and the paused song from the last
  /// session, then keeps them saved.
  Future<void> _restoreSession() async {
    // Without a library nothing can be matched, and saving would wipe it.
    if (_songs.isEmpty || _sessionRestored) return;
    _sessionRestored = true;
    final byId = {for (final song in _allSongs) song.id: song};
    _player.shuffleEnabled = await _settings.loadShuffle();
    await QueueSet.instance.load();
    final queue = QueueSet.instance.current;
    // The active queue holds its own order; older sessions only the song.
    if (QueueSet.resolve(queue, _allSongs) case (:final songs, :final index)) {
      try {
        await _player.restore(
          songs,
          index,
          songs[index].id == queue.ids.elementAtOrNull(queue.index)
              ? Duration(milliseconds: queue.positionMs)
              : Duration.zero,
          play: false,
        );
      } catch (_) {
        // The file may be gone or unreadable; start fresh instead.
      }
      _startSessionSaving();
      return;
    }
    _player.restoreQueue([
      for (final id in await _settings.loadQueue()) ?byId[id],
    ]);
    final (id, position) = await _settings.loadNowPlaying();
    // shortcut: resumes within the whole library, not the album or playlist
    // it was played from; save that list too if it matters.
    if (byId[id] case final song?) {
      // A book resumes within its own chapters.
      final order = isAudiobook(song)
          ? booksIn(_allSongs)[bookOf(song)]!
          : _playOrder;
      final at = order.indexOf(song);
      try {
        // Since hidden as a duplicate: it has no place in the list.
        if (at >= 0) {
          await _player.playAt(
            at,
            order: order,
            position: position,
            autoplay: false,
          );
        }
      } catch (_) {
        // The file may be gone or unreadable; start fresh instead.
      }
    }
    _startSessionSaving();
  }

  void _startSessionSaving() {
    _player.addListener(_saveSession);
    _positionSaver = Timer.periodic(const Duration(seconds: 10), (_) {
      if (_player.player.playing) _savePosition();
    });
  }

  String? _savedQueue;
  String? _savedState;
  Timer? _positionSaver;

  void _saveSession() {
    final ids = [for (final song in _player.upcomingQueue) song.id];
    final key = ids.join('\n');
    if (key != _savedQueue) {
      _savedQueue = key;
      _settings.saveQueue(ids);
    }
    final state =
        '${_player.currentSong?.id}/${_player.player.playing}/'
        '${_player.shuffleEnabled}';
    // The queue's song list changes with the song or what is queued.
    if (state != _savedState || key != _savedQueueList) {
      _savedQueueList = key;
      QueueSet.instance.saveActive(_player);
    }
    if (state == _savedState) return;
    _savedState = state;
    _settings.saveShuffle(_player.shuffleEnabled);
    _savePosition();
  }

  String? _savedQueueList;

  void _savePosition() {
    QueueSet.instance.saveActive(_player);
    if (_player.currentSong case final song?) {
      _settings.saveNowPlaying(song.id, _player.player.position);
      if (isAudiobook(song)) {
        Bookmarks.instance.save(song, _player.player.position);
      }
    }
  }

  Future<void> _loadLibrary({bool quick = false}) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      _allSongs = await _library.loadSongs(quick: quick);
      final songs = _shownSongs();
      await _player.setSongs(songs);
      if (!mounted) return;
      setState(() {
        _songs = songs;
        _updatePlayOrder();
      });
    } on PlatformException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.code == 'PERMISSION_DENIED'
            ? 'Nova Player needs audio access to find music on your phone and memory card.'
            : 'The music library could not be read.';
      });
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'The music library could not be read.');
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
    // Here, so it also happens when the first load failed and was retried.
    await _restoreSession();
  }

  /// What [_hidden] holds for [song]; CUE tracks share their file's URI.
  static String _hideKey(Song song) =>
      song.cueTrack > 0 ? '${song.uri}#${song.cueTrack}' : '${song.uri}';

  /// The music library: hidden duplicates and audiobooks left out.
  List<Song> _shownSongs() => [
    for (final song in _allSongs)
      if (!_hidden.contains(_hideKey(song)) && !isAudiobook(song)) song,
  ];

  Future<void> _setHidden(List<Song> copies, bool hidden) async {
    final keys = copies.map(_hideKey);
    hidden ? _hidden.addAll(keys) : _hidden.removeAll(keys);
    await _settings.saveHidden(_hidden);
    await _showSongs();
  }

  Future<void> _showSongs() async {
    final songs = _shownSongs();
    await _player.setSongs(songs);
    if (!mounted) return;
    setState(() {
      _songs = songs;
      _updatePlayOrder();
    });
  }

  void _openDuplicates() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => DuplicatesPage(
          groups: findDuplicates(_allSongs),
          isHidden: (song) => _hidden.contains(_hideKey(song)),
          onHide: _setHidden,
          loadPlays: _loadPlays,
        ),
      ),
    );
  }

  Future<void> _play(Song song) async {
    try {
      await _player.playAt(
        _playOrder.indexOf(song),
        order: _playOrder,
        source: PlaySource.library,
      );
      if (mounted) _openNowPlaying();
    } on PlayerException catch (error) {
      _showMessage('Could not play ${song.format}: ${error.message}');
    } catch (_) {
      _showMessage('This audio file could not be played.');
    }
  }

  Future<void> _addToQueue(Song song) async {
    final wasIdle = _player.currentSong == null;
    try {
      await _player.addToQueue(song);
      _showMessage(
        wasIdle ? 'Playing ${song.title}' : 'Added ${song.title} to queue',
      );
    } catch (_) {
      _showMessage('Could not update the queue.');
    }
  }

  void _openSettings() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SettingsPage(
          initialMode: _player.queueMode,
          themeController: widget.themeController,
          onModeChanged: (mode) async {
            await _settings.saveQueueMode(mode);
            await _player.setQueueMode(mode);
          },
          initialLevelling: _levelling,
          onLevellingChanged: (mode) async {
            _levelling = mode;
            await _settings.saveLevelling(mode);
            await _player.setLevelling(mode);
          },
          player: _player,
          onBitPerfectChanged: (on) async {
            await _settings.saveBitPerfect(on);
            await _player.setBitPerfect(on);
          },
          initialEndless: _player.endlessPlay,
          onEndlessChanged: (on) async {
            await _settings.saveEndlessPlay(on);
            await _player.setEndlessPlay(on);
          },
          initialSmartShuffle: _player.smartShuffle,
          onSmartShuffleChanged: (shuffle) async {
            await _settings.saveSmartShuffle(shuffle);
            await _player.setSmartShuffle(shuffle);
          },
          onReload: _loadLibrary,
          onFindDuplicates: _openDuplicates,
          equalizer: _player.equalizer,
          songCount: () => _songs.length,
        ),
      ),
    );
  }

  void _lookChanged() => setState(() {});

  bool _hadSong = false;

  void _songPresenceChanged() {
    final hasSong = _player.currentSong != null;
    if (hasSong != _hadSong && mounted) setState(() => _hadSong = hasSong);
  }

  void _openLibraryPage(Widget page) {
    Navigator.pop(context);
    WidgetsBinding.instance.addPostFrameCallback(
      (_) =>
          Navigator.of(context)
              .push(MaterialPageRoute<void>(builder: (_) => page)),
    );
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _openNowPlaying() async {
    final opened = _player.currentSong?.id;
    if (opened == null) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => NowPlayingPage(controller: _player),
      ),
    );
    if (mounted && _player.currentSong?.id != opened) _revealCurrentSong();
  }

  /// Brings the playing song on screen, unless it already is; false when it
  /// is not in the list shown (a search or filter left it out).
  bool _revealCurrentSong({bool animate = false}) {
    final list = _listKey.currentContext?.findRenderObject();
    final id = _player.currentSong?.id;
    final index = _rows.indexWhere(
      (row) =>
          row is Song && row.id == id ||
          row is List<Song> && row.any((song) => song.id == id),
    );
    if (index < 0) return false;
    if (list is! RenderSliverFixedExtentBoxAdaptor ||
        !_scrollController.hasClients) {
      return true;
    }
    final rowHeight = list.itemExtent!;
    final top = list.constraints.precedingScrollExtent + index * rowHeight;
    final position = _scrollController.position;
    final viewport = position.viewportDimension;
    final covered = _barStyle == SearchBarStyle.floating ? _floatingInset : 0.0;
    final coveredBelow = _floatingMini ? _floatingMiniInset : 0.0;
    if (top >= position.pixels + covered &&
        top + rowHeight <= position.pixels + viewport - coveredBelow) {
      return true;
    }
    final target = (top - (viewport - rowHeight) / 2).clamp(
      0.0,
      position.maxScrollExtent,
    );
    if (animate) {
      _scrollController.animateTo(
        target,
        duration: const Duration(milliseconds: 450),
        curve: Curves.easeOutCubic,
      );
    } else {
      _scrollController.jumpTo(target);
    }
    return true;
  }

  @override
  void dispose() {
    MusicLibrary.libraryChanged.removeListener(_reloadSongs);
    lookOptions.removeListener(_lookChanged);
    _player.removeListener(_songPresenceChanged);
    _positionSaver?.cancel();
    _searchController.dispose();
    _scrollController.dispose();
    _player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return selectionScope(_buildScaffold());
  }

  Widget _searchField(InputDecoration decoration) => TextField(
    controller: _searchController,
    onChanged: _search,
    textInputAction: TextInputAction.search,
    // Centred, so the text stays put when the clear button appears.
    textAlignVertical: TextAlignVertical.center,
    // Focus left here returns after any page or sheet closes, scrolling the
    // list to the top.
    onTapOutside: (_) => FocusManager.instance.primaryFocus?.unfocus(),
    decoration: decoration.copyWith(
      // A fixed slot, so showing the clear button doesn't resize the field.
      suffixIconConstraints: const BoxConstraints.tightFor(
        width: 44,
        height: 44,
      ),
      suffixIcon: _query.isEmpty
          ? null
          : IconButton(
              tooltip: 'Clear search',
              iconSize: 20,
              onPressed: () {
                _searchController.clear();
                _search('');
              },
              icon: const Icon(Icons.close_rounded),
            ),
    ),
  );

  Widget _groupByMenu(Widget child) => PopupMenuButton<GroupBy>(
    tooltip: 'Group by',
    initialValue: _groupBy,
    onSelected: _selectGroupBy,
    itemBuilder: (context) => [
      for (final group in GroupBy.values)
        CheckedPopupMenuItem(
          value: group,
          checked: group == _groupBy,
          child: Text(group.label),
        ),
    ],
    child: child,
  );

  Widget _sortMenu(Widget child) => PopupMenuButton<SongSort>(
    tooltip: 'Sort by',
    initialValue: _sort,
    onSelected: _selectSort,
    itemBuilder: (context) => [
      for (final sort in SongSort.values)
        CheckedPopupMenuItem(
          value: sort,
          checked: sort == _sort,
          child: Text(sort.label),
        ),
    ],
    child: child,
  );

  /// A menu's label in the header; shrinks so two fit on a narrow phone.
  Widget _menuLabel(IconData icon, String label) => Padding(
    padding: const EdgeInsets.all(8),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 18),
        const SizedBox(width: 8),
        Flexible(child: Text(label, overflow: TextOverflow.ellipsis)),
        const Icon(Icons.arrow_drop_down_rounded),
      ],
    ),
  );

  /// Nova, search and Group by, for the banner and the scrolling style.
  List<Widget> _headerRows() => [
    Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: _Header(
        songCount: _songs.length,
        onMenu: () => _scaffoldKey.currentState?.openDrawer(),
      ),
    ),
    Padding(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 4),
      child: ThemedPart(
        ThemePart.searchBar,
        child: _searchField(
          InputDecoration(
            hintText: 'Search songs, artists, albums',
            prefixIcon: const Icon(Icons.search_rounded),
            // Filled only when the theme gives the search bar its own color.
            filled:
                ThemedPart.styleOf(context, ThemePart.searchBar)?.color != null,
            border: const OutlineInputBorder(borderRadius: BorderRadius.zero),
          ),
        ),
      ),
    ),
    if (lookOptions.value.has(LookExtra.libraryTabs)) _libraryTabs(),
    Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: [
          Flexible(
            child: _groupByMenu(
              _menuLabel(Icons.segment_rounded, 'Group by: ${_groupBy.label}'),
            ),
          ),
          Flexible(
            child: _sortMenu(
              _menuLabel(Icons.sort_rounded, 'Sort: ${_sort.label}'),
            ),
          ),
        ],
      ),
    ),
  ];

  /// Shortcuts to the drawer's library pages, as a row of tabs.
  Widget _libraryTabs() {
    void open(Widget page) =>
        Navigator.of(context)
            .push(MaterialPageRoute<void>(builder: (_) => page));
    return SizedBox(
      height: 48,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
        children: [
          for (final (label, page) in <(String, Widget Function())>[
            ('Albums', () => AlbumsPage(songs: _songs, player: _player)),
            ('Artists', () => ArtistsPage(songs: _songs, player: _player)),
            ('Folders', () => FoldersPage(songs: _songs, player: _player)),
            ('Playlists', () => PlaylistsPage(player: _player)),
            ('Smart', () => SmartPlaylistsPage(player: _player)),
            ('Stats', () => StatsPage(player: _player, library: _songs)),
          ])
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ActionChip(
                label: Text(label),
                onPressed: () => open(page()),
              ),
            ),
        ],
      ),
    );
  }

  Widget _floatingBar() => ThemedPart(
    ThemePart.searchBar,
    child: Builder(builder: _floatingBarMaterial),
  );

  Widget _floatingBarMaterial(BuildContext context) => Material(
    elevation: 4,
    color: Theme.of(context).colorScheme.surfaceContainerHigh,
    borderRadius: BorderRadius.circular(16),
    child: SizedBox(
      height: 56,
      child: Row(
        children: [
          IconButton(
            onPressed: () => _scaffoldKey.currentState?.openDrawer(),
            tooltip: 'Open navigation',
            icon: const Icon(Icons.menu_rounded),
          ),
          Expanded(
            child: _searchField(
              const InputDecoration(
                hintText: 'Search songs, artists, albums',
                filled: false,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                contentPadding: EdgeInsets.symmetric(horizontal: 4),
                isDense: true,
              ),
            ),
          ),
          _groupByMenu(
            const Padding(
              padding: EdgeInsets.all(12),
              child: Icon(Icons.segment_rounded),
            ),
          ),
          _sortMenu(
            const Padding(
              padding: EdgeInsets.all(12),
              child: Icon(Icons.sort_rounded),
            ),
          ),
        ],
      ),
    ),
  );

  Widget _buildScaffold() {
    final style = _barStyle;
    return Scaffold(
      key: _scaffoldKey,
      drawer: ThemedPart(
        ThemePart.drawer,
        child: NovaDrawer(
          onTracks: () => Navigator.pop(context),
          onAlbums: () =>
              _openLibraryPage(AlbumsPage(songs: _songs, player: _player)),
          onArtists: () =>
              _openLibraryPage(ArtistsPage(songs: _songs, player: _player)),
          onFolders: () =>
              _openLibraryPage(FoldersPage(songs: _songs, player: _player)),
          onPlaylists: () => _openLibraryPage(PlaylistsPage(player: _player)),
          onSmartPlaylists: () =>
              _openLibraryPage(SmartPlaylistsPage(player: _player)),
          onStats: () =>
              _openLibraryPage(StatsPage(player: _player, library: _songs)),
          onAudiobooks: () => _openLibraryPage(
            AudiobooksPage(songs: _allSongs, player: _player),
          ),
          onQueue: () {
            Navigator.pop(context);
            WidgetsBinding.instance.addPostFrameCallback(
              (_) => showQueueSheet(context, _player),
            );
          },
          onSettings: () {
            Navigator.pop(context);
            WidgetsBinding.instance.addPostFrameCallback(
              (_) => _openSettings(),
            );
          },
        ),
      ),
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            if (style == SearchBarStyle.banner) ...[
              ..._headerRows(),
              const Divider(height: 1),
            ],
            Expanded(
              child: Stack(
                children: [
                  FastScroller(
                    controller: _scrollController,
                    bottomInset: _floatingMini ? _floatingMiniInset : 0,
                    labelAt: (fraction) {
                      final rows = _rows;
                      if (rows.isEmpty) return null;
                      final picked =
                          rows[(fraction * (rows.length - 1)).round()];
                      final row = picked is List<Song> ? picked.first : picked;
                      return switch (row) {
                        final String group => group,
                        final AlbumHeading album => album.artist,
                        final Song song when _groupBy != GroupBy.none =>
                          _groupBy.keyFor(song),
                        final Song song => _sort.scrollLabel(song, _plays),
                        _ => null,
                      };
                    },
                    child: RefreshIndicator(
                      edgeOffset: style == SearchBarStyle.floating
                          ? _floatingInset
                          : 0,
                      onRefresh: _loadLibrary,
                      child: CustomScrollView(
                        controller: _scrollController,
                        physics: const AlwaysScrollableScrollPhysics(),
                        slivers: [
                          if (style == SearchBarStyle.scrolls)
                            for (final row in _headerRows())
                              SliverToBoxAdapter(child: row),
                          if (style == SearchBarStyle.floating)
                            const SliverToBoxAdapter(
                              child: SizedBox(height: _floatingInset),
                            ),
                          ..._buildLibrarySlivers(),
                          // Not under a message, which would then scroll.
                          if (_error == null && _visibleSongs.isNotEmpty)
                            const SliverToBoxAdapter(
                              child: SizedBox(height: 112),
                            ),
                        ],
                      ),
                    ),
                  ),
                  // Left of the scroll bar so the two never overlap.
                  Positioned(
                    right: 56,
                    bottom: _floatingMini ? _floatingMiniInset : 16,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _BackToTopButton(controller: _scrollController),
                        const SizedBox(height: 12),
                        ListenableBuilder(
                          listenable: _player,
                          builder: (context, _) => _player.currentSong == null
                              ? const SizedBox.shrink()
                              : FloatingActionButton.small(
                                  heroTag: 'go-to-playing',
                                  tooltip: 'Go to the playing song',
                                  onPressed: () {
                                    if (!_revealCurrentSong(animate: true)) {
                                      _showMessage(
                                        'The playing song is not in this list.',
                                      );
                                    }
                                  },
                                  child: const Icon(Icons.my_location_rounded),
                                ),
                        ),
                      ],
                    ),
                  ),
                  if (_floatingMini)
                    Positioned(
                      left: 12,
                      right: 12,
                      bottom: 12,
                      // Rebuilds on play/pause and song changes, like the docked bar.
                      child: AnimatedBuilder(
                        animation: _player,
                        builder: (context, _) => MiniPlayer(
                          controller: _player,
                          onTap: _openNowPlaying,
                          floating: true,
                        ),
                      ),
                    ),
                  // Stops short of the right edge to leave the scroll bar free.
                  if (style == SearchBarStyle.floating)
                    Positioned(
                      top: 8,
                      left: 12,
                      right: 44,
                      child: _floatingBar(),
                    ),
                ],
              ),
            ),
            if (selecting)
              selectionBar()
            else if (!_floatingMini)
              AnimatedBuilder(
                animation: _player,
                builder: (context, _) => _player.currentSong == null
                    ? const SizedBox.shrink()
                    : MiniPlayer(controller: _player, onTap: _openNowPlaying),
              ),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildLibrarySlivers() {
    // A reload keeps the list up: swapping it for a spinner loses the scroll.
    if (_loading && _songs.isEmpty) {
      return const [
        SliverFillRemaining(
          hasScrollBody: false,
          child: Center(child: CircularProgressIndicator()),
        ),
      ];
    }
    if (_error != null) {
      return [
        SliverFillRemaining(
          hasScrollBody: false,
          child: _LibraryMessage(
            icon: Icons.library_music_rounded,
            title: 'Let Nova find your music',
            message: _error!,
            actionLabel: 'Try again',
            onAction: _loadLibrary,
          ),
        ),
      ];
    }
    if (_songs.isEmpty) {
      return [
        SliverFillRemaining(
          hasScrollBody: false,
          child: _LibraryMessage(
            icon: Icons.sd_storage_rounded,
            title: 'No music found',
            message: Theme.of(context).platform == TargetPlatform.iOS
                ? 'Copy audio files into Nova Player with Finder or the '
                      'Files app, then refresh.'
                : 'Add audio files to your phone or memory card, then refresh.',
            actionLabel: 'Refresh',
            onAction: _loadLibrary,
          ),
        ),
      ];
    }
    if (_visibleSongs.isEmpty) {
      return const [
        SliverFillRemaining(
          hasScrollBody: false,
          child: _LibraryMessage(
            icon: Icons.search_off_rounded,
            title: 'No matches',
            message: 'Try a different title, artist, or album.',
          ),
        ),
      ];
    }
    final rows = _rows;
    final groupSizes = _groupBy == GroupBy.none
        ? const <String, int>{}
        : {
            for (final entry in _groupsOf(_visibleSongs).entries)
              entry.key: entry.value.length,
          };
    return [
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        // Fixed row height lets fast-scroll jumps skip straight to an offset;
        // a plain SliverList lays out every row in between, which hung the app.
        sliver: SliverPrototypeExtentList.builder(
          key: _listKey,
          prototypeItem: lookOptions.value.listLayout == ListLayout.grid
              ? _SongGridRow(
                  songs: [_visibleSongs.first],
                  columns: _gridColumns,
                  activeId: null,
                  selectedIds: null,
                  onTap: (_) {},
                  onLongPress: (_) {},
                )
              : SongTile(
                  song: _visibleSongs.first,
                  active: false,
                  onTap: () {},
                  onQueue: () {},
                ),
          itemCount: rows.length,
          itemBuilder: (context, index) {
            final row = rows[index];
            if (row is String) {
              return Align(
                alignment: Alignment.bottomLeft,
                child: _GroupHeader(title: row, count: groupSizes[row] ?? 0),
              );
            }
            if (row is AlbumHeading) {
              return Align(
                alignment: Alignment.bottomLeft,
                child: _GroupHeader(
                  title: row.album,
                  count: row.count,
                  album: true,
                ),
              );
            }
            if (row is List<Song>) {
              return ListenableBuilder(
                listenable: _player,
                builder: (context, _) => _SongGridRow(
                  songs: row,
                  columns: _gridColumns,
                  activeId: _player.currentSong?.id,
                  selectedIds: selecting ? selectedIds : null,
                  onTap: (song) =>
                      selecting ? toggleSelected(song) : _play(song),
                  onLongPress: toggleSelected,
                  menuItems: (song) => songMenuItems(
                    onPlayNext: () => _playNextOne(song),
                    onQueue: () => _addToQueue(song),
                    onOtherQueue: () =>
                        _showAddToQueues(context, [song], _player, _notify),
                    onPlaylist: () => showAddToPlaylist(context, [song]),
                    onTrash: () => _trash([song], _player.library, _notify),
                    onActions: () =>
                        showSongActions(context, song: song, player: _player),
                  ),
                ),
              );
            }
            final song = row as Song;
            // Follows the playing song, which changes without this page.
            return ListenableBuilder(
              listenable: _player,
              builder: (context, _) => SongTile(
                song: song,
                active: _player.currentSong?.id == song.id,
                selected: selecting ? selectedIds.contains(song.id) : null,
                onTap: () => selecting ? toggleSelected(song) : _play(song),
                onQueue: () => _addToQueue(song),
                onLongPress: () => toggleSelected(song),
                onActions: () =>
                    showSongActions(context, song: song, player: _player),
                onPlayNext: () => _playNextOne(song),
                onOtherQueue: () =>
                    _showAddToQueues(context, [song], _player, _notify),
                onPlaylist: () => showAddToPlaylist(context, [song]),
                onTrash: () => _trash([song], _player.library, _notify),
              ),
            );
          },
        ),
      ),
    ];
  }
}

/// Appears once the list is scrolled away from the top; taps scroll back up.
class _BackToTopButton extends StatelessWidget {
  const _BackToTopButton({required this.controller});

  final ScrollController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final visible = controller.hasClients && controller.offset > 800;
        return AnimatedScale(
          scale: visible ? 1 : 0,
          duration: const Duration(milliseconds: 200),
          child: FloatingActionButton.small(
            heroTag: 'back-to-top',
            tooltip: 'Back to top',
            onPressed: visible
                ? () => controller.animateTo(
                    0,
                    duration: const Duration(milliseconds: 450),
                    curve: Curves.easeOutCubic,
                  )
                : null,
            child: const Icon(Icons.arrow_upward_rounded),
          ),
        );
      },
    );
  }
}

class _GroupHeader extends StatelessWidget {
  const _GroupHeader({
    required this.title,
    required this.count,
    this.album = false,
  });

  final String title;
  final int count;

  /// Album heading inside an artist group: indented and quieter.
  final bool album;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(album ? 20 : 8, album ? 16 : 24, 40, 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: album
                  ? theme.textTheme.titleSmall?.copyWith(
                      color: theme.colorScheme.onSurface,
                      fontWeight: FontWeight.w700,
                    )
                  : theme.textTheme.titleMedium?.copyWith(
                      color: theme.colorScheme.primary,
                      fontWeight: FontWeight.w800,
                    ),
            ),
          ),
          Text(
            '$count',
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.songCount, required this.onMenu});

  final int songCount;
  final VoidCallback onMenu;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        IconButton(
          onPressed: onMenu,
          tooltip: 'Open navigation',
          icon: const Icon(Icons.menu_rounded),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'NOVA',
                style: Theme.of(context).textTheme.titleLarge
                    ?.copyWith(fontWeight: FontWeight.w500, letterSpacing: 5),
              ),
              const SizedBox(height: 4),
              Text(
                '$songCount LOCAL TRACKS',
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                  letterSpacing: 1.4,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// A song's ⋮ menu: an item for each action given, in this order.
List<PopupMenuEntry<void>> songMenuItems({
  VoidCallback? onPlayNext,
  VoidCallback? onQueue,
  VoidCallback? onOtherQueue,
  VoidCallback? onPlaylist,
  VoidCallback? onTrash,
  VoidCallback? onActions,
}) => [
  for (final (action, icon, label) in [
    (onPlayNext, Icons.playlist_play_rounded, 'Play next'),
    (onQueue, Icons.queue_music_rounded, 'Add to queue'),
    (onOtherQueue, Icons.add_to_queue_rounded, 'Add to another queue'),
    (onPlaylist, Icons.playlist_add_rounded, 'Add to playlist'),
    (onTrash, Icons.delete_outline_rounded, 'Move to trash'),
    (onActions, Icons.more_horiz_rounded, 'More'),
  ])
    if (action != null)
      // onTap, not onSelected: a void item's null value counts as a cancel.
      PopupMenuItem<void>(
        onTap: action,
        child: ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(icon),
          title: Text(label),
        ),
      ),
];

class SongTile extends StatelessWidget {
  const SongTile({
    super.key,
    required this.song,
    required this.active,
    required this.onTap,
    required this.onQueue,
    this.onLongPress,
    this.onActions,
    this.onPlayNext,
    this.onPlaylist,
    this.onOtherQueue,
    this.onTrash,
    this.selected,
  });

  final Song song;
  final bool active;
  final VoidCallback onTap;
  final VoidCallback onQueue;
  final VoidCallback? onLongPress;

  /// Adds "More" to the menu, for lists where long-press selects instead.
  final VoidCallback? onActions;

  /// Each adds its item to the menu when set.
  final VoidCallback? onPlayNext;
  final VoidCallback? onPlaylist;
  final VoidCallback? onOtherQueue;
  final VoidCallback? onTrash;

  /// Whether the song is ticked; null when the list is not selecting.
  final bool? selected;

  @override
  Widget build(BuildContext context) =>
      ThemedPart(ThemePart.songList, child: Builder(builder: _build));

  Widget _build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    // Grid applies to the main list only; elsewhere its songs show as rows.
    final layout = lookOptions.value.listLayout;
    final small = layout == ListLayout.compact || layout == ListLayout.textOnly;
    final artSize = layout == ListLayout.compact ? 36.0 : 44.0;
    Widget swipeBackground(Alignment alignment) => ColoredBox(
      color: colors.primary,
      child: Align(
        alignment: alignment,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.queue_music_rounded, color: colors.onPrimary),
              const SizedBox(width: 8),
              Text(
                'Add to queue',
                style: TextStyle(
                  color: colors.onPrimary,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    // Swipe either way to queue; returning false snaps the tile back into place.
    return Dismissible(
      key: ValueKey('queue-swipe-${song.id}'),
      direction: selected == null
          ? DismissDirection.horizontal
          : DismissDirection.none,
      dismissThresholds: const {
        DismissDirection.startToEnd: 0.25,
        DismissDirection.endToStart: 0.25,
      },
      confirmDismiss: (_) async {
        HapticFeedback.mediumImpact();
        onQueue();
        return false;
      },
      background: swipeBackground(Alignment.centerLeft),
      secondaryBackground: swipeBackground(Alignment.centerRight),
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: colors.outlineVariant.withValues(alpha: 0.5),
            ),
          ),
        ),
        child: ListTile(
          onTap: onTap,
          onLongPress: onLongPress,
          selected: selected ?? false,
          selectedTileColor: colors.primary.withValues(alpha: 0.12),
          // The playing song stands out: tinted row, bold title, marked art.
          tileColor: active ? colors.primary.withValues(alpha: 0.10) : null,
          minTileHeight: small ? 56 : 72,
          dense: small,
          contentPadding: const EdgeInsets.symmetric(horizontal: 8),
          leading: selected == true
              ? SizedBox.square(
                  dimension: artSize,
                  child: Icon(
                    Icons.check_circle_rounded,
                    color: colors.primary,
                  ),
                )
              : layout == ListLayout.textOnly
              ? (active
                    ? Icon(
                        Icons.graphic_eq_rounded,
                        color: colors.primary,
                        semanticLabel: 'Now playing',
                      )
                    : null)
              : NovaArtwork(song: song, size: artSize, playing: active),
          title: Text(
            song.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontWeight: active ? FontWeight.w700 : FontWeight.w500,
              color: active ? colors.primary : null,
            ),
          ),
          subtitle: Text(
            '${song.artist} / ${song.album}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    song.format,
                    style: TextStyle(
                      color: colors.onSurfaceVariant,
                      fontSize: 10,
                      letterSpacing: 1,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    song.durationLabel,
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                ],
              ),
              PopupMenuButton<void>(
                tooltip: 'Song actions',
                // onTap, not onSelected: a void item's null value counts as a cancel.
                itemBuilder: (_) => songMenuItems(
                  onPlayNext: onPlayNext,
                  onQueue: onQueue,
                  onOtherQueue: onOtherQueue,
                  onPlaylist: onPlaylist,
                  onTrash: onTrash,
                  onActions: onActions,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// An album, artist, folder or playlist as a row sized like [SongTile].
class _CollectionTile extends StatelessWidget {
  const _CollectionTile({
    required this.song,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.onLongPress,
    this.trailing,
  });

  /// Whose artwork to show; null when the collection is empty.
  final Song? song;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final layout = lookOptions.value.listLayout;
    final small = layout == ListLayout.compact || layout == ListLayout.textOnly;
    final artSize = layout == ListLayout.compact ? 36.0 : 44.0;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: Theme.of(context).colorScheme.outlineVariant
                .withValues(alpha: 0.5),
          ),
        ),
      ),
      child: ListTile(
        onTap: onTap,
        onLongPress: onLongPress,
        minTileHeight: small ? 56 : 72,
        dense: small,
        // Keeps long names clear of the scroll bar.
        contentPadding: const EdgeInsets.only(left: 8, right: 16),
        leading: layout == ListLayout.textOnly
            ? null
            : song == null
            ? SizedBox.square(
                dimension: artSize,
                child: const Icon(Icons.queue_music_rounded),
              )
            : NovaArtwork(song: song!, size: artSize),
        title: Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w500),
        ),
        subtitle: Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
        trailing: trailing,
      ),
    );
  }
}

/// Artwork [child] cut to [shape]; square art keeps its thin outline.
Widget _shaped(ArtShape shape, double size, ColorScheme colors, Widget child) {
  final box = Container(
    width: size,
    height: size,
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(
      color: colors.surfaceContainer,
      border: shape == ArtShape.square
          ? Border.all(color: colors.outlineVariant)
          : null,
    ),
    child: child,
  );
  return shape == ArtShape.square
      ? box
      : ClipPath(clipper: ArtShapeClipper(shape), child: box);
}

/// One row of the main page's grid: album-art cards, [columns] across.
class _SongGridRow extends StatelessWidget {
  const _SongGridRow({
    required this.songs,
    required this.columns,
    required this.activeId,
    required this.selectedIds,
    required this.onTap,
    required this.onLongPress,
    this.menuItems,
  });

  final List<Song> songs;
  final int columns;

  /// A card's ⋮ menu; no button when null (the size prototype).
  final List<PopupMenuEntry<void>> Function(Song song)? menuItems;
  final String? activeId;

  /// Ticked songs; null when the list is not selecting.
  final Set<String>? selectedIds;
  final void Function(Song song) onTap;
  final void Function(Song song) onLongPress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < columns; i++) ...[
            if (i > 0) const SizedBox(width: 12),
            Expanded(
              child: i >= songs.length
                  ? const SizedBox.shrink()
                  : InkWell(
                      onTap: () => onTap(songs[i]),
                      onLongPress: () => onLongPress(songs[i]),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          LayoutBuilder(
                            builder: (context, box) => Stack(
                              children: [
                                NovaArtwork(
                                  song: songs[i],
                                  size: box.maxWidth,
                                  playing: songs[i].id == activeId,
                                ),
                                if (selectedIds?.contains(songs[i].id) ?? false)
                                  Positioned(
                                    top: 8,
                                    right: 8,
                                    child: Icon(
                                      Icons.check_circle_rounded,
                                      color: colors.primary,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      songs[i].title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.bodyMedium
                                          ?.copyWith(
                                            fontWeight: FontWeight.w500,
                                            color: songs[i].id == activeId
                                                ? colors.primary
                                                : null,
                                          ),
                                    ),
                                    Text(
                                      songs[i].artist,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(
                                            color: colors.onSurfaceVariant,
                                          ),
                                    ),
                                  ],
                                ),
                              ),
                              if (menuItems case final items?)
                                PopupMenuButton<void>(
                                  tooltip: 'Song actions',
                                  itemBuilder: (_) => items(songs[i]),
                                )
                              // Same height as the button, so the prototype
                              // row measures what the real rows need.
                              else
                                const SizedBox(height: 48),
                            ],
                          ),
                        ],
                      ),
                    ),
            ),
          ],
        ],
      ),
    );
  }
}

class NovaArtwork extends StatelessWidget {
  const NovaArtwork({
    super.key,
    required this.song,
    required this.size,
    this.playing = false,
  });

  final Song song;
  final double size;

  /// Marks the art as the song now playing, with a dimmed overlay and icon.
  final bool playing;

  @override
  Widget build(BuildContext context) {
    final art = _art(context);
    if (!playing) return art;
    return Stack(
      children: [
        art,
        ClipPath(
          clipper: ArtShapeClipper(lookOptions.value.artShape),
          child: Container(
            width: size,
            height: size,
            color: Colors.black54,
            child: Icon(
              Icons.graphic_eq_rounded,
              color: Colors.white,
              size: size * 0.5,
              semanticLabel: 'Now playing',
            ),
          ),
        ),
      ],
    );
  }

  Widget _art(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final pixels = (size * MediaQuery.devicePixelRatioOf(context)).round();
    return ExcludeSemantics(
      child: ValueListenableBuilder(
        valueListenable: MusicLibrary.artworkChanged,
        builder: (context, _, _) => FutureBuilder<Uint8List?>(
          future: MusicLibrary().loadThumbnail(song, pixels),
          builder: (context, snapshot) {
            final bytes = snapshot.data;
            return _shaped(
              lookOptions.value.artShape,
              size,
              colors,
              bytes == null
                  ? Icon(
                      Icons.music_note_outlined,
                      color: colors.onSurfaceVariant,
                      size: size * 0.42,
                    )
                  : Image.memory(
                      bytes,
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                      cacheWidth: pixels,
                    ),
            );
          },
        ),
      ),
    );
  }
}

class MiniPlayer extends StatelessWidget {
  const MiniPlayer({
    super.key,
    required this.controller,
    required this.onTap,
    this.floating = false,
  });

  final PlayerController controller;
  final VoidCallback onTap;

  /// A rounded, raised card over the list instead of a bar across the bottom.
  final bool floating;

  @override
  Widget build(BuildContext context) =>
      ThemedPart(ThemePart.miniPlayer, child: Builder(builder: _build));

  Widget _build(BuildContext context) {
    final song = controller.currentSong!;
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surfaceContainerHigh,
      elevation: floating ? 6 : 0,
      shape: floating
          ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(20))
          : null,
      clipBehavior: floating ? Clip.antiAlias : Clip.none,
      child: InkWell(
        onTap: onTap,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ThemedPart(
              ThemePart.progressBar,
              child: StreamBuilder<Duration>(
                stream: controller.player.positionStream,
                builder: (context, snapshot) {
                  final position = snapshot.data ?? Duration.zero;
                  final duration = controller.player.duration ?? song.duration;
                  final progress = duration.inMilliseconds == 0
                      ? 0.0
                      : (position.inMilliseconds / duration.inMilliseconds)
                            .clamp(0.0, 1.0);
                  final look = lookOptions.value;
                  if (!look.has(LookExtra.miniProgress)) {
                    return LinearProgressIndicator(
                      value: progress,
                      minHeight: 1,
                    );
                  }
                  return FutureBuilder<List<double>?>(
                    future: MusicLibrary.waveform(song, 72),
                    builder: (context, bars) => Padding(
                      padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
                      child: CustomPaint(
                        size: const Size.fromHeight(14),
                        painter: _WaveformPainter(
                          style: look.seekBar,
                          peaks: bars.data ?? waveformPeaks(song.id, 72),
                          progress: progress.toDouble(),
                          color: Theme.of(context).colorScheme.onSurface,
                          phase: position.inMilliseconds / 1000 * 2 * math.pi,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          song.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w500),
                        ),
                        Text(
                          song.artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: colors.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: controller.player.playing ? 'Pause' : 'Play',
                    onPressed: controller.togglePlay,
                    icon: Icon(
                      controller.player.playing
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Next',
                    onPressed: controller.next,
                    icon: const Icon(Icons.skip_next_rounded),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class NowPlayingPage extends StatelessWidget {
  const NowPlayingPage({super.key, required this.controller});

  final PlayerController controller;

  static const _monochrome = ColorScheme.dark(
    primary: Colors.white,
    onPrimary: Colors.black,
    secondary: Colors.white,
    onSecondary: Colors.black,
    surface: Colors.black,
    onSurface: Colors.white,
    surfaceContainer: Color(0xFF0D0D0D),
    surfaceContainerHigh: Color(0xFF171717),
    onSurfaceVariant: Color(0xFFAFAFAF),
    outline: Color(0xFF5C5C5C),
    // Tonal buttons (the pill controls' previous and next): grey, not white.
    secondaryContainer: Color(0x33FFFFFF),
    onSecondaryContainer: Colors.white,
  );

  /// White on the dark backgrounds; the app's own theme on [PlayerBackground.theme].
  static ThemeData themeFor(BuildContext context, LookOptions look) {
    const clearBar = AppBarTheme(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
    );
    if (look.background == PlayerBackground.theme) {
      final base = Theme.of(context);
      return base.copyWith(
        scaffoldBackgroundColor: Colors.transparent,
        appBarTheme: base.appBarTheme.copyWith(
          backgroundColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
        ),
      );
    }
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: _monochrome,
      scaffoldBackgroundColor: Colors.transparent,
      fontFamily: 'JetBrainsMonoNF',
      extensions: Theme.of(context).extensions.values,
      appBarTheme: clearBar.copyWith(foregroundColor: Colors.white),
      sliderTheme: const SliderThemeData(inactiveTrackColor: Colors.white24),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: lookOptions,
      builder: (context, look, _) => Theme(
        data: themeFor(context, look),
        child: AnimatedBuilder(
          animation: controller,
          builder: (context, _) => _build(context, look),
        ),
      ),
    );
  }

  Widget _build(BuildContext context, LookOptions look) {
    final song = controller.currentSong;
    if (song == null) return const SizedBox.shrink();
    final screen = MediaQuery.sizeOf(context);
    // Landscape: artwork and controls on the left, lyrics on the right.
    final wide = screen.width > screen.height;
    final centered = look.titleAlign == TitleAlign.center;
    final layout = look.playerLayout;
    Widget art(double size) => switch (layout) {
      PlayerLayout.vinyl => _SpinningRecord(
        controller: controller,
        child: _DeviceArtwork(song: song, size: size, shape: ArtShape.circle),
      ),
      PlayerLayout.fullBleed => _DeviceArtwork(
        song: song,
        size: size,
        shape: ArtShape.square,
      ),
      _ => _DeviceArtwork(song: song, size: size, shape: look.artShape),
    };
    final playerSection = <Widget>[
      if (look.has(LookExtra.visualizer) && !wide) ...[
        _VisualizerStrip(controller: controller),
        const SizedBox(height: 16),
      ],
      ThemedPart(
        ThemePart.nowPlaying,
        child: Row(
          children: [
            // Balances the favourite button, so centered text is truly centered.
            if (centered) const SizedBox(width: 48),
            Expanded(
              child: Text(
                song.title,
                maxLines: wide ? 1 : 2,
                overflow: TextOverflow.ellipsis,
                textAlign: centered ? TextAlign.center : TextAlign.start,
                style: Theme.of(context).textTheme.headlineSmall,
              ),
            ),
            _FavouriteButton(song: song),
          ],
        ),
      ),
      const SizedBox(height: 8),
      ThemedPart(
        ThemePart.nowPlaying,
        child: Builder(
          builder: (context) => DefaultTextStyle.merge(
            style: TextStyle(color: _fg(context, 0.69)),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            child: Row(
              mainAxisAlignment: centered
                  ? MainAxisAlignment.center
                  : MainAxisAlignment.start,
              children: [
                Flexible(
                  child: InkWell(
                    onTap: () => openSongsWhere(
                      context,
                      controller,
                      song.artist,
                      (other) => other.artist == song.artist,
                    ),
                    child: Text(song.artist),
                  ),
                ),
                const Text('  /  '),
                Flexible(
                  child: InkWell(
                    onTap: () => openSongsWhere(
                      context,
                      controller,
                      song.album,
                      song.sameAlbum,
                    ),
                    child: Text(song.album),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      const SizedBox(height: 8),
      _QualityLabel(
        controller: controller,
        song: song,
        alignment: centered ? Alignment.center : Alignment.centerLeft,
      ),
      _RatingStars(song: song, centered: centered),
      SizedBox(height: wide ? 0 : 8),
      ThemedPart(
        ThemePart.progressBar,
        child: _WaveformSeekBar(
          controller: controller,
          song: song,
          height: wide ? 36 : 72,
        ),
      ),
      SizedBox(height: wide ? 4 : 22),
      ThemedPart(
        ThemePart.playerControls,
        child: _PlayerControls(
          controller: controller,
          style: look.controls,
          wide: wide,
        ),
      ),
      if (look.has(LookExtra.volumeSlider)) ...[
        const SizedBox(height: 12),
        const _VolumeSlider(),
      ],
    ];
    final playerTheme = Theme.of(context);
    final Widget body;
    if (wide) {
      body = Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // The artwork takes whatever height the controls leave.
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 12, 8),
              child: Column(
                children: [
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, box) => Center(
                        child: art(math.min(box.maxWidth, box.maxHeight)),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  ...playerSection,
                ],
              ),
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(12, 12, 24, 20),
              child: ThemedPart(
                ThemePart.lyrics,
                child: _LyricsPanel(controller: controller, song: song),
              ),
            ),
          ),
        ],
      );
    } else if (layout == PlayerLayout.fullBleed) {
      body = SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 28),
        child: Column(
          children: [
            // Fades the art's lower edge into whatever background is chosen.
            ShaderMask(
              blendMode: BlendMode.dstIn,
              shaderCallback: (rect) => const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Colors.black, Colors.black, Colors.transparent],
                stops: [0, 0.6, 1],
              ).createShader(rect),
              child: Stack(
                children: [
                  art(screen.width),
                  // Keeps the app bar readable over light covers.
                  Container(
                    height: 160,
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Color(0x99000000), Colors.transparent],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Column(
                children: [
                  ...playerSection,
                  const SizedBox(height: 40),
                  ThemedPart(
                    ThemePart.lyrics,
                    child: _LyricsPanel(controller: controller, song: song),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    } else {
      final artSize = switch (layout) {
        PlayerLayout.centeredCard => math.min(screen.width - 112, 300.0),
        PlayerLayout.vinyl => math.min(screen.width - 72, 340.0),
        _ => math.min(screen.width - 48, 380.0),
      };
      body = SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 20, 24, 28),
        child: Column(
          children: [
            if (layout == PlayerLayout.centeredCard) const SizedBox(height: 28),
            art(artSize),
            SizedBox(height: layout == PlayerLayout.centeredCard ? 44 : 30),
            ...playerSection,
            const SizedBox(height: 40),
            ThemedPart(
              ThemePart.lyrics,
              child: _LyricsPanel(controller: controller, song: song),
            ),
          ],
        ),
      );
    }
    return Stack(
      children: [
        Positioned.fill(
          child: _PlayerBackdrop(song: song, background: look.background),
        ),
        Scaffold(
          extendBodyBehindAppBar: layout == PlayerLayout.fullBleed && !wide,
          appBar: AppBar(
            title: const Text(
              'NOW PLAYING',
              style: TextStyle(fontSize: 12, letterSpacing: 2.4),
            ),
            centerTitle: true,
            actions: [
              if (look.has(LookExtra.lyricsBackdrop))
                IconButton(
                  tooltip: 'Lyrics',
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => Theme(
                        data: playerTheme,
                        child: _LyricsScreen(controller: controller),
                      ),
                    ),
                  ),
                  icon: const Icon(Icons.lyrics_outlined),
                ),
              if (controller.speed != 1 || controller.pitch != 1)
                TextButton(
                  onPressed: () => _showPlaybackSheet(context, controller),
                  child: Text('${controller.speed.toStringAsFixed(2)}×'),
                )
              else
                IconButton(
                  tooltip: 'Speed and pitch',
                  onPressed: () => _showPlaybackSheet(context, controller),
                  icon: const Icon(Icons.speed_rounded),
                ),
              if (controller.sleepRemaining case final left?
                  when controller.sleepTimerOn)
                TextButton.icon(
                  onPressed: () => _showSleepSheet(context, controller),
                  icon: const Icon(Icons.bedtime_rounded, size: 18),
                  label: Text(_clockLabel(left)),
                )
              else
                IconButton(
                  tooltip: 'Sleep timer',
                  onPressed: () => _showSleepSheet(context, controller),
                  icon: const Icon(Icons.bedtime_outlined),
                ),
              IconButton(
                tooltip: 'Queue',
                onPressed: () => showQueueSheet(context, controller),
                icon: Badge.count(
                  count: controller.upcomingQueue.length,
                  isLabelVisible: controller.upcomingQueue.isNotEmpty,
                  child: const Icon(Icons.queue_music_rounded),
                ),
              ),
            ],
          ),
          body: SafeArea(top: false, child: body),
        ),
      ],
    );
  }
}

/// Bars that move with what the player is outputting, from Android's visualizer.
class _VisualizerStrip extends StatefulWidget {
  const _VisualizerStrip({required this.controller});

  final PlayerController controller;

  @override
  State<_VisualizerStrip> createState() => _VisualizerStripState();
}

class _VisualizerStripState extends State<_VisualizerStrip> {
  StreamSubscription<int?>? _session;
  StreamSubscription<List<double>>? _levels;
  List<double> _bands = const [];

  @override
  void initState() {
    super.initState();
    // The session changes when the player rebuilds its output; follow it.
    _session = widget.controller.player.androidAudioSessionIdStream.listen((
      id,
    ) {
      _levels?.cancel();
      _levels = id == null
          ? null
          : MusicLibrary.visualizer(id).listen(
              (bands) => setState(() {
                // Falls slowly and jumps up fast, so bars don't flicker.
                _bands = [
                  for (var i = 0; i < bands.length; i++)
                    math.max(
                      bands[i],
                      i < _bands.length ? _bands[i] * 0.8 : 0.0,
                    ),
                ];
              }),
              onError: (Object _) {},
            );
    });
  }

  @override
  void dispose() {
    _session?.cancel();
    _levels?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 48,
      width: double.infinity,
      child: CustomPaint(painter: _BandsPainter(_bands, _fg(context, 0.7))),
    );
  }
}

class _BandsPainter extends CustomPainter {
  const _BandsPainter(this.bands, this.color);

  final List<double> bands;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (bands.isEmpty) return;
    final step = size.width / bands.length;
    final paint = Paint()
      ..color = color
      ..strokeWidth = step * 0.55
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < bands.length; i++) {
      final x = step * (i + 0.5);
      final height = math.max(2.0, bands[i] * size.height);
      canvas.drawLine(
        Offset(x, size.height),
        Offset(x, size.height - height),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_BandsPainter oldDelegate) =>
      oldDelegate.bands != bands || oldDelegate.color != color;
}

/// Lyrics alone, full screen, over the blurred cover.
class _LyricsScreen extends StatelessWidget {
  const _LyricsScreen({required this.controller});

  final PlayerController controller;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final song = controller.currentSong;
        if (song == null) return const SizedBox.shrink();
        return Stack(
          children: [
            Positioned.fill(
              child: _PlayerBackdrop(
                song: song,
                background: PlayerBackground.blurredArt,
              ),
            ),
            Scaffold(
              appBar: AppBar(
                title: Text(song.title, overflow: TextOverflow.ellipsis),
              ),
              body: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(24, 8, 24, 40),
                child: ThemedPart(
                  ThemePart.lyrics,
                  child: _LyricsPanel(controller: controller, song: song),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// What sits behind the player: plain, tinted by the cover, or the blurred cover.
class _PlayerBackdrop extends StatelessWidget {
  const _PlayerBackdrop({required this.song, required this.background});

  final Song song;
  final PlayerBackground background;

  @override
  Widget build(BuildContext context) {
    switch (background) {
      case PlayerBackground.theme:
        return ColoredBox(color: Theme.of(context).colorScheme.surface);
      case PlayerBackground.black:
        return const ColoredBox(color: Colors.black);
      case _:
    }
    return FutureBuilder<Uint8List?>(
      future: MusicLibrary().loadThumbnail(song, 256),
      builder: (context, art) {
        final bytes = art.data;
        if (bytes == null) return const ColoredBox(color: Colors.black);
        if (background == PlayerBackground.blurredArt) {
          return Stack(
            fit: StackFit.expand,
            children: [
              ImageFiltered(
                imageFilter: ui.ImageFilter.blur(sigmaX: 40, sigmaY: 40),
                child: Image.memory(
                  bytes,
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                ),
              ),
              // Darkened, so white text stays readable on light covers.
              const ColoredBox(color: Color(0x99000000)),
            ],
          );
        }
        return FutureBuilder<Color?>(
          future: albumColor(song.id, bytes),
          builder: (context, picked) {
            // Kept dark, so white text stays readable on light covers.
            final hsl = HSLColor.fromColor(picked.data ?? Colors.black);
            final tint = hsl
                .withLightness(math.min(hsl.lightness, 0.3))
                .toColor();
            return AnimatedContainer(
              duration: const Duration(milliseconds: 400),
              decoration: BoxDecoration(
                gradient: background == PlayerBackground.gradient
                    ? LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [tint, Colors.black],
                        stops: const [0, 0.75],
                      )
                    : null,
                color: background == PlayerBackground.gradient ? null : tint,
              ),
            );
          },
        );
      },
    );
  }
}

/// Spins its round [child] like a record while the song plays.
class _SpinningRecord extends StatefulWidget {
  const _SpinningRecord({required this.controller, required this.child});

  final PlayerController controller;
  final Widget child;

  @override
  State<_SpinningRecord> createState() => _SpinningRecordState();
}

class _SpinningRecordState extends State<_SpinningRecord>
    with SingleTickerProviderStateMixin {
  late final _spin = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 20),
  );
  StreamSubscription<bool>? _playing;

  @override
  void initState() {
    super.initState();
    _playing = widget.controller.player.playingStream.listen(
      (playing) => playing ? _spin.repeat() : _spin.stop(),
    );
  }

  @override
  void dispose() {
    _playing?.cancel();
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        color: Color(0xFF111111),
        boxShadow: [BoxShadow(color: Colors.black54, blurRadius: 24)],
      ),
      child: RotationTransition(
        turns: _spin,
        child: Stack(
          alignment: Alignment.center,
          children: [
            widget.child,
            // The record's spindle hole.
            Container(
              width: 18,
              height: 18,
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                color: Color(0xFF111111),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Shuffle, previous, play, next and repeat, drawn in the chosen [style].
class _PlayerControls extends StatelessWidget {
  const _PlayerControls({
    required this.controller,
    required this.style,
    required this.wide,
  });

  final PlayerController controller;
  final ControlStyle style;
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final playing = controller.player.playing;
    final playIcon = Icon(
      playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
    );
    final shuffle = IconButton(
      tooltip: controller.smartShuffle.enabled ? 'Smart shuffle' : 'Shuffle',
      color: _fg(context, controller.shuffleEnabled ? 1 : 0.54),
      onPressed: controller.toggleShuffle,
      icon: const Icon(Icons.shuffle_rounded),
    );
    final repeat = IconButton(
      tooltip: 'Repeat',
      color: _fg(
        context,
        controller.player.loopMode != LoopMode.off ? 1 : 0.54,
      ),
      onPressed: controller.cycleLoopMode,
      icon: Icon(
        controller.player.loopMode == LoopMode.one
            ? Icons.repeat_one_rounded
            : Icons.repeat_rounded,
      ),
    );
    const previousIcon = Icon(Icons.skip_previous_rounded);
    const nextIcon = Icon(Icons.skip_next_rounded);
    final playTip = playing ? 'Pause' : 'Play';

    if (style == ControlStyle.pills) {
      final height = wide ? 48.0 : 64.0;
      Widget pill(Widget button, {int flex = 1}) => Expanded(
        flex: flex,
        child: SizedBox(height: height, child: button),
      );
      return Row(
        children: [
          shuffle,
          pill(
            FilledButton.tonal(
              onPressed: controller.previous,
              child: previousIcon,
            ),
          ),
          const SizedBox(width: 8),
          pill(
            flex: 2,
            Tooltip(
              message: playTip,
              child: FilledButton(
                onPressed: controller.togglePlay,
                child: IconTheme.merge(
                  data: const IconThemeData(size: 36),
                  child: playIcon,
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          pill(FilledButton.tonal(onPressed: controller.next, child: nextIcon)),
          repeat,
        ],
      );
    }

    final (Widget previous, Widget play, Widget next) = switch (style) {
      ControlStyle.circles => (
        IconButton.outlined(
          tooltip: 'Previous',
          onPressed: controller.previous,
          iconSize: 30,
          icon: previousIcon,
        ),
        IconButton.filled(
          tooltip: playTip,
          onPressed: controller.togglePlay,
          padding: EdgeInsets.all(wide ? 10 : 20),
          iconSize: 40,
          icon: playIcon,
        ),
        IconButton.outlined(
          tooltip: 'Next',
          onPressed: controller.next,
          iconSize: 30,
          icon: nextIcon,
        ),
      ),
      ControlStyle.bigMinimal => (
        IconButton(
          tooltip: 'Previous',
          onPressed: controller.previous,
          iconSize: 48,
          icon: previousIcon,
        ),
        IconButton(
          tooltip: playTip,
          onPressed: controller.togglePlay,
          iconSize: wide ? 56 : 76,
          icon: playIcon,
        ),
        IconButton(
          tooltip: 'Next',
          onPressed: controller.next,
          iconSize: 48,
          icon: nextIcon,
        ),
      ),
      _ => (
        IconButton(
          tooltip: 'Previous',
          onPressed: controller.previous,
          iconSize: 34,
          icon: previousIcon,
        ),
        IconButton.filled(
          tooltip: playTip,
          onPressed: controller.togglePlay,
          padding: EdgeInsets.all(wide ? 10 : 18),
          iconSize: 38,
          icon: playIcon,
        ),
        IconButton(
          tooltip: 'Next',
          onPressed: controller.next,
          iconSize: 34,
          icon: nextIcon,
        ),
      ),
    };
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [shuffle, previous, play, next, repeat],
    );
  }
}

/// The phone's media volume, not the player's, which levelling and the sleep
/// timer's fade already use.
class _VolumeSlider extends StatefulWidget {
  const _VolumeSlider();

  @override
  State<_VolumeSlider> createState() => _VolumeSliderState();
}

class _VolumeSliderState extends State<_VolumeSlider> {
  // shortcut: read once when shown, so the hardware buttons' changes appear
  // only next time; listen to volume changes if that matters.
  double? _volume;

  @override
  void initState() {
    super.initState();
    MusicLibrary.mediaVolume().then((value) {
      if (mounted) setState(() => _volume = value);
    });
  }

  @override
  Widget build(BuildContext context) {
    final volume = _volume;
    if (volume == null) return const SizedBox(height: 48);
    return Row(
      children: [
        Icon(Icons.volume_down_rounded, color: _fg(context, 0.54)),
        Expanded(
          child: Slider(
            value: volume,
            onChanged: (value) {
              setState(() => _volume = value);
              MusicLibrary.setMediaVolume(value);
            },
          ),
        ),
        Icon(Icons.volume_up_rounded, color: _fg(context, 0.54)),
      ],
    );
  }
}

/// The file's format and audio details, and any volume levelling applied.
class _QualityLabel extends StatelessWidget {
  const _QualityLabel({
    required this.controller,
    required this.song,
    this.alignment = Alignment.centerLeft,
  });

  final AlignmentGeometry alignment;

  final PlayerController controller;
  final Song song;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Map<String, Object?>>(
      future: MusicLibrary().loadAudioInfo(song),
      builder: (context, snapshot) {
        final info = snapshot.connectionState == ConnectionState.done
            ? snapshot.data ?? const <String, Object?>{}
            : const <String, Object?>{};
        final gain = controller.levelGain;
        return Align(
          alignment: alignment,
          child: Text(
            [
              qualityLabel(song.format, info),
              if (gain != null)
                '${gain > 0 ? '+' : ''}${gain.toStringAsFixed(1)} dB',
            ].join(' · '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: _fg(context, 0.54), fontSize: 11),
          ),
        );
      },
    );
  }
}

/// Lyrics below the player controls; synced (LRC) lyrics follow playback.
class _LyricsPanel extends StatefulWidget {
  const _LyricsPanel({required this.controller, required this.song});

  final PlayerController controller;
  final Song song;

  @override
  State<_LyricsPanel> createState() => _LyricsPanelState();
}

class _LyricsPanelState extends State<_LyricsPanel> {
  final _headerKey = GlobalKey();
  late Future<List<LyricLine>> _lines;
  List<GlobalKey> _keys = const [];
  int _active = -1;
  bool _downloading = false;

  /// How much later than their timestamps the lines are shown; saved per song.
  Duration _offset = Duration.zero;

  void _shift(int milliseconds) {
    setState(() => _offset += Duration(milliseconds: milliseconds));
    SettingsStore().saveLyricsOffset(widget.song, _offset);
  }

  /// Latin letters under each line, while they are shown.
  List<String>? _latin;
  bool _romanizing = false;

  /// Lines ticked for a shared card; null when not picking.
  Set<int>? _picked;

  Future<void> _romanize(List<LyricLine> lines) async {
    if (_latin != null) {
      setState(() => _latin = null);
      return;
    }
    final song = widget.song;
    final texts = [for (final line in lines) line.text];
    setState(() => _romanizing = true);
    List<String>? latin;
    String? message;
    try {
      latin = await MusicLibrary().romanize(texts);
      if (latin == null) {
        message = 'Showing Latin letters needs Android 10 or newer.';
      } else if (listEquals(latin, texts)) {
        latin = null;
        message = 'These lyrics are already in Latin letters.';
      }
    } catch (_) {
      message = 'Could not convert these lyrics.';
    }
    if (!mounted) return;
    setState(() {
      _romanizing = false;
      if (widget.song.id == song.id) _latin = latin;
    });
    if (message != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  void _pickLine(int index) {
    final picked = _picked!;
    final fits = togglePickedLine(picked, index);
    setState(() {});
    if (!fits) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('A card fits $maxPickedLines lines.')),
        );
    }
  }

  Future<void> _showCard(List<LyricLine> lines) async {
    final picked = _picked!.toList()..sort();
    await showDialog<void>(
      context: context,
      builder: (_) => _LyricsCardDialog(
        song: widget.song,
        lines: [for (final i in picked) lines[i].text],
      ),
    );
    if (mounted) setState(() => _picked = null);
  }

  /// English under each line, while the translation is shown.
  List<String>? _english;
  bool _translating = false;

  /// Shows English under each line, or hides it again.
  Future<void> _translate(List<LyricLine> lines) async {
    if (_english != null) {
      setState(() => _english = null);
      return;
    }
    final song = widget.song;
    setState(() => _translating = true);
    List<String>? english;
    String? message;
    try {
      final library = MusicLibrary();
      // A saved translation first: no model work, nothing downloaded.
      final saved = await library.loadStoredTranslation(song);
      english = saved == null ? null : readTranslation(lines, saved);
      if (english == null) {
        final result = await translateLyrics(lines);
        english = result.english;
        if (english != null) {
          await library.saveTranslation(song, translationLrc(lines, english));
        }
        message = switch (result.reason) {
          NoTranslation.english => 'These lyrics are already in English.',
          NoTranslation.romanized =>
            'These lyrics are written in Latin letters (like romaji), which '
                'cannot be translated on the phone.',
          NoTranslation.unknownLanguage =>
            'Could not tell which language these lyrics are in.',
          null => null,
        };
      }
    } catch (_) {
      message =
          'Translation failed. The first time, each language needs internet '
          'to download (about 30 MB).';
    }
    if (!mounted) return;
    setState(() {
      _translating = false;
      if (widget.song.id == song.id) _english = english;
    });
    if (message != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> _edit(List<LyricLine> lines) async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => LyricsEditorPage(
          song: widget.song,
          controller: widget.controller,
          lines: lines,
        ),
      ),
    );
    if (saved == true && mounted) setState(_load);
  }

  /// Looks the song up on the lyrics sites and shows what it finds.
  Future<void> _download() async {
    final song = widget.song;
    setState(() => _downloading = true);
    String? message;
    try {
      final lyrics = await fetchLyrics(song);
      if (lyrics == null) {
        message = 'No lyrics found for this song.';
      } else {
        await MusicLibrary().saveDownloadedLyrics(song, lyrics);
      }
    } catch (_) {
      message = 'Could not reach the lyrics sites. Check your connection.';
    }
    if (!mounted) return;
    setState(() {
      _downloading = false;
      if (message == null && widget.song.id == song.id) _load();
    });
    if (message != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(_LyricsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.song.id != widget.song.id) _load();
  }

  void _load() {
    _active = -1;
    _english = null;
    _latin = null;
    _picked = null;
    late final Future<List<LyricLine>> lines;
    lines =
        (
          MusicLibrary().loadLyrics(widget.song),
          SettingsStore().loadLyricsOffset(widget.song),
        ).wait.then((loaded) {
          final (raw, offset) = loaded;
          final parsed = raw == null ? const <LyricLine>[] : parseLyrics(raw);
          // An older load finishing last (shuffle can switch songs and back) must
          // not replace the keys or offset of the lines on screen.
          if (identical(_lines, lines)) {
            _keys = List.generate(parsed.length, (_) => GlobalKey());
            _offset = offset;
          }
          return parsed;
        });
    _lines = lines;
  }

  /// Scrolls the page to keep the active line near the top third, but only once
  /// the user has scrolled down to the lyrics and is not touching the screen.
  void _reveal(int index) {
    final position = Scrollable.maybeOf(context)?.position;
    final line = _keys[index].currentContext?.findRenderObject();
    final header = _headerKey.currentContext?.findRenderObject();
    if (position == null || line == null || header == null) return;
    if (position.isScrollingNotifier.value) return;
    final viewport = RenderAbstractViewport.of(line);
    final lyricsTop = viewport.getOffsetToReveal(header, 0).offset;
    if (position.pixels < lyricsTop - position.viewportDimension / 2) return;
    final target = viewport.getOffsetToReveal(line, 0.3).offset;
    position.animateTo(
      target.clamp(position.minScrollExtent, position.maxScrollExtent),
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<LyricLine>>(
      future: _lines,
      builder: (context, snapshot) {
        // FutureBuilder keeps the previous song's lines while the next loads.
        final lines = snapshot.connectionState == ConnectionState.done
            ? snapshot.data
            : null;
        if (lines == null) return const SizedBox(height: 48);
        if (lines.isEmpty) {
          return Row(
            children: [
              Expanded(
                child: Text(
                  'No lyrics found for this song',
                  style: TextStyle(color: _fg(context, 0.38), fontSize: 12),
                ),
              ),
              TextButton.icon(
                onPressed: _downloading ? null : _download,
                icon: _downloading
                    ? const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.download_rounded, size: 18),
                label: const Text('Download lyrics'),
              ),
              IconButton(
                tooltip: 'Write lyrics',
                onPressed: () => _edit(lines),
                icon: const Icon(Icons.edit_note_rounded),
              ),
            ],
          );
        }
        final synced = lines.first.time != null;
        return StreamBuilder<Duration>(
          stream: synced
              ? widget.controller.player.positionStream
              : const Stream.empty(),
          builder: (context, position) {
            final active = synced
                ? activeLyricIndex(
                    lines,
                    (position.data ?? Duration.zero) - _offset,
                  )
                : -1;
            if (active != _active) {
              _active = active;
              if (active >= 0) {
                WidgetsBinding.instance.addPostFrameCallback(
                  (_) => _reveal(active),
                );
              }
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      'LYRICS',
                      key: _headerKey,
                      style: const TextStyle(fontSize: 12, letterSpacing: 2.4),
                    ),
                    const Spacer(),
                    if (synced) ...[
                      IconButton(
                        tooltip: 'Lyrics earlier',
                        visualDensity: VisualDensity.compact,
                        onPressed: () => _shift(-500),
                        icon: const Icon(Icons.remove_rounded, size: 18),
                      ),
                      Text(
                        '${_offset.isNegative ? '' : '+'}'
                        '${(_offset.inMilliseconds / 1000).toStringAsFixed(1)}s',
                        style: const TextStyle(fontSize: 12),
                      ),
                      IconButton(
                        tooltip: 'Lyrics later',
                        visualDensity: VisualDensity.compact,
                        onPressed: () => _shift(500),
                        icon: const Icon(Icons.add_rounded, size: 18),
                      ),
                    ],
                  ],
                ),
                if (_picked case final picked?)
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Tap up to $maxPickedLines lines',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                      TextButton(
                        onPressed: () => setState(() => _picked = null),
                        child: const Text('Cancel'),
                      ),
                      TextButton(
                        onPressed: picked.isEmpty
                            ? null
                            : () => _showCard(lines),
                        child: const Text('Next'),
                      ),
                    ],
                  )
                else
                  Wrap(
                    children: [
                      TextButton.icon(
                        onPressed: _translating
                            ? null
                            : () => _translate(lines),
                        icon: _translating
                            ? const SizedBox.square(
                                dimension: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.translate_rounded, size: 18),
                        label: Text(
                          _translating
                              ? 'Translating...'
                              : _english == null
                              ? 'Translate'
                              : 'Original only',
                        ),
                      ),
                      if (Theme.of(context).platform ==
                          TargetPlatform.android) ...[
                        TextButton.icon(
                          onPressed: _romanizing
                              ? null
                              : () => _romanize(lines),
                          icon: const Icon(Icons.abc_rounded, size: 18),
                          label: Text(
                            _latin == null ? 'Latin letters' : 'Hide letters',
                          ),
                        ),
                        TextButton.icon(
                          onPressed: () => setState(() => _picked = {}),
                          icon: const Icon(Icons.ios_share_rounded, size: 18),
                          label: const Text('Share'),
                        ),
                      ],
                      TextButton.icon(
                        onPressed: () => _edit(lines),
                        icon: const Icon(Icons.edit_note_rounded, size: 18),
                        label: Text(synced ? 'Edit' : 'Edit and time'),
                      ),
                    ],
                  ),
                const SizedBox(height: 16),
                for (var i = 0; i < lines.length; i++)
                  InkWell(
                    key: _keys[i],
                    onTap: _picked != null
                        ? () => _pickLine(i)
                        : lines[i].time == null
                        ? null
                        : () => widget.controller.player.seek(
                            Duration(
                              milliseconds: math.max(
                                0,
                                (lines[i].time! + _offset).inMilliseconds,
                              ),
                            ),
                          ),
                    child: Container(
                      // Short lines are easy to miss when picking by text width.
                      width: _picked == null ? null : double.infinity,
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      color: _picked?.contains(i) ?? false
                          ? _fg(context, 0.24)
                          : null,
                      child: AnimatedDefaultTextStyle(
                        duration: const Duration(milliseconds: 250),
                        style: TextStyle(
                          fontFamily:
                              ThemedPart.styleOf(
                                context,
                                ThemePart.lyrics,
                              )?.font ??
                              'JetBrainsMonoNF',
                          fontSize: 20,
                          height: 1.35,
                          fontWeight: i == active
                              ? FontWeight.w700
                              : FontWeight.w400,
                          color: !synced || i == active
                              ? _fg(context)
                              : i < active
                              ? _fg(context, 0.54)
                              : _fg(context, 0.30),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(lines[i].text.isEmpty ? '♪' : lines[i].text),
                            if (_latin?[i] case final latin?
                                when latin != lines[i].text)
                              Text(
                                latin,
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w400,
                                ),
                              ),
                            if (_english?[i] case final english?
                                when english.isNotEmpty)
                              Text(
                                english,
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w400,
                                  fontStyle: FontStyle.italic,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                // Room for the last lines to scroll up to the reading position.
                SizedBox(height: MediaQuery.sizeOf(context).height * 0.35),
              ],
            );
          },
        );
      },
    );
  }
}

/// Preview of a shareable card with the picked lyrics.
class _LyricsCardDialog extends StatefulWidget {
  const _LyricsCardDialog({required this.song, required this.lines});

  final Song song;
  final List<String> lines;

  @override
  State<_LyricsCardDialog> createState() => _LyricsCardDialogState();
}

class _LyricsCardDialogState extends State<_LyricsCardDialog> {
  final _cardKey = GlobalKey();
  bool _sharing = false;

  Future<void> _share() async {
    setState(() => _sharing = true);
    try {
      final card =
          _cardKey.currentContext!.findRenderObject() as RenderRepaintBoundary;
      final image = await card.toImage(pixelRatio: 3);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      await MusicLibrary().shareImage(png!.buffer.asUint8List());
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (!mounted) return;
      setState(() => _sharing = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not share the card.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final song = widget.song;
    return Dialog(
      insetPadding: const EdgeInsets.all(20),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            RepaintBoundary(
              key: _cardKey,
              child: ColoredBox(
                color: const Color(0xFF0D0D0D),
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final line in widget.lines)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Text(
                            line.isEmpty ? '♪' : line,
                            style: const TextStyle(
                              // The card is dark in every theme.
                              color: Colors.white,
                              fontSize: 20,
                              height: 1.35,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          _DeviceArtwork(song: song, size: 48),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  song.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(color: Colors.white),
                                ),
                                Text(
                                  song.artist,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white54,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
            OverflowBar(
              alignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Cancel'),
                ),
                TextButton.icon(
                  onPressed: _sharing ? null : _share,
                  icon: const Icon(Icons.ios_share_rounded, size: 18),
                  label: const Text('Share'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// The player's text and icon color, at [alpha]; follows the player theme.
Color _fg(BuildContext context, [double alpha = 1]) =>
    Theme.of(context).colorScheme.onSurface.withValues(alpha: alpha);

class _DeviceArtwork extends StatelessWidget {
  const _DeviceArtwork({
    required this.song,
    required this.size,
    this.shape = ArtShape.square,
  });

  final Song song;
  final double size;
  final ArtShape shape;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final pixels = (size * MediaQuery.devicePixelRatioOf(context)).round();
    return ValueListenableBuilder(
      valueListenable: MusicLibrary.artworkChanged,
      builder: (context, _, _) => FutureBuilder<Uint8List?>(
        // Sized thumbnail: MediaStore caches it, unlike the full embedded image.
        future: MusicLibrary().loadThumbnail(song, pixels),
        builder: (context, snapshot) {
          final bytes = snapshot.data;
          return _shaped(
            shape,
            size,
            colors,
            bytes == null
                ? Icon(
                    Icons.album_outlined,
                    color: colors.onSurfaceVariant,
                    size: size * 0.24,
                  )
                : Image.memory(
                    bytes,
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    cacheWidth: pixels,
                  ),
          );
        },
      ),
    );
  }
}

class _WaveformSeekBar extends StatelessWidget {
  const _WaveformSeekBar({
    required this.controller,
    required this.song,
    this.height = 72,
  });

  final PlayerController controller;
  final Song song;
  final double height;

  String _label(Duration duration) {
    final minutes = duration.inMinutes;
    final seconds = duration.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: lookOptions,
      builder: (context, look, _) => FutureBuilder<List<double>?>(
        future: MusicLibrary.waveform(song, 72),
        builder: (context, bars) => StreamBuilder<Duration>(
          stream: controller.player.positionStream,
          builder: (context, snapshot) {
            final duration = controller.player.duration ?? song.duration;
            final position = snapshot.data ?? Duration.zero;
            final max = math.max(1, duration.inMilliseconds).toDouble();
            final value = position.inMilliseconds
                .clamp(0, max.toInt())
                .toDouble();
            final progress = value / max;
            return Column(
              children: [
                SizedBox(
                  height: height,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Positioned.fill(
                        child: CustomPaint(
                          painter: _WaveformPainter(
                            style: look.seekBar,
                            color: Theme.of(context).colorScheme.onSurface,
                            phase: position.inMilliseconds / 1000 * 2 * math.pi,
                            // Shaped stand-in until the real bars are decoded.
                            // FutureBuilder still holds the previous song's meanwhile.
                            peaks:
                                (bars.connectionState == ConnectionState.done
                                    ? bars.data
                                    : null) ??
                                waveformPeaks(song.id, 72),
                            progress: progress,
                          ),
                        ),
                      ),
                      Positioned.fill(
                        child: SliderTheme(
                          data: SliderTheme.of(context).copyWith(
                            activeTrackColor: Colors.transparent,
                            inactiveTrackColor: Colors.transparent,
                            trackHeight: 0,
                            thumbColor: Theme.of(context).colorScheme.onSurface,
                            thumbShape: const RoundSliderThumbShape(
                              enabledThumbRadius: 4,
                            ),
                            overlayColor: Theme.of(context)
                                .colorScheme
                                .onSurface
                                .withValues(alpha: 0.12),
                          ),
                          child: Slider(
                            // No inset, so the dot spans the same width as the waveform bars.
                            padding: EdgeInsets.zero,
                            value: value,
                            max: max,
                            onChanged: (next) => controller.player.seek(
                              Duration(milliseconds: next.round()),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      _label(position),
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                    Text(
                      _label(duration),
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _WaveformPainter extends CustomPainter {
  const _WaveformPainter({
    required this.style,
    required this.peaks,
    required this.progress,
    this.color = Colors.white,
    this.phase = 0,
  });

  final SeekBarStyle style;
  final List<double> peaks;
  final double progress;
  final Color color;

  /// Shifts the squiggle; follows the play position, so it moves only while playing.
  final double phase;

  @override
  void paint(Canvas canvas, Size size) {
    final spacing = size.width / peaks.length;
    final mid = size.height / 2;
    final played = size.width * progress;
    final rest = color.withValues(alpha: 0.24);
    // Draws the shape twice, clipped at the playhead: played part, then the rest.
    void split(void Function(Paint paint) draw) {
      for (final (from, to, paintColor) in [
        (0.0, played, color),
        (played, size.width, rest),
      ]) {
        canvas.save();
        canvas.clipRect(Rect.fromLTRB(from, 0, to, size.height));
        draw(Paint()..color = paintColor);
        canvas.restore();
      }
    }

    void bars({required bool fromBottom}) => split((paint) {
      paint
        ..strokeWidth = math.max(1, spacing * 0.42)
        ..strokeCap = StrokeCap.round;
      for (var index = 0; index < peaks.length; index++) {
        final x = spacing * (index + 0.5);
        final height = peaks[index] * size.height;
        canvas.drawLine(
          Offset(x, fromBottom ? size.height : mid - height / 2),
          Offset(x, fromBottom ? size.height - height : mid + height / 2),
          paint,
        );
      }
    });

    switch (style) {
      case SeekBarStyle.bars:
        bars(fromBottom: false);
      case SeekBarStyle.mirrorBars:
        bars(fromBottom: true);
      case SeekBarStyle.wave:
        // Curves through the midpoints between bar tops, mirrored below.
        final top = [
          Offset(0, mid),
          for (var index = 0; index < peaks.length; index++)
            Offset(spacing * (index + 0.5), mid - peaks[index] * mid),
          Offset(size.width, mid),
        ];
        final bottom = [
          for (final point in top.reversed)
            Offset(point.dx, 2 * mid - point.dy),
        ];
        final path = Path()..moveTo(0, mid);
        for (final points in [top, bottom]) {
          for (var index = 1; index < points.length; index++) {
            final a = points[index - 1];
            final b = points[index];
            path.quadraticBezierTo(
              a.dx,
              a.dy,
              (a.dx + b.dx) / 2,
              (a.dy + b.dy) / 2,
            );
          }
          path.lineTo(points.last.dx, points.last.dy);
        }
        path.close();
        split((paint) => canvas.drawPath(path, paint));
      case SeekBarStyle.dots:
        split((paint) {
          for (var index = 0; index < peaks.length; index++) {
            final radius = spacing * (0.12 + 0.33 * peaks[index]);
            canvas.drawCircle(
              Offset(spacing * (index + 0.5), mid),
              radius,
              paint,
            );
          }
        });
      case SeekBarStyle.line:
        split((paint) {
          paint
            ..strokeWidth = 3
            ..strokeCap = StrokeCap.round;
          canvas.drawLine(
            Offset(1.5, mid),
            Offset(size.width - 1.5, mid),
            paint,
          );
        });
      case SeekBarStyle.squiggle:
        final stroke = Paint()
          ..strokeWidth = 4
          ..strokeCap = StrokeCap.round
          ..style = PaintingStyle.stroke;
        final amplitude = math.min(mid * 0.5, 5.0);
        final wave = Path()..moveTo(2, mid + amplitude * math.sin(phase));
        for (var x = 2.0; x <= played; x += 2) {
          wave.lineTo(
            x,
            mid + amplitude * math.sin(x / 30 * 2 * math.pi + phase),
          );
        }
        canvas.drawPath(wave, stroke..color = color);
        if (played < size.width - 2) {
          canvas.drawLine(
            Offset(math.max(played + 6, 2), mid),
            Offset(size.width - 2, mid),
            stroke..color = rest,
          );
        }
      case SeekBarStyle.pill:
        final thickness = math.min(14.0, size.height * 0.4);
        split(
          (paint) => canvas.drawRRect(
            RRect.fromRectAndRadius(
              Rect.fromCenter(
                center: Offset(size.width / 2, mid),
                width: size.width,
                height: thickness,
              ),
              Radius.circular(thickness / 2),
            ),
            paint,
          ),
        );
      case SeekBarStyle.segments:
        const count = 32;
        final step = size.width / count;
        final height = math.min(12.0, size.height * 0.35);
        for (var index = 0; index < count; index++) {
          final rect = Rect.fromLTWH(
            step * index + step * 0.15,
            mid - height / 2,
            step * 0.7,
            height,
          );
          canvas.drawRRect(
            RRect.fromRectAndRadius(rect, const Radius.circular(2)),
            Paint()..color = rect.center.dx <= played ? color : rest,
          );
        }
    }
  }

  @override
  bool shouldRepaint(_WaveformPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.peaks != peaks ||
      oldDelegate.style != style ||
      oldDelegate.color != color ||
      oldDelegate.phase != phase;
}

class _LibraryMessage extends StatelessWidget {
  const _LibraryMessage({
    required this.icon,
    required this.title,
    required this.message,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final String title;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 54, color: Theme.of(context).colorScheme.primary),
          const SizedBox(height: 18),
          Text(
            title,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleLarge
                ?.copyWith(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          Text(
            message,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          if (onAction != null) ...[
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: onAction,
              icon: const Icon(Icons.refresh_rounded),
              label: Text(actionLabel!),
            ),
          ],
        ],
      ),
    );
  }
}

class NovaDrawer extends StatelessWidget {
  const NovaDrawer({
    super.key,
    required this.onTracks,
    required this.onAlbums,
    required this.onArtists,
    required this.onFolders,
    required this.onPlaylists,
    required this.onSmartPlaylists,
    required this.onStats,
    required this.onAudiobooks,
    required this.onQueue,
    required this.onSettings,
  });

  final VoidCallback onTracks;
  final VoidCallback onAlbums;
  final VoidCallback onArtists;
  final VoidCallback onFolders;
  final VoidCallback onPlaylists;
  final VoidCallback onSmartPlaylists;
  final VoidCallback onStats;
  final VoidCallback onAudiobooks;
  final VoidCallback onQueue;
  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context) {
    return Drawer(
      shape: const RoundedRectangleBorder(),
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 28, 24, 32),
              child: const Align(
                alignment: Alignment.centerLeft,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'NOVA',
                      style: TextStyle(fontSize: 22, letterSpacing: 5),
                    ),
                    SizedBox(height: 6),
                    Text(
                      'LOCAL MUSIC PLAYER',
                      style: TextStyle(fontSize: 10, letterSpacing: 1.6),
                    ),
                  ],
                ),
              ),
            ),
            _DrawerItem(
              icon: Icons.music_note_rounded,
              label: 'My Tracks',
              onTap: onTracks,
            ),
            _DrawerItem(
              icon: Icons.album_rounded,
              label: 'Albums',
              onTap: onAlbums,
            ),
            _DrawerItem(
              icon: Icons.person_rounded,
              label: 'Artists',
              onTap: onArtists,
            ),
            _DrawerItem(
              icon: Icons.folder_rounded,
              label: 'Folders',
              onTap: onFolders,
            ),
            _DrawerItem(
              icon: Icons.library_music_rounded,
              label: 'My Playlists',
              onTap: onPlaylists,
            ),
            _DrawerItem(
              icon: Icons.auto_awesome_rounded,
              label: 'Smart Playlists',
              onTap: onSmartPlaylists,
            ),
            _DrawerItem(
              icon: Icons.menu_book_rounded,
              label: 'Audiobooks',
              onTap: onAudiobooks,
            ),
            _DrawerItem(
              icon: Icons.queue_music_rounded,
              label: 'Queue',
              onTap: onQueue,
            ),
            _DrawerItem(
              icon: Icons.insights_rounded,
              label: 'Your Stats',
              onTap: onStats,
            ),
            const Spacer(),
            const Divider(height: 1),
            _DrawerItem(
              icon: Icons.settings_rounded,
              label: 'Settings',
              onTap: onSettings,
            ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }
}

class _DrawerItem extends StatelessWidget {
  const _DrawerItem({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      minTileHeight: 54,
      contentPadding: const EdgeInsets.symmetric(horizontal: 24),
      leading: Icon(icon, size: 21),
      title: Text(
        label.toUpperCase(),
        style: const TextStyle(fontSize: 12, letterSpacing: 1.2),
      ),
      onTap: onTap,
    );
  }
}

class AlbumsPage extends StatelessWidget {
  const AlbumsPage({super.key, required this.songs, required this.player});

  final List<Song> songs;
  final PlayerController player;

  @override
  Widget build(BuildContext context) {
    return _GroupedLibraryPage(
      title: 'Albums',
      groups: groupSongs(
        songs,
        (song) => '${song.album}\u0000${song.albumArtist}',
      ).map((album, tracks) => MapEntry(album, inTrackOrder(tracks))),
      player: player,
      albumOrder: true,
      name: (tracks) => tracks.first.album,
      detail: (tracks) => tracks.first.albumArtist,
    );
  }
}

class ArtistsPage extends StatelessWidget {
  const ArtistsPage({super.key, required this.songs, required this.player});

  final List<Song> songs;
  final PlayerController player;

  @override
  Widget build(BuildContext context) {
    return _GroupedLibraryPage(
      title: 'Artists',
      groups: groupSongs(songs, (song) => song.artist),
      player: player,
      albumOrder: true,
      artistStats: true,
      detail: (tracks) {
        final albums = tracks
            .map((song) => (song.album, song.albumArtist))
            .toSet()
            .length;
        return '$albums ${albums == 1 ? 'album' : 'albums'}';
      },
    );
  }
}

/// Songs by the folder their file is in. Each folder lists only its own
/// files.
// shortcut: a flat list of folder paths, not a tree; nest them if libraries
// with deep folder structures need it.
class FoldersPage extends StatelessWidget {
  const FoldersPage({super.key, required this.songs, required this.player});

  final List<Song> songs;
  final PlayerController player;

  @override
  Widget build(BuildContext context) {
    return _GroupedLibraryPage(
      title: 'Folders',
      groups: groupSongs(
        songs,
        (song) => song.folder.isEmpty ? 'Unknown folder' : song.folder,
      ),
      player: player,
      detail: (tracks) => _trackCount(tracks.length),
    );
  }
}

class _GroupedLibraryPage extends StatefulWidget {
  const _GroupedLibraryPage({
    required this.title,
    required this.groups,
    required this.player,
    required this.detail,
    this.name,
    this.albumOrder = false,
    this.artistStats = false,
  });

  /// Each group is an artist, whose page links to their listening stats.
  final bool artistStats;
  final String title;
  final Map<String, List<Song>> groups;
  final PlayerController player;
  final String Function(List<Song> tracks) detail;

  /// A group's name when it is not its key.
  final String Function(List<Song> tracks)? name;

  /// Passed on to the [SongCollectionPage] a group opens.
  final bool albumOrder;

  @override
  State<_GroupedLibraryPage> createState() => _GroupedLibraryPageState();
}

class _GroupedLibraryPageState extends State<_GroupedLibraryPage> {
  final _scrollController = ScrollController();
  final _filterController = TextEditingController();

  @override
  void dispose() {
    _scrollController.dispose();
    _filterController.dispose();
    super.dispose();
  }

  void _filterChanged() {
    setState(() {});
    if (_scrollController.hasClients) _scrollController.jumpTo(0);
  }

  Widget _filterField() => Padding(
    padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
    child: TextField(
      controller: _filterController,
      onChanged: (_) => _filterChanged(),
      textInputAction: TextInputAction.search,
      textAlignVertical: TextAlignVertical.center,
      // Otherwise the keyboard comes back after an opened page closes.
      onTapOutside: (_) => FocusManager.instance.primaryFocus?.unfocus(),
      decoration: InputDecoration(
        hintText: 'Filter ${widget.title.toLowerCase()}',
        prefixIcon: const Icon(Icons.search_rounded),
        filled: false,
        isDense: true,
        border: const OutlineInputBorder(borderRadius: BorderRadius.zero),
        suffixIcon: _filterController.text.isEmpty
            ? null
            : IconButton(
                tooltip: 'Clear filter',
                iconSize: 20,
                onPressed: () {
                  _filterController.clear();
                  _filterChanged();
                },
                icon: const Icon(Icons.close_rounded),
              ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final _GroupedLibraryPage(:title, :groups, :player, :detail, :name) =
        widget;
    final layout = lookOptions.value.listLayout;
    // Album keys hold the album artist too, so either name finds an album.
    final entries = [
      for (final entry in groups.entries)
        if (textMatches(entry.key, _filterController.text)) entry,
    ];
    String label(int index) =>
        name?.call(entries[index].value) ?? entries[index].key;
    void open(BuildContext context, int index) => Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SongCollectionPage(
          title: label(index),
          subtitle: _trackCount(entries[index].value.length),
          songs: entries[index].value,
          player: player,
          albumOrder: widget.albumOrder,
          actions: [
            if (widget.artistStats)
              IconButton(
                tooltip: 'Your stats for ${entries[index].key}',
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => ArtistStatsPage(
                      artist: entries[index].key,
                      player: player,
                      library: player.library,
                    ),
                  ),
                ),
                icon: const Icon(Icons.insights_rounded),
              ),
          ],
        ),
      ),
    );
    // Long-press: the whole group into the current queue, another or a new one.
    void addToQueues(BuildContext context, int index) {
      HapticFeedback.selectionClick();
      _showAddToQueues(
        context,
        entries[index].value,
        player,
        (message, {action}) => ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(message), action: action)),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(
          title.toUpperCase(),
          style: const TextStyle(fontSize: 14, letterSpacing: 2.4),
        ),
        actions: [
          IconButton(
            tooltip: 'Queue',
            onPressed: () => showQueueSheet(context, player),
            icon: const Icon(Icons.queue_music_rounded),
          ),
        ],
      ),
      body: groups.isEmpty
          ? Center(child: Text('No ${title.toLowerCase()} found.'))
          : Column(
              children: [
                _filterField(),
                Expanded(
                  child: entries.isEmpty
                      ? const Center(child: Text('No matches.'))
                      : FastScroller(
                          controller: _scrollController,
                          labelAt: (fraction) => indexLetterOf(
                            label((fraction * (entries.length - 1)).round()),
                          ),
                          child: layout != ListLayout.grid
                              ? ListView.builder(
                                  controller: _scrollController,
                                  // Fixed row height, so fast-scroll jumps skip the rows between.
                                  prototypeItem: _CollectionTile(
                                    song: entries.first.value.first,
                                    title: '',
                                    subtitle: '',
                                    onTap: () {},
                                  ),
                                  padding: const EdgeInsets.fromLTRB(
                                    12,
                                    8,
                                    12,
                                    32,
                                  ),
                                  itemCount: entries.length,
                                  itemBuilder: (context, index) =>
                                      _CollectionTile(
                                        song: entries[index].value.first,
                                        title: label(index),
                                        subtitle: detail(entries[index].value),
                                        onTap: () => open(context, index),
                                        onLongPress: () =>
                                            addToQueues(context, index),
                                      ),
                                )
                              : GridView.builder(
                                  controller: _scrollController,
                                  padding: const EdgeInsets.fromLTRB(
                                    20,
                                    12,
                                    20,
                                    32,
                                  ),
                                  itemCount: entries.length,
                                  gridDelegate:
                                      const SliverGridDelegateWithFixedCrossAxisCount(
                                        crossAxisCount: 2,
                                        mainAxisSpacing: 24,
                                        crossAxisSpacing: 18,
                                        childAspectRatio: 0.76,
                                      ),
                                  itemBuilder: (context, index) {
                                    final tracks = entries[index].value;
                                    return InkWell(
                                      onTap: () => open(context, index),
                                      onLongPress: () =>
                                          addToQueues(context, index),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Expanded(
                                            child: LayoutBuilder(
                                              builder: (context, constraints) =>
                                                  Center(
                                                    child: _DeviceArtwork(
                                                      song: tracks.first,
                                                      shape: lookOptions
                                                          .value
                                                          .artShape,
                                                      size: math.min(
                                                        constraints.maxWidth,
                                                        constraints.maxHeight,
                                                      ),
                                                    ),
                                                  ),
                                            ),
                                          ),
                                          const SizedBox(height: 12),
                                          Text(
                                            label(index),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontWeight: FontWeight.w500,
                                            ),
                                          ),
                                          const SizedBox(height: 4),
                                          Text(
                                            detail(tracks).toUpperCase(),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              color: Theme.of(context)
                                                  .colorScheme
                                                  .onSurfaceVariant,
                                              fontSize: 10,
                                              letterSpacing: 1,
                                            ),
                                          ),
                                        ],
                                      ),
                                    );
                                  },
                                ),
                        ),
                ),
              ],
            ),
    );
  }
}

class SongCollectionPage extends StatefulWidget {
  const SongCollectionPage({
    super.key,
    required this.title,
    required this.subtitle,
    required this.songs,
    required this.player,
    this.playlist,
    this.actions = const [],
    this.albumOrder = false,
    this.source = PlaySource.browse,
  });

  /// Kept with each play, for the stats.
  final PlaySource source;
  final String title;
  final String subtitle;
  final List<Song> songs;
  final PlayerController player;

  /// Set when showing a playlist, so songs can be removed from it.
  final String? playlist;
  final List<Widget> actions;

  /// Lists songs album by album in track order, with a menu to switch to
  /// title order. Otherwise [songs] keep the order they came in.
  final bool albumOrder;

  @override
  State<SongCollectionPage> createState() => _SongCollectionPageState();
}

class _SongCollectionPageState extends State<SongCollectionPage>
    with _SongSelection<SongCollectionPage> {
  @override
  String? get selectionPlaylist => widget.playlist;

  @override
  List<Song> get selectableSongs => _songs;

  @override
  PlayerController get selectionPlayer => widget.player;

  (List<Song>, List<Song>, List<Song>)? _cache;
  bool _byTitle = false;

  /// The page's songs as the library has them now: with edited tags, and
  /// without trashed files.
  List<Song> get _songs {
    final library = widget.player.library;
    if (_cache case (final songs, final from, final fresh)
        when identical(songs, widget.songs) && identical(from, library)) {
      return fresh;
    }
    final byId = {for (final song in library) song.id: song};
    var fresh = [for (final song in widget.songs) ?byId[song.id]];
    if (widget.albumOrder) {
      fresh = _byTitle
          ? (fresh..sort(
              (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
            ))
          : inAlbumOrder(fresh);
    }
    _cache = (widget.songs, library, fresh);
    return fresh;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.player,
      builder: (context, _) => selectionScope(_buildScaffold(_songs)),
    );
  }

  Widget _buildScaffold(List<Song> songs) {
    final playlist = widget.playlist;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.title.toUpperCase(),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 14, letterSpacing: 1.6),
        ),
        actions: [
          ...widget.actions,
          if (widget.albumOrder)
            PopupMenuButton<bool>(
              tooltip: 'Sort by',
              icon: const Icon(Icons.sort_rounded),
              initialValue: _byTitle,
              onSelected: (byTitle) => setState(() {
                _byTitle = byTitle;
                _cache = null;
              }),
              itemBuilder: (context) => [
                for (final (byTitle, label) in const [
                  (false, 'Album order'),
                  (true, 'Title'),
                ])
                  CheckedPopupMenuItem(
                    value: byTitle,
                    checked: byTitle == _byTitle,
                    child: Text(label),
                  ),
              ],
            ),
        ],
      ),
      bottomNavigationBar: selecting ? selectionBar() : null,
      body: songs.isEmpty
          ? const Center(child: Text('No songs left here.'))
          : playlist == null
          ? ListView.builder(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 32),
              itemCount: songs.length + 1,
              itemBuilder: (context, index) => index == 0
                  ? _header(context, songs)
                  : _tile(context, songs, index - 1),
            )
          // Drag handles, since long-press already selects.
          : ReorderableListView.builder(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 32),
              header: _header(context, songs),
              buildDefaultDragHandles: false,
              itemCount: songs.length,
              onReorderItem: (from, to) {
                final ordered = [...songs];
                ordered.insert(to, ordered.removeAt(from));
                PlaylistStore.instance.reorder(playlist, ordered);
              },
              itemBuilder: (context, index) => Row(
                key: ValueKey(songs[index].id),
                children: [
                  Expanded(child: _tile(context, songs, index)),
                  ReorderableDragStartListener(
                    index: index,
                    child: const Padding(
                      padding: EdgeInsets.all(12),
                      child: Icon(Icons.drag_handle_rounded),
                    ),
                  ),
                ],
              ),
            ),
    );
  }

  Widget _header(BuildContext context, List<Song> songs) => Padding(
    padding: const EdgeInsets.fromLTRB(8, 8, 8, 24),
    child: Row(
      children: [
        _DeviceArtwork(
          song: songs.first,
          size: 96,
          shape: lookOptions.value.artShape,
        ),
        const SizedBox(width: 18),
        Expanded(
          child: Text(
            widget.subtitle.toUpperCase(),
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
              fontSize: 11,
              letterSpacing: 1.2,
            ),
          ),
        ),
      ],
    ),
  );

  Widget _tile(BuildContext context, List<Song> songs, int index) {
    final song = songs[index];
    final player = widget.player;
    return SongTile(
      song: song,
      active: player.currentSong?.id == song.id,
      selected: selecting ? selectedIds.contains(song.id) : null,
      onTap: () async {
        if (selecting) return toggleSelected(song);
        // Next/previous follow this page's order, not the whole library.
        try {
          await player.playAt(
            index,
            order: songs,
            source: widget.playlist != null
                ? PlaySource.playlist
                : widget.source,
          );
        } catch (_) {
          return _notify('This audio file could not be played.');
        }
        if (context.mounted) {
          Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => NowPlayingPage(controller: player),
            ),
          );
        }
      },
      onQueue: () => player.addToQueue(song),
      onLongPress: () => toggleSelected(song),
      onActions: () => showSongActions(
        context,
        song: song,
        player: player,
        playlist: widget.playlist,
      ),
      onPlayNext: () => _playNextOne(song),
      onOtherQueue: () => _showAddToQueues(context, [song], player, _notify),
      onPlaylist: () => showAddToPlaylist(context, [song]),
      onTrash: () => _trash([song], player.library, _notify),
    );
  }
}

/// Five stars rating the song; tapping its current rating clears it.
class _RatingStars extends StatelessWidget {
  const _RatingStars({required this.song, required this.centered});

  final Song song;
  final bool centered;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Ratings.instance,
    builder: (context, _) {
      final stars = Ratings.instance.of(song);
      final color = Theme.of(context).colorScheme.primary;
      return Row(
        mainAxisAlignment: centered
            ? MainAxisAlignment.center
            : MainAxisAlignment.start,
        children: [
          for (var n = 1; n <= 5; n++)
            IconButton(
              tooltip: n == stars ? 'Clear rating' : 'Rate $n of 5',
              visualDensity: VisualDensity.compact,
              iconSize: 22,
              onPressed: () {
                HapticFeedback.selectionClick();
                Ratings.instance.rate(song, n == stars ? 0 : n);
              },
              icon: Icon(
                n <= stars ? Icons.star_rounded : Icons.star_outline_rounded,
                color: n <= stars ? color : _fg(context, 0.4),
              ),
            ),
        ],
      );
    },
  );
}

/// Heart that adds or removes the song from the Favourites playlist.
class _FavouriteButton extends StatelessWidget {
  const _FavouriteButton({required this.song});

  final Song song;

  @override
  Widget build(BuildContext context) {
    final store = PlaylistStore.instance;
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final liked = store.contains(PlaylistStore.favourites, song);
        return IconButton(
          tooltip: liked ? 'Remove from Favourites' : 'Add to Favourites',
          onPressed: () {
            HapticFeedback.lightImpact();
            liked
                ? store.remove(PlaylistStore.favourites, song)
                : store.add(PlaylistStore.favourites, song);
          },
          icon: Icon(
            liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
            color: liked ? Theme.of(context).colorScheme.primary : null,
          ),
        );
      },
    );
  }
}

class PlaylistsPage extends StatelessWidget {
  const PlaylistsPage({super.key, required this.player});

  final PlayerController player;

  Future<void> _confirmDelete(BuildContext context, String name) async {
    final delete = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Delete "$name"?'),
        content: const Text('The songs stay on your phone.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (delete == true) await PlaylistStore.instance.delete(name);
  }

  void _say(BuildContext context, String message) =>
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(message)));

  Future<void> _export(
    BuildContext context,
    String name,
    List<Song> songs,
  ) async {
    try {
      final saved = await MusicLibrary().saveTextFile(
        '$name.m3u',
        'audio/x-mpegurl',
        toM3u(songs),
      );
      if (saved && context.mounted) _say(context, 'Saved $name.m3u');
    } catch (_) {
      if (context.mounted) _say(context, 'The playlist could not be saved.');
    }
  }

  Future<void> _import(BuildContext context) async {
    final String? text;
    try {
      text = await MusicLibrary().openTextFile();
    } catch (_) {
      if (context.mounted) _say(context, 'The file could not be read.');
      return;
    }
    if (text == null || !context.mounted) return;
    final songs = fromM3u(text, player.library);
    if (songs.isEmpty) {
      _say(context, 'None of the songs in that file are on this phone.');
      return;
    }
    final name = await _askPlaylistName(context, action: 'Import');
    if (name == null || name.isEmpty) return;
    await PlaylistStore.instance.replace(name, songs);
    if (context.mounted) {
      _say(context, 'Imported ${_trackCount(songs.length)} as $name');
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = PlaylistStore.instance;
    return Scaffold(
      appBar: AppBar(
        title: const Text('My Playlists'),
        actions: [
          IconButton(
            tooltip: 'Import .m3u playlist',
            onPressed: () => _import(context),
            icon: const Icon(Icons.file_open_outlined),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => openHistoryPlaylist(Navigator.of(context), player),
        icon: const Icon(Icons.history_rounded),
        label: const Text('From history'),
      ),
      body: ListenableBuilder(
        listenable: store,
        builder: (context, _) {
          final names = store.names;
          if (names.isEmpty) {
            return const _LibraryMessage(
              icon: Icons.library_music_rounded,
              title: 'No playlists yet',
              message:
                  'Long-press songs to select them, then tap Add to playlist.',
            );
          }
          return ListView(
            // Clears the From history button.
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 88),
            children: [
              for (final (name, songs) in [
                for (final name in names)
                  (name, store.songsOf(name, player.library)),
              ])
                _CollectionTile(
                  song: songs.firstOrNull,
                  title: name,
                  // Counts songs still on the phone, not every saved entry.
                  subtitle: _trackCount(songs.length),
                  trailing: IconButton(
                    tooltip: 'Delete playlist',
                    onPressed: () => _confirmDelete(context, name),
                    icon: const Icon(Icons.delete_outline_rounded),
                  ),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => ListenableBuilder(
                        listenable: store,
                        builder: (context, _) {
                          final songs = store.songsOf(name, player.library);
                          if (songs.isEmpty) {
                            return Scaffold(
                              appBar: AppBar(title: Text(name)),
                              body: const _LibraryMessage(
                                icon: Icons.queue_music_rounded,
                                title: 'This playlist is empty',
                                message: 'Long-press songs to select them, then tap Add to playlist.',
                              ),
                            );
                          }
                          return SongCollectionPage(
                            title: name,
                            subtitle: _trackCount(songs.length),
                            songs: songs,
                            player: player,
                            playlist: name,
                            actions: [
                              IconButton(
                                tooltip: 'Export as .m3u',
                                onPressed: () => _export(context, name, songs),
                                icon: const Icon(Icons.ios_share_rounded),
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

void openHistoryPlaylist(NavigatorState navigator, PlayerController player) =>
    navigator.push(
      MaterialPageRoute<void>(
        builder: (_) => _HistoryPlaylistPage(player: player),
      ),
    );

/// Picks songs you played in a period and saves them as a playlist.
class _HistoryPlaylistPage extends StatefulWidget {
  const _HistoryPlaylistPage({required this.player});

  final PlayerController player;

  @override
  State<_HistoryPlaylistPage> createState() => _HistoryPlaylistPageState();
}

class _HistoryPlaylistPageState extends State<_HistoryPlaylistPage> {
  List<PlayRecord>? _history;
  HistoryPeriod _period = HistoryPeriod.month;
  List<Song> _songs = const [];

  /// Unticked rather than ticked, so songs start ticked in any period.
  final Set<String> _unticked = {};

  @override
  void initState() {
    super.initState();
    ListeningHistory.instance.load().then((history) {
      if (!mounted) return;
      final current = widget.player.currentListen;
      _history = [...history, ?current];
      _select(_period);
    });
  }

  void _select(HistoryPeriod period) => setState(() {
    final library = widget.player.library;
    _period = period;
    _songs = recentlyPlayed(
      _history!,
      library,
      since: period.since(DateTime.now()),
      limit: library.length,
    );
  });

  List<Song> get _picked => [
    for (final song in _songs)
      if (!_unticked.contains(song.id)) song,
  ];

  Future<void> _save() async {
    final name = await _askPlaylistName(
      context,
      initial: suggestPlaylistName(
        _picked,
        taken: PlaylistStore.instance.names,
      ),
    );
    if (name == null || name.isEmpty || !mounted) return;
    final songs = _picked;
    // Adds to a playlist of that name rather than overwriting it.
    await PlaylistStore.instance.addAll(name, songs);
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text('Added ${_trackCount(songs.length)} to $name')),
      );
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final picked = _picked.length;
    return Scaffold(
      appBar: AppBar(title: const Text('Playlist from history')),
      bottomNavigationBar: _songs.isEmpty
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: FilledButton(
                  onPressed: picked == 0 ? null : _save,
                  child: Text('Create with ${_trackCount(picked)}'),
                ),
              ),
            ),
      body: _history == null
          ? const Center(child: CircularProgressIndicator())
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    children: [
                      for (final period in HistoryPeriod.values)
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ChoiceChip(
                            label: Text(period.label),
                            selected: period == _period,
                            onSelected: (_) => _select(period),
                          ),
                        ),
                    ],
                  ),
                ),
                if (_songs.isEmpty)
                  const Expanded(
                    child: _LibraryMessage(
                      icon: Icons.history_rounded,
                      title: 'Nothing played in this period',
                      message: 'Try a longer one. Skipped songs are left out.',
                    ),
                  )
                else ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 4, 12, 0),
                    child: Row(
                      children: [
                        Expanded(child: Text('$picked of ${_songs.length}')),
                        TextButton(
                          onPressed: () => setState(() {
                            if (picked == _songs.length) {
                              _unticked.addAll(_songs.map((s) => s.id));
                            } else {
                              _unticked.removeAll(_songs.map((s) => s.id));
                            }
                          }),
                          child: Text(
                            picked == _songs.length
                                ? 'Select none'
                                : 'Select all',
                          ),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: ListView.builder(
                      itemCount: _songs.length,
                      itemBuilder: (context, index) {
                        final song = _songs[index];
                        return CheckboxListTile(
                          value: !_unticked.contains(song.id),
                          secondary: NovaArtwork(song: song, size: 46),
                          title: Text(
                            song.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            song.artist,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          onChanged: (ticked) => setState(() {
                            ticked == true
                                ? _unticked.remove(song.id)
                                : _unticked.add(song.id);
                          }),
                        );
                      },
                    ),
                  ),
                ],
              ],
            ),
    );
  }
}

class SmartPlaylistsPage extends StatelessWidget {
  const SmartPlaylistsPage({super.key, required this.player});

  final PlayerController player;

  void _open(
    BuildContext context,
    String title,
    List<Song> Function(List<PlayRecord> history) build,
  ) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) =>
          _SmartPlaylistPage(title: title, player: player, build: build),
    ),
  );

  Future<void> _pickGenre(BuildContext context) async {
    final genres = songsByGenre(player.library);
    final genre = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.7,
        builder: (context, scrollController) => ListView(
          controller: scrollController,
          children: [
            const ListTile(title: Text('Pick a genre')),
            if (genres.isEmpty)
              const ListTile(title: Text('No songs have genre tags.')),
            for (final MapEntry(key: name, value: songs) in genres.entries)
              ListTile(
                title: Text(name),
                trailing: Text(_trackCount(songs.length)),
                onTap: () => Navigator.pop(sheetContext, name),
              ),
          ],
        ),
      ),
    );
    if (genre == null || !context.mounted) return;
    _open(
      context,
      '$genre mix',
      (history) => genreMix(genres[genre]!, history, math.Random()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final library = player.library;
    return Scaffold(
      appBar: AppBar(title: const Text('Smart Playlists')),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          ListTile(
            leading: const Icon(Icons.history_rounded),
            title: const Text('Recently played'),
            subtitle: const Text('Your last 50 songs'),
            onTap: () => _open(
              context,
              'Recently played',
              (history) => recentlyPlayed(history, library),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.new_releases_outlined),
            title: const Text('Newest songs'),
            subtitle: const Text('The 50 songs added to your phone last'),
            onTap: () =>
                _open(context, 'Newest songs', (_) => newestSongs(library)),
          ),
          ListTile(
            leading: const Icon(Icons.history_toggle_off_rounded),
            title: const Text('Rediscover'),
            subtitle: const Text(
              'Songs you played a lot, but not in the last 30 days',
            ),
            onTap: () => _open(
              context,
              'Rediscover',
              (history) => rediscover(history, library, DateTime.now()),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.explore_outlined),
            title: const Text('Never played'),
            subtitle: const Text('50 random songs you have not heard yet'),
            onTap: () => _open(
              context,
              'Never played',
              (history) => neverPlayed(history, library, math.Random()),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.auto_awesome_rounded),
            title: const Text('Genre mix'),
            subtitle: const Text(
              '50 songs from a genre, the ones you will like most first',
            ),
            onTap: () => _pickGenre(context),
          ),
          const Divider(height: 32),
          ListenableBuilder(
            listenable: RulePlaylistStore.instance,
            builder: (context, _) => Column(
              children: [
                for (final playlist in RulePlaylistStore.instance.playlists)
                  ListTile(
                    leading: const Icon(Icons.rule_rounded),
                    title: Text(playlist.name),
                    subtitle: Text(
                      playlist.rules
                          .map(
                            (r) => '${r.field.label} ${r.op.label} ${r.value}',
                          )
                          .join(', '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: () => _open(
                      context,
                      playlist.name,
                      (history) =>
                          applyRules(playlist, library, history, math.Random()),
                    ),
                    trailing: PopupMenuButton<bool>(
                      onSelected: (edit) => edit
                          ? _edit(context, playlist)
                          : RulePlaylistStore.instance.delete(playlist.name),
                      itemBuilder: (_) => const [
                        PopupMenuItem(value: true, child: Text('Edit')),
                        PopupMenuItem(value: false, child: Text('Delete')),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          ListTile(
            leading: const Icon(Icons.add_rounded),
            title: const Text('New smart playlist'),
            subtitle: const Text('Pick songs with your own rules'),
            onTap: () => _edit(context, null),
          ),
        ],
      ),
    );
  }

  void _edit(BuildContext context, RulePlaylist? playlist) =>
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => RulePlaylistEditor(initial: playlist),
        ),
      );
}

/// A generated playlist: shuffle again, or save it to My Playlists.
class _SmartPlaylistPage extends StatefulWidget {
  const _SmartPlaylistPage({
    required this.title,
    required this.player,
    required this.build,
  });

  final String title;
  final PlayerController player;
  final List<Song> Function(List<PlayRecord> history) build;

  @override
  State<_SmartPlaylistPage> createState() => _SmartPlaylistPageState();
}

class _SmartPlaylistPageState extends State<_SmartPlaylistPage> {
  List<PlayRecord>? _history;
  List<Song> _songs = const [];

  @override
  void initState() {
    super.initState();
    ListeningHistory.instance.load().then((history) {
      if (!mounted) return;
      final current = widget.player.currentListen;
      _history = [...history, ?current];
      _generate();
    });
  }

  void _generate() => setState(() => _songs = widget.build(_history!));

  Future<void> _save() async {
    final name = await _askPlaylistName(
      context,
      initial: widget.title,
      action: 'Save',
    );
    if (name == null || name.isEmpty) return;
    await PlaylistStore.instance.replace(name, _songs);
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('Saved to My Playlists as $name')));
  }

  @override
  Widget build(BuildContext context) {
    if (_history == null) {
      return Scaffold(
        appBar: AppBar(title: Text(widget.title)),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    if (_songs.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: Text(widget.title)),
        body: const _LibraryMessage(
          icon: Icons.auto_awesome_rounded,
          title: 'No songs here yet',
          message: 'Listen to some music and come back.',
        ),
      );
    }
    return SongCollectionPage(
      title: widget.title,
      subtitle: _trackCount(_songs.length),
      songs: _songs,
      player: widget.player,
      source: PlaySource.smart,
      actions: [
        IconButton(
          tooltip: 'Make a new one',
          onPressed: _generate,
          icon: const Icon(Icons.refresh_rounded),
        ),
        IconButton(
          tooltip: 'Save as playlist',
          onPressed: _save,
          icon: const Icon(Icons.playlist_add_rounded),
        ),
      ],
    );
  }
}

String _trackCount(int count) => '$count ${count == 1 ? 'track' : 'tracks'}';

/// Long-press menu for a song: queue, playlists, and navigation.
/// Opens the library songs matching [match], e.g. one album or artist.
void openSongsWhere(
  BuildContext context,
  PlayerController player,
  String title,
  bool Function(Song other) match,
) {
  final songs = player.library.where(match).toList(growable: false);
  if (songs.isEmpty) return;
  Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => SongCollectionPage(
        title: title,
        subtitle: _trackCount(songs.length),
        songs: songs,
        player: player,
        albumOrder: true,
      ),
    ),
  );
}

Future<void> showSongActions(
  BuildContext context, {
  required Song song,
  required PlayerController player,
  String? playlist,
}) {
  HapticFeedback.mediumImpact();
  // Otherwise focus (and the keyboard) returns to the search box when sheets close.
  FocusManager.instance.primaryFocus?.unfocus();
  void notify(String message, {SnackBarAction? action}) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          action: action,
          // Long enough to reach Undo.
          duration: Duration(seconds: action == null ? 4 : 8),
        ),
      );
  }

  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheetContext) {
      void run(Future<void> Function() action, String message) {
        Navigator.pop(sheetContext);
        action().then(
          (_) => notify(message),
          onError: (Object _) => notify('Could not update the queue.'),
        );
      }

      void open(String title, bool Function(Song other) match) {
        Navigator.pop(sheetContext);
        openSongsWhere(context, player, title, match);
      }

      final idle = player.currentSong == null;
      return SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: NovaArtwork(song: song, size: 48),
                title: Text(
                  song.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  '${song.artist} / ${song.album}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const Divider(),
              ListTile(
                leading: const Icon(Icons.playlist_play_rounded),
                title: const Text('Play next'),
                onTap: () => run(
                  () => player.playNext(song),
                  idle ? 'Playing ${song.title}' : 'Playing ${song.title} next',
                ),
              ),
              ListTile(
                leading: const Icon(Icons.library_add_rounded),
                title: const Text('Play in a new queue'),
                subtitle: const Text('The queue playing now keeps its place'),
                onTap: () {
                  Navigator.pop(sheetContext);
                  QueueSet.instance
                      .playInNew(song, player)
                      .then(
                        (made) => notify(
                          made
                              ? 'Playing ${song.title} in '
                                    '${QueueSet.instance.current.name}'
                              : 'You have $maxQueues queues. Delete one first.',
                        ),
                        onError: (Object _) =>
                            notify('Could not start a new queue.'),
                      );
                },
              ),
              ListTile(
                leading: const Icon(Icons.queue_music_rounded),
                title: const Text('Add to queue'),
                onTap: () => run(
                  () => player.addToQueue(song),
                  idle
                      ? 'Playing ${song.title}'
                      : 'Added ${song.title} to queue',
                ),
              ),
              ListTile(
                leading: const Icon(Icons.add_to_queue_rounded),
                title: const Text('Add to another queue'),
                onTap: () {
                  Navigator.pop(sheetContext);
                  _showAddToQueues(context, [song], player, notify);
                },
              ),
              ListTile(
                leading: const Icon(Icons.playlist_add_rounded),
                title: const Text('Add to playlist'),
                onTap: () {
                  Navigator.pop(sheetContext);
                  showAddToPlaylist(context, [song]);
                },
              ),
              if (playlist != null)
                ListTile(
                  leading: const Icon(Icons.playlist_remove_rounded),
                  title: Text('Remove from $playlist'),
                  onTap: () => run(
                    () => PlaylistStore.instance.remove(playlist, song),
                    'Removed ${song.title} from $playlist',
                  ),
                ),
              ListTile(
                leading: const Icon(Icons.edit_outlined),
                title: const Text('Edit tags'),
                onTap: () {
                  Navigator.pop(sheetContext);
                  _editTags(
                    context,
                    [song],
                  ).then((message) => message == null ? null : notify(message));
                },
              ),
              if (Theme.of(context).platform == TargetPlatform.android)
                ListTile(
                  leading: const Icon(Icons.graphic_eq_rounded),
                  title: const Text('Audio spectrum'),
                  subtitle: const Text(
                    'See its real quality, or compare files',
                  ),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            SpectrumPage(song: song, library: player.library),
                      ),
                    );
                  },
                ),
              ListTile(
                leading: const Icon(Icons.image_search_rounded),
                title: const Text('Download cover art'),
                onTap: () {
                  Navigator.pop(sheetContext);
                  _chooseCover(context, song, player.library, notify);
                },
              ),
              if (Theme.of(context).platform == TargetPlatform.android)
                ListTile(
                  leading: const Icon(Icons.add_photo_alternate_outlined),
                  title: const Text('Use an image from your phone'),
                  subtitle: const Text('As the cover of the whole album'),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    _coverFromPhone(song, player.library).then(notify);
                  },
                ),
              if (Theme.of(context).platform == TargetPlatform.android)
                ListTile(
                  leading: const Icon(Icons.save_as_outlined),
                  title: const Text('Write lyrics and cover into file'),
                  subtitle: const Text('So other players and devices see them'),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    _writeIntoFile(song).then(notify);
                  },
                ),
              if (MusicLibrary.hasCover(song))
                ListTile(
                  leading: const Icon(Icons.hide_image_outlined),
                  title: const Text('Remove downloaded cover'),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    _removeCover(song, player.library).then(notify);
                  },
                ),
              ListTile(
                leading: const Icon(Icons.album_outlined),
                title: const Text('Go to album'),
                subtitle: Text(song.album),
                onTap: () => open(song.album, song.sameAlbum),
              ),
              ListTile(
                leading: const Icon(Icons.person_outline_rounded),
                title: const Text('Go to artist'),
                subtitle: Text(song.artist),
                onTap: () =>
                    open(song.artist, (other) => other.artist == song.artist),
              ),
              ListTile(
                leading: const Icon(Icons.delete_outline_rounded),
                title: const Text('Move to trash'),
                onTap: () {
                  Navigator.pop(sheetContext);
                  _trash([song], player.library, notify);
                },
              ),
            ],
          ),
        ),
      );
    },
  );
}

typedef _Notify = void Function(String message, {SnackBarAction? action});

/// Moves [songs] to the phone's trash, with Undo; false when they were not.
Future<bool> _trash(
  List<Song> songs,
  List<Song> library,
  _Notify notify,
) async {
  // Deleting one CUE track would delete its whole album's file.
  final ids = {for (final song in songs) song.id};
  final files = {
    for (final song in songs)
      if (song.cueTrack > 0) song.uri,
  };
  if (library.any(
    (song) => files.contains(song.uri) && !ids.contains(song.id),
  )) {
    notify(
      'These tracks share one file with the rest of their album. Select the '
      'whole album to delete it.',
    );
    return false;
  }
  final musicLibrary = MusicLibrary();
  try {
    if (!await musicLibrary.trashSongs(songs)) return false;
  } on PlatformException catch (error) {
    notify(error.message ?? 'Could not delete the songs.');
    return false;
  } catch (_) {
    notify('Could not delete the songs.');
    return false;
  }
  notify(
    'Moved ${_trackCount(songs.length)} to the trash',
    action: SnackBarAction(
      label: 'Undo',
      onPressed: () => musicLibrary
          .trashSongs(songs, restore: true)
          .catchError((Object _) => false),
    ),
  );
  return true;
}

/// Lets the user add [songs] to any of their queues, or to a new one.
Future<void> _showAddToQueues(
  BuildContext context,
  List<Song> songs,
  PlayerController player,
  _Notify notify,
) {
  if (songs.isEmpty) return Future.value();
  final set = QueueSet.instance;
  final what = songs.length == 1
      ? songs.first.title
      : _trackCount(songs.length);
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheetContext) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(
                'Add $what to',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            for (final (i, queue) in set.queues.indexed)
              ListTile(
                leading: Icon(
                  i == set.active
                      ? Icons.play_circle_outline_rounded
                      : Icons.queue_music_rounded,
                ),
                title: Text(queue.name),
                subtitle: Text(
                  i == set.active
                      ? 'Playing now'
                      : _trackCount(queue.ids.length),
                ),
                onTap: () async {
                  Navigator.pop(sheetContext);
                  try {
                    if (i == set.active) {
                      for (final song in songs) {
                        await player.addToQueue(song);
                      }
                    } else {
                      await set.addTo(i, songs);
                    }
                    notify('Added $what to ${queue.name}');
                  } catch (_) {
                    notify('Could not update the queue.');
                  }
                },
              ),
            ListTile(
              leading: const Icon(Icons.add_rounded),
              title: const Text('New queue'),
              subtitle: const Text('Waits until you switch to it'),
              onTap: () async {
                Navigator.pop(sheetContext);
                notify(
                  await set.addNew(songs)
                      ? 'Added $what to ${set.queues.last.name}'
                      : 'You have $maxQueues queues. Delete one first.',
                );
              },
            ),
          ],
        ),
      ),
    ),
  );
}

Future<String> _writeIntoFile(Song song) async {
  try {
    final done = await MusicLibrary().writeIntoFiles([song]);
    return switch (done) {
      null => 'Nothing changed',
      (written: 0, unchanged: _, error: final String error) =>
        'Could not write: $error',
      (written: 0, unchanged: > 0, error: null) => 'Already in the file',
      (written: 0, unchanged: _, error: null) =>
        'No downloaded lyrics or cover to write',
      _ => 'Saved into ${song.fileName}',
    };
  } on PlatformException catch (error) {
    return error.message ?? 'Could not write into the file';
  }
}

/// Lets the user fix tags of [songs] in the app: the title of one song,
/// and the artist, album and album artist of one or many. Returns the
/// message to show, or null when nothing changed.
Future<String?> _editTags(BuildContext context, List<Song> songs) async {
  // Otherwise the search box takes focus (and the keyboard) back on close.
  FocusManager.instance.primaryFocus?.unfocus();
  final labels = {
    if (songs.length == 1) 'title': 'Title',
    'artist': 'Artist',
    'album': 'Album',
    'albumArtist': 'Album artist',
    'genre': 'Genre',
  };
  String tag(Song song, String key) => switch (key) {
    'title' => song.title,
    'artist' => song.artist,
    'album' => song.album,
    'genre' => song.genre == 'Unknown genre' ? '' : song.genre,
    _ => song.albumArtist,
  };
  // The value every song has, or null when they differ.
  final shared = {
    for (final key in labels.keys)
      key: songs.every((song) => tag(song, key) == tag(songs.first, key))
          ? tag(songs.first, key)
          : null,
  };
  final fields = {
    for (final key in labels.keys)
      key: TextEditingController(text: shared[key] ?? ''),
  };
  final edited = songs.any(MusicLibrary.hasEditedTags);
  // A map saves, false resets to the files' tags, null cancels.
  final Object? answer = await showDialog<Object>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(
        songs.length == 1
            ? 'Edit tags'
            : 'Edit tags of ${_trackCount(songs.length)}',
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final MapEntry(:key, :value) in fields.entries)
              TextField(
                controller: value,
                textCapitalization: TextCapitalization.words,
                decoration: InputDecoration(
                  labelText: labels[key],
                  hintText: shared[key] == null
                      ? 'Different on each; empty keeps them'
                      : null,
                ),
              ),
            const SizedBox(height: 12),
            Text(
              'Saved in Nova only; the files and other apps keep their tags.',
              style: Theme.of(dialogContext).textTheme.bodySmall,
            ),
          ],
        ),
      ),
      actions: [
        if (edited)
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Reset'),
          ),
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialogContext, {
            for (final MapEntry(:key, :value) in fields.entries)
              key: value.text.trim(),
          }),
          child: const Text('Save'),
        ),
      ],
    ),
  );
  if (answer == null) return null;
  if (answer == false) {
    await MusicLibrary().editTags(songs, null);
    return 'Tags reset to the files\' own.';
  }
  final changes = {
    for (final MapEntry(:key, :value)
        in (answer as Map<String, String>).entries)
      if (value.isNotEmpty && value != shared[key]) key: value,
  };
  if (changes.isEmpty) return null;
  await MusicLibrary().editTags(songs, changes);
  return 'Tags saved.';
}

/// Songs of [song]'s album in [library], which share its cover.
List<Song> _albumOf(Song song, List<Song> library) {
  if (song.album == 'Unknown album') return [song];
  final album = [
    for (final other in library)
      if (song.sameAlbum(other)) other,
  ];
  return album.isEmpty ? [song] : album;
}

/// Lets the user pick [song]'s cover among the albums the cover sites find and
/// saves it for the whole album.
Future<void> _chooseCover(
  BuildContext context,
  Song song,
  List<Song> library,
  void Function(String message) notify,
) async {
  notify('Looking for the cover of ${song.album}...');
  final List<CoverChoice> choices;
  try {
    choices = await findCovers(song);
  } catch (_) {
    return notify('Could not reach the cover sites. Check your connection.');
  }
  if (choices.isEmpty) return notify('No cover found for ${song.album}.');
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).hideCurrentSnackBar();
  final choice = await showModalBottomSheet<CoverChoice>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheetContext) => SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(sheetContext).height * 0.7,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
              child: Text(
                'Pick the cover',
                style: Theme.of(sheetContext).textTheme.titleLarge,
              ),
            ),
            Expanded(
              child: GridView.count(
                crossAxisCount: 2,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                mainAxisSpacing: 12,
                crossAxisSpacing: 12,
                childAspectRatio: 0.8,
                children: [
                  for (final choice in choices)
                    InkWell(
                      onTap: () => Navigator.pop(sheetContext, choice),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          AspectRatio(
                            aspectRatio: 1,
                            child: Image.network(
                              choice.preview.toString(),
                              fit: BoxFit.cover,
                              errorBuilder: (_, _, _) =>
                                  const Center(child: Text('No cover')),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            '${choice.title} · ${choice.source}',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
  if (choice == null) return;
  try {
    final cover = await downloadCover(choice);
    for (final track in _albumOf(song, library)) {
      await MusicLibrary().saveCover(track, cover);
    }
    notify('Saved the cover of ${song.album}.');
  } on HttpException {
    notify('${choice.title} has no cover. Pick another.');
  } catch (_) {
    notify('Could not download the cover. Check your connection.');
  }
}

/// Lets the user pick an image on the phone and saves it as the cover of
/// [song]'s album, like a downloaded one.
Future<String> _coverFromPhone(Song song, List<Song> library) async {
  try {
    final image = await MusicLibrary().pickImage();
    if (image == null) return 'No image picked.';
    for (final track in _albumOf(song, library)) {
      await MusicLibrary().saveCover(track, image);
    }
    return 'Cover set for ${song.album}.';
  } on PlatformException catch (error) {
    return error.message ?? 'Could not use that image.';
  }
}

/// Removes the saved cover from every song of [song]'s album.
Future<String> _removeCover(Song song, List<Song> library) async {
  for (final track in _albumOf(song, library)) {
    if (MusicLibrary.hasCover(track)) await MusicLibrary().removeCover(track);
  }
  return 'Removed the downloaded cover of ${song.album}.';
}

/// Ticks/unticks playlists for [songs]; stays open so several can be
/// changed. A playlist is ticked when it has all of them.
Future<void> showAddToPlaylist(BuildContext context, List<Song> songs) {
  FocusManager.instance.primaryFocus?.unfocus();
  final store = PlaylistStore.instance;
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheetContext) => SafeArea(
      child: ListenableBuilder(
        listenable: store,
        builder: (context, _) => SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: Text(
                  songs.length == 1
                      ? 'Add "${songs.first.title}" to'
                      : 'Add ${songs.length} songs to',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: TextButton(
                  onPressed: () => Navigator.pop(sheetContext),
                  child: const Text('Done'),
                ),
              ),
              ListTile(
                leading: const Icon(Icons.add_rounded),
                title: const Text('New playlist'),
                onTap: () async {
                  final name = await _askPlaylistName(
                    sheetContext,
                    initial: suggestPlaylistName(songs, taken: store.names),
                  );
                  if (name != null && name.isNotEmpty) {
                    await store.addAll(name, songs);
                  }
                },
              ),
              for (final name in store.names)
                CheckboxListTile(
                  value: songs.every((song) => store.contains(name, song)),
                  title: Text(name),
                  subtitle: Text(_trackCount(store.lengthOf(name))),
                  onChanged: (checked) => checked == true
                      ? store.addAll(name, songs)
                      : store.removeAll(name, songs),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}

Future<String?> _askPlaylistName(
  BuildContext context, {
  String initial = '',
  String action = 'Create',
}) {
  // Selected, so typing replaces a suggested name in one go.
  final controller = TextEditingController(text: initial)
    ..selection = TextSelection(baseOffset: 0, extentOffset: initial.length);
  return showDialog<String>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('New playlist'),
      content: TextField(
        controller: controller,
        autofocus: true,
        textCapitalization: TextCapitalization.sentences,
        decoration: const InputDecoration(hintText: 'Playlist name'),
        onSubmitted: (value) => Navigator.pop(dialogContext, value.trim()),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialogContext, controller.text.trim()),
          child: Text(action),
        ),
      ],
    ),
  );
}

/// m:ss, or h:mm:ss from an hour up.
String _clockLabel(Duration time) {
  final seconds = math.max(time.inSeconds, 0);
  String two(int value) => value.toString().padLeft(2, '0');
  final minutes = seconds ~/ 60;
  return minutes >= 60
      ? '${minutes ~/ 60}:${two(minutes % 60)}:${two(seconds % 60)}'
      : '$minutes:${two(seconds % 60)}';
}

Future<void> _showPlaybackSheet(
  BuildContext context,
  PlayerController controller,
) {
  Future<void> change({double? speed, double? pitch, bool? skipSilence}) async {
    await controller.setPlayback(
      speed: speed,
      pitch: pitch,
      skipSilence: skipSilence,
    );
    await SettingsStore().savePlayback(
      speed: controller.speed,
      pitch: controller.pitch,
      skipSilence: controller.skipSilence,
    );
  }

  Widget slider(
    String label,
    double value,
    void Function(double value) onChanged,
  ) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 24),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('$label  ${value.toStringAsFixed(2)}×'),
        Row(
          children: [
            Expanded(
              child: Slider(
                value: value,
                min: 0.5,
                max: 2.0,
                // 0.05 steps, so 1.0 is easy to land on again.
                divisions: 30,
                onChanged: onChanged,
              ),
            ),
            TextButton(
              onPressed: value == 1 ? null : () => onChanged(1),
              child: const Text('Reset'),
            ),
          ],
        ),
      ],
    ),
  );

  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheet) => ListenableBuilder(
      listenable: controller,
      builder: (sheet, _) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            slider('Speed', controller.speed, (v) => change(speed: v)),
            slider('Pitch', controller.pitch, (v) => change(pitch: v)),
            SwitchListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 24),
              title: const Text('Skip silence'),
              subtitle: const Text('Jump over quiet gaps in the audio.'),
              value: controller.skipSilence,
              onChanged: (on) => change(skipSilence: on),
            ),
          ],
        ),
      ),
    ),
  );
}

Future<void> _showSleepSheet(
  BuildContext context,
  PlayerController controller,
) {
  void choose(BuildContext sheet, Duration? after) {
    controller.setSleepTimer(after);
    Navigator.pop(sheet);
  }

  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheet) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const ListTile(title: Text('Pause playback after')),
          for (final minutes in const [15, 30, 45, 60])
            ListTile(
              leading: const Icon(Icons.timer_outlined),
              title: Text('$minutes minutes'),
              onTap: () => choose(sheet, Duration(minutes: minutes)),
            ),
          ListTile(
            leading: const Icon(Icons.music_off_outlined),
            title: const Text('End of this song'),
            onTap: () => choose(sheet, null),
          ),
          if (controller.sleepTimerOn)
            ListTile(
              leading: const Icon(Icons.close_rounded),
              title: const Text('Turn off timer'),
              onTap: () {
                controller.cancelSleepTimer();
                Navigator.pop(sheet);
              },
            ),
        ],
      ),
    ),
  );
}

Future<void> showQueueSheet(BuildContext context, PlayerController controller) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => DefaultTabController(
      length: 2,
      child: _QueueSheet(controller: controller),
    ),
  );
}

class _QueueSheet extends StatelessWidget {
  const _QueueSheet({required this.controller});

  final PlayerController controller;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final queue = controller.upcomingQueue;
        final upNext = controller.upNext;
        return SafeArea(
          child: SizedBox(
            height: MediaQuery.sizeOf(context).height * 0.7,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 4, 24, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Queue',
                        style: Theme.of(context).textTheme.headlineSmall
                            ?.copyWith(fontWeight: FontWeight.w900),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        controller.queueMode.description,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                _QueueChips(controller: controller),
                const TabBar(
                  tabs: [
                    Tab(text: 'Queue'),
                    Tab(text: 'Recently played'),
                  ],
                ),
                Expanded(
                  child: TabBarView(
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const SizedBox(height: 8),
                          if (controller.currentSong case final song?)
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                              ),
                              child: ListTile(
                                leading: NovaArtwork(song: song, size: 48),
                                title: Text(
                                  controller.player.loopMode == LoopMode.one
                                      ? 'PLAYING NOW · ON REPEAT'
                                      : 'PLAYING NOW',
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w900,
                                    letterSpacing: 1.5,
                                  ),
                                ),
                                subtitle: Text(
                                  song.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                          const Divider(height: 24),
                          Expanded(
                            child: upNext.isEmpty
                                ? const Center(
                                    child: Padding(
                                      padding: EdgeInsets.all(32),
                                      child: Text(
                                        'Nothing plays after this song. Swipe a song left or use its menu to queue it.',
                                        textAlign: TextAlign.center,
                                      ),
                                    ),
                                  )
                                : CustomScrollView(
                                    slivers: [
                                      if (queue.isNotEmpty) ...[
                                        _queueHeading(
                                          context,
                                          'QUEUED · ${queue.length}',
                                        ),
                                        // Long-press a queued song to drag it to a new position.
                                        SliverPadding(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 12,
                                          ),
                                          sliver: SliverReorderableList(
                                            itemCount: queue.length,
                                            onReorderItem:
                                                controller.moveUpcoming,
                                            itemBuilder: (context, index) =>
                                                ReorderableDelayedDragStartListener(
                                                  // Index key: the same song may be queued twice.
                                                  key: ValueKey(index),
                                                  index: index,
                                                  child: Material(
                                                    type: MaterialType
                                                        .transparency,
                                                    child: _upNextTile(
                                                      context,
                                                      upNext,
                                                      index,
                                                      trailing: IconButton(
                                                        tooltip:
                                                            'Remove from queue',
                                                        onPressed: () =>
                                                            controller
                                                                .removeUpcomingAt(
                                                                  index,
                                                                ),
                                                        icon: const Icon(
                                                          Icons.close_rounded,
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                          ),
                                        ),
                                      ],
                                      if (upNext.length > queue.length) ...[
                                        _queueHeading(
                                          context,
                                          queue.isEmpty ? 'UP NEXT' : 'THEN',
                                        ),
                                        SliverPadding(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 12,
                                          ),
                                          sliver: SliverList.builder(
                                            itemCount:
                                                upNext.length - queue.length,
                                            itemBuilder: (context, index) =>
                                                _upNextTile(
                                                  context,
                                                  upNext,
                                                  queue.length + index,
                                                ),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                          ),
                        ],
                      ),
                      _RecentlyPlayed(controller: controller),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _queueHeading(BuildContext context, String text) => SliverToBoxAdapter(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 8),
      child: Text(
        text,
        style: Theme.of(context).textTheme.labelMedium
            ?.copyWith(fontWeight: FontWeight.w900, letterSpacing: 1.2),
      ),
    ),
  );

  /// A song in [upNext]; the first one is marked as playing next, unless
  /// Repeat One plays the current song again.
  Widget _upNextTile(
    BuildContext context,
    List<Song> upNext,
    int index, {
    Widget? trailing,
  }) {
    final song = upNext[index];
    final colors = Theme.of(context).colorScheme;
    final isNext = index == 0 && controller.player.loopMode != LoopMode.one;
    return ListTile(
      leading: NovaArtwork(song: song, size: 46),
      title: Text(song.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        isNext ? 'Next · ${song.artist}' : '${song.artist} · ${song.format}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: isNext
            ? TextStyle(color: colors.primary, fontWeight: FontWeight.w700)
            : null,
      ),
      trailing: trailing,
      onTap: () => controller.playUpNext(index),
    );
  }
}

/// Songs played before, newest first, from the listening history.
class _RecentlyPlayed extends StatefulWidget {
  const _RecentlyPlayed({required this.controller});

  final PlayerController controller;

  @override
  State<_RecentlyPlayed> createState() => _RecentlyPlayedState();
}

class _RecentlyPlayedState extends State<_RecentlyPlayed>
    with _SongSelection<_RecentlyPlayed> {
  List<Song> _songs = const [];

  @override
  List<Song> get selectableSongs => _songs;

  @override
  PlayerController get selectionPlayer => widget.controller;

  // The song playing now is only logged when it ends; count it already,
  // like Smart Playlists and Your Stats do.
  late final _history = ListeningHistory.instance.load().then(
    (history) => [...history, ?widget.controller.currentListen],
  );

  Future<void> _play(Song song) async {
    final controller = widget.controller;
    final wasPlaying = controller.currentSong != null;
    // Plays it now and keeps the queue: it goes first in line, then we skip.
    await controller.playNext(song);
    if (wasPlaying) await controller.next();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<PlayRecord>>(
      future: _history,
      builder: (context, snapshot) {
        final history = snapshot.data;
        if (history == null) {
          return const Center(child: CircularProgressIndicator());
        }
        final songs = _songs = recentlyPlayed(
          history,
          widget.controller.library,
        );
        if (songs.isEmpty) {
          return const Center(
            child: Padding(
              padding: EdgeInsets.all(32),
              child: Text(
                'Songs you play will show up here.',
                textAlign: TextAlign.center,
              ),
            ),
          );
        }
        final list = ListView.builder(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          itemCount: songs.length + 1,
          itemBuilder: (context, index) {
            if (index == 0) {
              if (selecting) {
                return const ListTile(
                  title: Text('Tap songs to add or remove them'),
                );
              }
              return ListTile(
                leading: const Icon(Icons.playlist_add_rounded),
                title: const Text('Make a playlist from these'),
                onTap: () {
                  // Closes the sheet: it would hide the saved message.
                  final navigator = Navigator.of(context)..pop();
                  openHistoryPlaylist(navigator, widget.controller);
                },
              );
            }
            final song = songs[index - 1];
            return ListTile(
              leading: NovaArtwork(song: song, size: 46),
              title: Text(
                song.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                song.artist,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: selecting
                  ? Icon(
                      selectedIds.contains(song.id)
                          ? Icons.check_circle_rounded
                          : Icons.radio_button_unchecked_rounded,
                      color: Theme.of(context).colorScheme.primary,
                    )
                  : null,
              onTap: () => selecting ? toggleSelected(song) : _play(song),
              onLongPress: () => toggleSelected(song),
            );
          },
        );
        return selectionScope(
          Column(
            children: [
              Expanded(child: list),
              if (selecting) selectionBar(),
            ],
          ),
        );
      },
    );
  }
}

class SettingsPage extends StatefulWidget {
  const SettingsPage({
    super.key,
    required this.initialMode,
    required this.themeController,
    required this.onModeChanged,
    required this.initialLevelling,
    required this.onLevellingChanged,
    required this.initialSmartShuffle,
    required this.onSmartShuffleChanged,
    required this.initialEndless,
    required this.onEndlessChanged,
    required this.player,
    required this.onBitPerfectChanged,
    required this.onReload,
    required this.onFindDuplicates,
    required this.equalizer,
    required this.songCount,
  });

  final QueueMode initialMode;
  final ThemeController themeController;
  final Future<void> Function(QueueMode mode) onModeChanged;
  final LevellingMode initialLevelling;
  final Future<void> Function(LevellingMode mode) onLevellingChanged;
  final SmartShuffle initialSmartShuffle;
  final Future<void> Function(SmartShuffle shuffle) onSmartShuffleChanged;
  final bool initialEndless;
  final Future<void> Function(bool on) onEndlessChanged;
  final PlayerController player;
  final Future<void> Function(bool on) onBitPerfectChanged;

  /// Reloads the library on the home screen.
  final Future<void> Function() onReload;
  final VoidCallback onFindDuplicates;
  final AndroidEqualizer? equalizer;
  final int Function() songCount;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  /// Bumped on every setState, so the Advanced page, a route of its own,
  /// shows changes made there.
  final _changed = ValueNotifier(0);

  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    _changed.value++;
  }

  late QueueMode _mode;
  late LevellingMode _levelling;
  late SmartShuffle _smartShuffle;
  late bool _endless = widget.initialEndless;
  late bool _bitPerfect = widget.player.bitPerfect;
  late final Future<bool> _bitPerfectSupported =
      MusicLibrary.bitPerfectSupported().catchError((Object _) => false);

  Future<void> _toggleBitPerfect(bool on) async {
    if (on) {
      final sure = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          icon: const Icon(Icons.volume_up_rounded),
          title: const Text('Turn down your DAC first'),
          content: const Text(
            'Bit-perfect output sends music to your USB DAC untouched, so '
            "the phone's volume no longer makes it quieter. If your DAC or "
            'headphones have no volume control of their own, it plays at full '
            'volume. Take your headphones off or turn the DAC down before '
            'you press play.\n\n'
            'Other apps are silent while Nova plays this way, and the '
            'equalizer and volume levelling may not apply.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('Turn on'),
            ),
          ],
        ),
      );
      if (sure != true) return;
    }
    setState(() => _bitPerfect = on);
    await widget.onBitPerfectChanged(on);
  }

  String _bitPerfectDetail(Map<String, Object?> status) {
    if (!_bitPerfect) {
      return 'Off. Sends each song to a USB DAC exactly as it is';
    }
    if (status['active'] == true) {
      final khz = ((status['sampleRate'] as int? ?? 0) / 1000).toStringAsFixed(
        1,
      );
      return 'Bit-perfect to ${status['device']}: $khz kHz / '
          '${status['encoding']}';
    }
    return (status['reason'] as String?) ??
        'On. Plays bit-perfect when a USB DAC is connected';
  }

  String? _lyricsFolder;
  String? _backupFolder;
  DateTime? _lastBackup;
  List<({String uri, String name})> _musicFolders = const [];
  bool _scanning = false;

  @override
  void initState() {
    super.initState();
    _mode = widget.initialMode;
    _levelling = widget.initialLevelling;
    _smartShuffle = widget.initialSmartShuffle;
    widget.themeController.addListener(_themeChanged);
    MusicLibrary().lyricsFolder().then((folder) {
      if (mounted) setState(() => _lyricsFolder = folder);
    });
    _refreshBackup();
    _refreshFolders();
    QualityScan.instance.load();
  }

  Future<void> _refreshBackup() async {
    final folder = await MusicLibrary().backupFolder();
    final last = await lastAutoBackup();
    if (mounted) {
      setState(() {
        _backupFolder = folder;
        _lastBackup = last;
      });
    }
  }

  Future<void> _pickBackupFolder() async {
    try {
      final folder = await MusicLibrary().pickBackupFolder();
      if (folder == null) return;
      // A first backup straight away, so the folder is known to work.
      final saved = await runAutoBackup(force: true);
      _notify(
        saved
            ? 'Backed up to $folder. Nova saves a new backup every week.'
            : 'Could not save to $folder. Pick another folder.',
      );
    } catch (_) {
      _notify('That folder could not be used.');
    }
    await _refreshBackup();
  }

  Future<void> _stopAutoBackup() async {
    await MusicLibrary().clearBackupFolder();
    await _refreshBackup();
  }

  Future<void> _refreshFolders() async {
    final folders = await MusicLibrary().musicFolders();
    if (mounted) setState(() => _musicFolders = folders);
  }

  /// Re-indexes storage (when [reindex]) and reloads the library, reporting the result.
  Future<void> _rescan({bool reindex = true}) async {
    if (_scanning) return;
    setState(() => _scanning = true);
    final before = widget.songCount();
    try {
      if (reindex) await MusicLibrary().rescanStorage();
      await widget.onReload();
      final after = widget.songCount();
      final change = after - before;
      _notify(
        'Library has ${_trackCount(after)}'
        '${change == 0 ? '' : ' (${change > 0 ? '+' : ''}$change)'}.',
      );
    } catch (_) {
      _notify('Rescan failed. Try again.');
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  Future<void> _backUp() async {
    try {
      final day = DateTime.now().toIso8601String().substring(0, 10);
      final saved = await MusicLibrary().saveTextFile(
        'nova-backup-$day.json',
        'application/json',
        await createBackup(),
      );
      if (saved) _notify('Backup saved');
    } catch (_) {
      _notify('The backup could not be saved.');
    }
  }

  Future<void> _restore() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Restore a backup?'),
        content: const Text(
          'Your playlists, settings and listening history are replaced by '
          'the backup, then Nova restarts.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Pick backup'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      final text = await MusicLibrary().openTextFile();
      if (text == null) return;
      await restoreBackup(text);
      await MusicLibrary().restartApp();
    } on FormatException {
      _notify('That file is not a Nova backup. Nothing was changed.');
    } catch (_) {
      _notify('The backup could not be read.');
    }
  }

  void _notify(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _pickLyricsFolder() async {
    final folder = await MusicLibrary().pickLyricsFolder();
    if (mounted) setState(() => _lyricsFolder = folder);
  }

  Future<void> _clearLyricsFolder() async {
    await MusicLibrary().clearLyricsFolder();
    if (mounted) setState(() => _lyricsFolder = null);
  }

  void _themeChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.themeController.removeListener(_themeChanged);
    _changed.dispose();
    super.dispose();
  }

  Future<void> _select(QueueMode mode) async {
    setState(() => _mode = mode);
    await widget.onModeChanged(mode);
  }

  /// A custom [base] is edited; any other theme is the start of a new one.
  void _editTheme(AppThemePreset base) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) =>
          ThemeEditorPage(controller: widget.themeController, base: base),
    ),
  );

  void _open(String title, Widget Function(BuildContext context) body) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => Scaffold(
          appBar: AppBar(title: Text(title)),
          body: ListenableBuilder(
            listenable: widget.themeController,
            builder: (context, _) => body(context),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final themes = widget.themeController;
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        children: [
          ListTile(
            leading: const Icon(Icons.palette_outlined),
            title: const Text('Appearance'),
            subtitle: Text('${themes.preset.name} / ${themes.mode.name}'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => _open('Appearance', _appearance),
          ),
          ListTile(
            leading: const Icon(Icons.text_fields_rounded),
            title: const Text('Font'),
            subtitle: Text(themes.font.name),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => _open('Font', _fonts),
          ),
          ListTile(
            leading: const Icon(Icons.format_size_rounded),
            title: const Text('Text size'),
            subtitle: Text(
              textScales.entries
                      .where((entry) => entry.value == themes.textScale)
                      .firstOrNull
                      ?.key ??
                  'Custom',
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => _open('Text size', _sizes),
          ),
          ListTile(
            leading: const Icon(Icons.auto_awesome_rounded),
            title: const Text('Look & feel'),
            subtitle: Text(
              looks
                      .where((look) => look.options == lookOptions.value)
                      .firstOrNull
                      ?.name ??
                  'Custom',
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => _open('Look & feel', _lookAndFeel),
          ),
          if (Theme.of(context).platform == TargetPlatform.android)
            ListTile(
              leading: const Icon(Icons.apps_rounded),
              title: const Text('App icon'),
              subtitle: const Text('Pick the icon on your home screen'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => _open('App icon', (_) => const AppIconPicker()),
            ),
          ListTile(
            leading: const Icon(Icons.folder_open_rounded),
            title: const Text('Music folders'),
            subtitle: Text(
              _musicFolders.isEmpty
                  ? 'Add folders Android does not index'
                  : '${_musicFolders.length} extra '
                        '${_musicFolders.length == 1 ? 'folder' : 'folders'}',
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => _open('Music folders', _folders),
          ),
          ListTile(
            leading: _scanning
                ? const SizedBox.square(
                    dimension: 24,
                    child: CircularProgressIndicator(strokeWidth: 2.5),
                  )
                : const Icon(Icons.refresh_rounded),
            title: const Text('Rescan library'),
            subtitle: Text(
              _scanning
                  ? 'Scanning your phone and SD card...'
                  : 'Find new, moved or deleted songs',
            ),
            onTap: _scanning ? null : _rescan,
          ),
          ListTile(
            leading: const Icon(Icons.shuffle_rounded),
            title: const Text('Shuffle'),
            subtitle: Text(_smartShuffle.enabled ? 'Smart' : 'Random'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => _open('Shuffle', _shuffle),
          ),
          if (widget.equalizer case final equalizer?)
            ListTile(
              leading: const Icon(Icons.equalizer_rounded),
              title: const Text('Equalizer'),
              subtitle: Text(
                !AdvancedEq.instance.on
                    ? 'Off'
                    : AdvancedEq.instance.mode == EqMode.basic
                    ? 'Basic'
                    : 'Advanced, ${AdvancedEq.instance.bandCount} bands',
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () async {
                await Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => EqualizerPage(equalizer: equalizer),
                  ),
                );
                if (mounted) setState(() {});
              },
            ),
          ListTile(
            leading: const Icon(Icons.save_alt_rounded),
            title: const Text('Back up'),
            subtitle: const Text(
              'Save playlists, settings and stats to a file',
            ),
            onTap: _backUp,
          ),
          ListTile(
            leading: const Icon(Icons.settings_backup_restore_rounded),
            title: const Text('Restore backup'),
            subtitle: const Text('Replace everything with a saved backup'),
            onTap: _restore,
          ),
          ListenableBuilder(
            listenable: BulkDownload.instance,
            builder: (context, _) {
              final bulk = BulkDownload.instance;
              return ListTile(
                leading: const Icon(Icons.download_for_offline_outlined),
                title: const Text('Download covers and lyrics'),
                subtitle: Text(
                  bulk.running
                      ? 'Downloading: ${bulk.done} of ${bulk.total}'
                      : 'Fill in missing covers and lyrics for the library',
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () {
                  bulk.restore(widget.player.library);
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          BulkDownloadPage(library: widget.player.library),
                    ),
                  );
                },
              );
            },
          ),
          SwitchListTile(
            secondary: const Icon(Icons.all_inclusive_rounded),
            title: const Text('Endless play'),
            subtitle: const Text(
              'When a list ends, keep playing similar songs from your library',
            ),
            value: _endless,
            onChanged: (on) async {
              setState(() => _endless = on);
              await widget.onEndlessChanged(on);
            },
          ),
          ListTile(
            leading: const Icon(Icons.queue_music_rounded),
            title: const Text('Queue'),
            subtitle: Text(_mode.title),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => _open('Queue', _queue),
          ),
          ListTile(
            leading: const Icon(Icons.tune_rounded),
            title: const Text('Advanced'),
            subtitle: const Text(
              'Themes, volume levelling, bit-perfect, lyrics folder, '
              'automatic backups, library checks',
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => _open('Advanced', _advanced),
          ),
        ],
      ),
    );
  }

  /// Settings most people never need, on their own page.
  Widget _advanced(BuildContext context) {
    final themes = widget.themeController;
    // Its own route: redraws on [_changed], not with the Settings page.
    return ValueListenableBuilder(
      valueListenable: _changed,
      builder: (context, _, _) => ListView(
        children: [
          ListTile(
            leading: const Icon(Icons.colorize_rounded),
            title: const Text('Create theme'),
            subtitle: const Text(
              'Pick colors and fonts, down to the search bar and mini player',
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => _editTheme(themes.preset),
          ),
          ListTile(
            leading: const Icon(Icons.volume_up_rounded),
            title: const Text('Volume levelling'),
            subtitle: Text(_levelling.title),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => _open('Volume levelling', _volumeLevelling),
          ),
          FutureBuilder(
            future: _bitPerfectSupported,
            builder: (context, supported) => supported.data != true
                ? const SizedBox.shrink()
                : ValueListenableBuilder(
                    valueListenable: widget.player.bitPerfectStatus,
                    builder: (context, status, _) => SwitchListTile(
                      secondary: const Icon(Icons.usb_rounded),
                      title: const Text('Bit-perfect USB output'),
                      subtitle: Text(_bitPerfectDetail(status)),
                      value: _bitPerfect,
                      onChanged: _toggleBitPerfect,
                    ),
                  ),
          ),
          ListTile(
            leading: const Icon(Icons.lyrics_outlined),
            title: const Text('Lyrics folder'),
            subtitle: Text(
              _lyricsFolder ??
                  'Not set. Pick a folder with .lrc files to use them.',
            ),
            trailing: _lyricsFolder == null
                ? const Icon(Icons.chevron_right_rounded)
                : IconButton(
                    tooltip: 'Stop using this folder',
                    onPressed: _clearLyricsFolder,
                    icon: const Icon(Icons.close_rounded),
                  ),
            onTap: _pickLyricsFolder,
          ),
          ListTile(
            leading: const Icon(Icons.translate_rounded),
            title: const Text('Translation languages'),
            subtitle: const Text('Delete downloaded language packs'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const TranslationModelsPage(),
              ),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.update_rounded),
            title: const Text('Automatic backups'),
            subtitle: Text(
              _backupFolder == null
                  ? 'Off. Pick a folder, ideally on the SD card, for a weekly backup.'
                  : 'Weekly to $_backupFolder, keeping the last $autoBackupKeep'
                        '${_lastBackup == null ? '' : '. Last: ${MaterialLocalizations.of(context).formatMediumDate(_lastBackup!)}'}',
            ),
            trailing: _backupFolder == null
                ? const Icon(Icons.chevron_right_rounded)
                : IconButton(
                    tooltip: 'Stop automatic backups',
                    onPressed: _stopAutoBackup,
                    icon: const Icon(Icons.close_rounded),
                  ),
            onTap: _pickBackupFolder,
          ),
          if (Theme.of(context).platform == TargetPlatform.android)
            ListenableBuilder(
              listenable: QualityScan.instance,
              builder: (context, _) {
                final scan = QualityScan.instance;
                final suspect = [
                  for (final song in QualityScan.losslessFiles(
                    widget.player.library,
                  ))
                    if (scan.qualityOf(song) case SpectrumQuality.fromLossy)
                      song,
                ].length;
                return ListTile(
                  leading: const Icon(Icons.verified_outlined),
                  title: const Text('Library quality scan'),
                  subtitle: Text(
                    scan.running
                        ? 'Scanning: ${scan.done} of ${scan.total}'
                        : scan.results.isEmpty
                        ? 'Find FLACs that were made from MP3s'
                        : '${scan.results.length} files checked · '
                              '$suspect probably from a lossy file',
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          QualityScanPage(library: widget.player.library),
                    ),
                  ),
                );
              },
            ),
          ListTile(
            leading: const Icon(Icons.content_copy_rounded),
            title: const Text('Duplicates'),
            subtitle: const Text('Find the same song in several files'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: widget.onFindDuplicates,
          ),
        ],
      ),
    );
  }

  Widget _appearance(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
      children: [
        const SizedBox(height: 12),
        SegmentedButton<ThemeMode>(
          segments: const [
            ButtonSegment(
              value: ThemeMode.system,
              icon: Icon(Icons.brightness_auto_rounded),
              label: Text('System'),
            ),
            ButtonSegment(
              value: ThemeMode.light,
              icon: Icon(Icons.light_mode_rounded),
              label: Text('Light'),
            ),
            ButtonSegment(
              value: ThemeMode.dark,
              icon: Icon(Icons.dark_mode_rounded),
              label: Text('Dark'),
            ),
          ],
          selected: {widget.themeController.mode},
          onSelectionChanged: (selection) {
            widget.themeController.selectMode(selection.first);
          },
        ),
        const SizedBox(height: 18),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: widget.themeController.allThemes.length,
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            childAspectRatio: 1.25,
          ),
          itemBuilder: (context, index) {
            final preset = widget.themeController.allThemes[index];
            final selected = widget.themeController.preset.id == preset.id;
            return Semantics(
              button: true,
              selected: selected,
              label: '${preset.name} theme',
              child: InkWell(
                onTap: () => widget.themeController.selectPreset(preset),
                borderRadius: BorderRadius.circular(20),
                child: Ink(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: preset.background,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: selected
                          ? preset.primary
                          : preset.foreground.withValues(alpha: 0.2),
                      width: selected ? 3 : 1,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          _ThemeDot(color: preset.primary),
                          const SizedBox(width: 6),
                          _ThemeDot(color: preset.secondary),
                          const Spacer(),
                          if (preset.isCustom)
                            IconButton(
                              tooltip: 'Edit ${preset.name}',
                              visualDensity: VisualDensity.compact,
                              onPressed: () => _editTheme(preset),
                              icon: Icon(
                                Icons.edit_rounded,
                                color: preset.foreground,
                                size: 20,
                              ),
                            ),
                          if (selected)
                            Icon(
                              Icons.check_circle_rounded,
                              color: preset.primary,
                              size: 20,
                            ),
                        ],
                      ),
                      // Shows the selected font in this theme's colors.
                      Text(
                        'Aa',
                        style: TextStyle(
                          color: preset.foreground,
                          fontSize: 26,
                        ),
                      ),
                      Text(
                        preset.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: preset.foreground,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
        const SizedBox(height: 18),
        OutlinedButton.icon(
          onPressed: () {
            _catalog = fetchThemeCatalog();
            _open('Get themes', _themeStore);
          },
          icon: const Icon(Icons.download_rounded),
          label: const Text('Get more themes'),
        ),
      ],
    );
  }

  Future<List<AppThemePreset>>? _catalog;

  Widget _themeStore(BuildContext context) {
    final themes = widget.themeController;
    return FutureBuilder(
      future: _catalog,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        final catalog = snapshot.data ?? const <AppThemePreset>[];
        // Installed themes stay removable even if the catalog dropped them.
        final shown = [
          ...catalog,
          ...themes.downloadedThemes.where(
            (theme) => catalog.every((item) => item.id != theme.id),
          ),
        ];
        return ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
          children: [
            if (snapshot.hasError)
              const Padding(
                padding: EdgeInsets.only(bottom: 16),
                child: Text(
                  'Could not load the theme catalog. Check your internet '
                  'connection and try again.',
                ),
              ),
            for (final preset in shown)
              Card(
                color: preset.background,
                child: ListTile(
                  leading: _ThemeDot(color: preset.primary),
                  title: Text(
                    preset.name,
                    style: TextStyle(
                      color: preset.foreground,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  subtitle: Text(
                    preset.brightness == Brightness.light ? 'Light' : 'Dark',
                    style: TextStyle(color: preset.secondary),
                  ),
                  trailing:
                      themes.downloadedThemes.any((t) => t.id == preset.id)
                      ? TextButton(
                          onPressed: () => themes.removeTheme(preset),
                          child: Text(
                            'Remove',
                            style: TextStyle(color: preset.primary),
                          ),
                        )
                      : FilledButton(
                          style: FilledButton.styleFrom(
                            backgroundColor: preset.primary,
                            foregroundColor: preset.background,
                          ),
                          onPressed: () async {
                            await themes.installTheme(preset);
                            await themes.selectPreset(preset);
                          },
                          child: const Text('Install'),
                        ),
                ),
              ),
          ],
        );
      },
    );
  }

  Future<void> _downloadFont(BuildContext context) async {
    final name = await pickGoogleFont(context);
    if (name == null || !context.mounted) return;
    final messenger = ScaffoldMessenger.of(context)
      ..showSnackBar(SnackBar(content: Text('Downloading ${name.trim()}...')));
    try {
      await widget.themeController.installFont(name.trim());
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('Installed ${name.trim()}')));
    } catch (_) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              'Could not download "${name.trim()}". Check the name on '
              'fonts.google.com and your internet connection.',
            ),
          ),
        );
    }
  }

  // Rebuilt by StatefulBuilder so the radio marks update inside the sub-page route.
  Widget _queue(BuildContext context) {
    return StatefulBuilder(
      builder: (context, setPageState) => ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
        children: [
          for (final mode in QueueMode.values)
            _ChoiceCard(
              selected: _mode == mode,
              title: Text(mode.title),
              body: Text(mode.description),
              onTap: () async {
                final saved = _select(mode);
                setPageState(() {});
                await saved;
              },
            ),
        ],
      ),
    );
  }

  Widget _volumeLevelling(BuildContext context) {
    return StatefulBuilder(
      builder: (context, setPageState) => ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
        children: [
          for (final mode in LevellingMode.values)
            _ChoiceCard(
              selected: _levelling == mode,
              title: Text(mode.title),
              body: Text(mode.description),
              onTap: () async {
                setState(() => _levelling = mode);
                setPageState(() {});
                await widget.onLevellingChanged(mode);
              },
            ),
        ],
      ),
    );
  }

  Widget _shuffle(BuildContext context) {
    return StatefulBuilder(
      builder: (context, setPageState) {
        void change(SmartShuffle shuffle) {
          setState(() => _smartShuffle = shuffle);
          setPageState(() {});
          widget.onSmartShuffleChanged(shuffle);
        }

        return ListView(
          padding: const EdgeInsets.symmetric(vertical: 12),
          children: [
            SwitchListTile(
              title: const Text('Smart shuffle'),
              subtitle: const Text(
                'Every song still plays, in a smarter order. Off is plain '
                'random. Turn shuffle on with the button on Now Playing.',
              ),
              value: _smartShuffle.enabled,
              onChanged: (enabled) => change(
                SmartShuffle(enabled: enabled, rules: _smartShuffle.rules),
              ),
            ),
            const Divider(),
            for (final rule in SmartShuffleRule.values)
              CheckboxListTile(
                title: Text(rule.title),
                subtitle: Text(rule.description),
                value: _smartShuffle.rules.contains(rule),
                onChanged: _smartShuffle.enabled
                    ? (ticked) => change(
                        SmartShuffle(
                          enabled: true,
                          rules: ticked == true
                              ? {..._smartShuffle.rules, rule}
                              : ({..._smartShuffle.rules}..remove(rule)),
                        ),
                      )
                    : null,
              ),
          ],
        );
      },
    );
  }

  Widget _lookAndFeel(BuildContext context) {
    final preview = waveformPeaks('preview', 40);
    final theme = Theme.of(context);
    void pick(LookOptions options) =>
        widget.themeController.selectLook(options);
    // Black like the now playing page's default, which the painter is drawn for.
    Widget miniPlayer(LookOptions options) => Container(
      height: 56,
      padding: const EdgeInsets.all(8),
      color: Colors.black,
      child: Row(
        children: [
          ClipPath(
            clipper: ArtShapeClipper(
              options.playerLayout == PlayerLayout.vinyl
                  ? ArtShape.circle
                  : options.artShape,
            ),
            child: Container(width: 40, height: 40, color: Colors.white70),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: CustomPaint(
              size: const Size.fromHeight(40),
              painter: _WaveformPainter(
                style: options.seekBar,
                peaks: preview,
                progress: 0.4,
              ),
            ),
          ),
        ],
      ),
    );
    return ValueListenableBuilder(
      valueListenable: lookOptions,
      builder: (context, current, _) => ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
        children: [
          Text('Looks', style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(
            'A look sets everything below at once; change any part after.',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          for (final look in looks)
            _ChoiceCard(
              selected: look.options == current,
              title: Text(look.name),
              body: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(look.description),
                  const SizedBox(height: 10),
                  miniPlayer(look.options),
                ],
              ),
              onTap: () => pick(look.options),
            ),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.copy_rounded),
                  label: const Text('Copy look'),
                  onPressed: () async {
                    await Clipboard.setData(
                      ClipboardData(text: lookCode(current)),
                    );
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Look code copied; paste it anywhere.'),
                        ),
                      );
                    }
                  },
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.content_paste_rounded),
                  label: const Text('Paste look'),
                  onPressed: () async {
                    final text = (await Clipboard.getData('text/plain'))?.text;
                    final pasted = text == null ? null : lookFromCode(text);
                    if (pasted != null) pick(pasted);
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            pasted == null
                                ? 'No look code on the clipboard.'
                                : 'Look applied.',
                          ),
                        ),
                      );
                    }
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),
          Text('Customize', style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          miniPlayer(current),
          for (final (heading, values) in lookChoices) ...[
            const SizedBox(height: 20),
            Text(heading, style: theme.textTheme.labelLarge),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final value in values)
                  ChoiceChip(
                    label: Text(lookTitle(value)),
                    selected: current.choices.contains(value),
                    onSelected: (_) => pick(current.withValue(value)),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              lookLabels[current.choices.firstWhere(
                    (choice) => choice.runtimeType == values.first.runtimeType,
                  )]!
                  .$2,
              style: theme.textTheme.bodySmall,
            ),
          ],
          const SizedBox(height: 20),
          Text('Extras', style: theme.textTheme.labelLarge),
          for (final extra in LookExtra.values)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(lookTitle(extra)),
              subtitle: Text(lookLabels[extra]!.$2),
              value: current.has(extra),
              onChanged: (on) async {
                if (extra == LookExtra.visualizer &&
                    on &&
                    !await MusicLibrary.requestAudioCapture()) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text(
                          'The visualizer needs the audio permission.',
                        ),
                      ),
                    );
                  }
                  return;
                }
                pick(lookOptions.value.withValue(extra, on: on));
              },
            ),
        ],
      ),
    );
  }

  // StatefulBuilder: the sub-page route does not rebuild with this State.
  Widget _folders(BuildContext context) {
    return StatefulBuilder(
      builder: (context, setPageState) {
        Future<void> change(Future<void> Function() action) async {
          await action();
          await _refreshFolders();
          setPageState(() {});
          await _rescan(reindex: false);
        }

        return ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
          children: [
            Text(
              'Nova already finds every song Android has indexed on your '
              'phone and SD card. Add a folder here to also include music '
              'Android skips, such as folders with a .nomedia file.',
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            for (final folder in _musicFolders)
              Card(
                child: ListTile(
                  leading: const Icon(Icons.folder_rounded),
                  title: Text(folder.name),
                  trailing: IconButton(
                    tooltip: 'Remove folder',
                    onPressed: () => change(
                      () => MusicLibrary().removeMusicFolder(folder.uri),
                    ),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ),
              ),
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: () => change(() async {
                await MusicLibrary().addMusicFolder();
              }),
              icon: const Icon(Icons.create_new_folder_outlined),
              label: const Text('Add folder'),
            ),
          ],
        );
      },
    );
  }

  Widget _fonts(BuildContext context) {
    final themes = widget.themeController;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
      children: [
        for (final font in themes.allFonts)
          _ChoiceCard(
            selected: themes.font.id == font.id,
            trailing: themes.downloadedFonts.contains(font)
                ? IconButton(
                    tooltip: 'Remove ${font.name}',
                    onPressed: () => themes.removeFont(font),
                    icon: const Icon(Icons.delete_outline_rounded),
                  )
                : null,
            // 'Roboto' is Android's platform font, so System previews as itself.
            title: Text(
              font.name,
              style: TextStyle(fontFamily: font.family ?? 'Roboto'),
            ),
            body: Text(
              'The quick brown fox jumps over the lazy dog. 0123456789',
              style: TextStyle(fontFamily: font.family ?? 'Roboto'),
            ),
            onTap: () => themes.selectFont(font),
          ),
        OutlinedButton.icon(
          onPressed: () => _downloadFont(context),
          icon: const Icon(Icons.download_rounded),
          label: const Text('Download a font'),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: () => _catalogFonts(context),
          icon: const Icon(Icons.font_download_outlined),
          label: const Text('Fonts from Typographic Systems'),
        ),
      ],
    );
  }

  /// Fonts from fonts/catalog.json, fetched when the sheet opens.
  Future<void> _catalogFonts(BuildContext context) {
    final themes = widget.themeController;
    final catalog = fetchFontCatalog();
    return showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: FutureBuilder<List<CatalogFont>>(
          future: catalog,
          builder: (sheet, snapshot) {
            if (snapshot.hasError) {
              return const ListTile(
                leading: Icon(Icons.cloud_off_rounded),
                title: Text('Could not load the list. Check your connection.'),
              );
            }
            final fonts = snapshot.data;
            if (fonts == null) {
              return const Padding(
                padding: EdgeInsets.all(32),
                child: Center(child: CircularProgressIndicator()),
              );
            }
            return ListView(
              shrinkWrap: true,
              children: [
                for (final font in fonts)
                  ListTile(
                    leading: const Icon(Icons.text_fields_rounded),
                    title: Text(font.name),
                    subtitle: Text('${font.by} · ${font.license}'),
                    trailing: themes.allFonts.any((f) => f.name == font.name)
                        ? const Icon(Icons.check_rounded)
                        : const Icon(Icons.download_rounded),
                    onTap: () async {
                      Navigator.pop(sheet);
                      final messenger = ScaffoldMessenger.of(context)
                        ..showSnackBar(
                          SnackBar(
                            content: Text('Downloading ${font.name}...'),
                          ),
                        );
                      try {
                        await themes.installFont(
                          font.name,
                          download: () => downloadCatalogFont(font),
                        );
                        messenger
                          ..hideCurrentSnackBar()
                          ..showSnackBar(
                            SnackBar(content: Text('Installed ${font.name}')),
                          );
                      } catch (_) {
                        messenger
                          ..hideCurrentSnackBar()
                          ..showSnackBar(
                            SnackBar(
                              content: Text(
                                'Could not download ${font.name}. '
                                'Check your connection.',
                              ),
                            ),
                          );
                      }
                    },
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _sizes(BuildContext context) {
    final themes = widget.themeController;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
      children: [
        for (final entry in textScales.entries)
          _ChoiceCard(
            selected: themes.textScale == entry.value,
            title: Text(entry.key),
            body: Text('${(entry.value * 100).round()}% of the normal size'),
            onTap: () => themes.selectTextScale(entry.value),
          ),
      ],
    );
  }
}

class _ChoiceCard extends StatelessWidget {
  const _ChoiceCard({
    required this.selected,
    required this.title,
    required this.body,
    required this.onTap,
    this.trailing,
  });

  final bool selected;
  final Widget title;
  final Widget body;
  final VoidCallback onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Semantics(
        button: true,
        selected: selected,
        child: Card(
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    selected
                        ? Icons.radio_button_checked_rounded
                        : Icons.radio_button_unchecked_rounded,
                    color: selected ? colors.primary : colors.onSurfaceVariant,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        DefaultTextStyle.merge(
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                          child: title,
                        ),
                        const SizedBox(height: 6),
                        DefaultTextStyle.merge(
                          style: TextStyle(color: colors.onSurfaceVariant),
                          child: body,
                        ),
                      ],
                    ),
                  ),
                  ?trailing,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ThemeDot extends StatelessWidget {
  const _ThemeDot({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 18,
      height: 18,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }
}

/// The queues as chips: tap to switch, long-press to rename or delete.
class _QueueChips extends StatelessWidget {
  const _QueueChips({required this.controller});

  final PlayerController controller;

  Future<void> _manage(BuildContext context, int index) async {
    final queues = QueueSet.instance;
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.edit_rounded),
              title: Text('Rename ${queues.queues[index].name}'),
              onTap: () => Navigator.pop(sheet, 'rename'),
            ),
            if (queues.queues.length > 1)
              ListTile(
                leading: const Icon(Icons.delete_outline_rounded),
                title: Text('Delete ${queues.queues[index].name}'),
                subtitle: const Text('Its songs stay in your library'),
                onTap: () => Navigator.pop(sheet, 'delete'),
              ),
          ],
        ),
      ),
    );
    if (!context.mounted) return;
    if (action == 'delete') return queues.delete(index, controller);
    if (action == 'rename') {
      final name = TextEditingController(text: queues.queues[index].name);
      final value = await showDialog<String>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('Rename queue'),
          content: TextField(
            controller: name,
            autofocus: true,
            onSubmitted: (text) => Navigator.pop(dialog, text),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, name.text),
              child: const Text('Rename'),
            ),
          ],
        ),
      );
      name.dispose();
      if (value != null) await queues.rename(index, value);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: QueueSet.instance,
    builder: (context, _) {
      final queues = QueueSet.instance;
      // One queue needs no switcher.
      if (queues.queues.length < 2) return const SizedBox.shrink();
      return SizedBox(
        height: 48,
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          children: [
            for (final (i, queue) in queues.queues.indexed)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: GestureDetector(
                  onLongPress: () => _manage(context, i),
                  child: ChoiceChip(
                    label: Text('${queue.name} · ${queue.ids.length}'),
                    selected: i == queues.active,
                    onSelected: (_) async {
                      final ok = await queues.switchTo(i, controller);
                      if (!ok && context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              'None of the songs in ${queue.name} are on '
                              'this phone any more.',
                            ),
                          ),
                        );
                      }
                    },
                  ),
                ),
              ),
          ],
        ),
      );
    },
  );
}

/// Long-press selection of several songs, with a bar of actions for them.
mixin _SongSelection<T extends StatefulWidget> on State<T> {
  /// Ids of the ticked songs; selecting while not empty.
  final Set<String> selectedIds = {};

  /// The songs on screen in order; Select all and the actions follow it.
  List<Song> get selectableSongs;

  PlayerController get selectionPlayer;

  /// Set on a playlist's page, to remove songs from it.
  String? get selectionPlaylist => null;

  bool get selecting => selectedIds.isNotEmpty;

  void toggleSelected(Song song) {
    if (!selecting) HapticFeedback.selectionClick();
    setState(() {
      if (!selectedIds.remove(song.id)) selectedIds.add(song.id);
    });
  }

  List<Song> get _selection => [
    for (final song in selectableSongs)
      if (selectedIds.contains(song.id)) song,
  ];

  /// The ticked songs in list order; clears the selection.
  List<Song> _takeSelection() {
    final songs = _selection;
    setState(selectedIds.clear);
    return songs;
  }

  void _notify(String message, {SnackBarAction? action}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          action: action,
          duration: const Duration(seconds: 8),
        ),
      );
  }

  /// Back leaves selection before it leaves the page.
  Widget selectionScope(Widget child) => PopScope(
    canPop: !selecting,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) setState(selectedIds.clear);
    },
    child: child,
  );

  Future<void> _queueSelection() async {
    final songs = _takeSelection();
    try {
      for (final song in songs) {
        await selectionPlayer.addToQueue(song);
      }
      _notify('Added ${_trackCount(songs.length)} to queue');
    } catch (_) {
      _notify('Could not update the queue.');
    }
  }

  Future<void> _newQueueSelection() async {
    final songs = _takeSelection();
    final set = QueueSet.instance;
    if (!await set.addNew(songs)) {
      return _notify('You have $maxQueues queues. Delete one first.');
    }
    final index = set.queues.length - 1;
    _notify(
      'Made ${set.queues[index].name} with ${_trackCount(songs.length)}',
      action: SnackBarAction(
        label: 'Play',
        onPressed: () => set.switchTo(index, selectionPlayer),
      ),
    );
  }

  Future<void> _removeSelection(String playlist) async {
    final songs = _takeSelection();
    await PlaylistStore.instance.removeAll(playlist, songs);
    _notify('Removed ${_trackCount(songs.length)} from $playlist');
  }

  Future<void> _trashSelection() async {
    if (await _trash(_selection, selectionPlayer.library, _notify) && mounted) {
      setState(selectedIds.clear);
    }
  }

  Future<void> _playNextOne(Song song) async {
    final idle = selectionPlayer.currentSong == null;
    try {
      await selectionPlayer.playNext(song);
      _notify(idle ? 'Playing ${song.title}' : 'Playing ${song.title} next');
    } catch (_) {
      _notify('Could not update the queue.');
    }
  }

  Widget selectionBar() {
    final playlist = selectionPlaylist;
    return Material(
      color: Theme.of(context).colorScheme.surfaceContainerHigh,
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            IconButton(
              tooltip: 'Cancel selection',
              onPressed: () => setState(selectedIds.clear),
              icon: const Icon(Icons.close_rounded),
            ),
            Expanded(child: Text('${selectedIds.length} selected')),
            IconButton(
              tooltip: 'Select all',
              onPressed: () => setState(
                () => selectedIds.addAll(selectableSongs.map((s) => s.id)),
              ),
              icon: const Icon(Icons.select_all_rounded),
            ),
            IconButton(
              tooltip: 'Add to queue',
              onPressed: _queueSelection,
              icon: const Icon(Icons.queue_music_rounded),
            ),
            IconButton(
              tooltip: 'Add to another queue',
              onPressed: () => _showAddToQueues(
                context,
                _takeSelection(),
                selectionPlayer,
                _notify,
              ),
              icon: const Icon(Icons.add_to_queue_rounded),
            ),
            IconButton(
              tooltip: 'New queue',
              onPressed: _newQueueSelection,
              icon: const Icon(Icons.library_add_rounded),
            ),
            IconButton(
              tooltip: 'Add to playlist',
              onPressed: () => showAddToPlaylist(context, _takeSelection()),
              icon: const Icon(Icons.playlist_add_rounded),
            ),
            if (playlist != null)
              IconButton(
                tooltip: 'Remove from $playlist',
                onPressed: () => _removeSelection(playlist),
                icon: const Icon(Icons.playlist_remove_rounded),
              ),
            // Rarer actions go in a menu so the bar fits a phone's width.
            PopupMenuButton<VoidCallback>(
              tooltip: 'More',
              onSelected: (action) => action(),
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: () => _editTags(context, _takeSelection()).then(
                    (message) => message == null ? null : _notify(message),
                  ),
                  child: const ListTile(
                    leading: Icon(Icons.edit_outlined),
                    title: Text('Edit tags'),
                  ),
                ),
                PopupMenuItem(
                  value: _trashSelection,
                  child: const ListTile(
                    leading: Icon(Icons.delete_outline_rounded),
                    title: Text('Move to trash'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
