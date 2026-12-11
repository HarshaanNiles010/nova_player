import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'player_controller.dart';
import 'song.dart';

const maxQueues = 20;
const _key = 'queues';

/// One queue: its songs in play order, the playing one and where in it.
class NamedQueue {
  NamedQueue(this.name, this.ids, {this.index = 0, this.positionMs = 0});

  factory NamedQueue.fromJson(Map<String, dynamic> json) => NamedQueue(
    json['name'] as String,
    (json['ids'] as List<dynamic>).cast<String>().toList(),
    index: json['index'] as int? ?? 0,
    positionMs: json['ms'] as int? ?? 0,
  );

  String name;
  List<String> ids;
  int index;
  int positionMs;

  Map<String, Object> toJson() => {
    'name': name,
    'ids': ids,
    'index': index,
    'ms': positionMs,
  };
}

/// Up to [maxQueues] queues, Musicolet style: the player plays the active
/// one, and each other one keeps its songs and its place until you switch
/// back to it.
class QueueSet extends ChangeNotifier {
  QueueSet._();

  static final instance = QueueSet._();

  List<NamedQueue> queues = [NamedQueue('Queue 1', [])];
  int active = 0;

  NamedQueue get current => queues[active];

  Future<void> load() async {
    final raw = (await SharedPreferences.getInstance()).getString(_key);
    if (raw == null) return;
    try {
      final json = jsonDecode(raw) as Map<String, dynamic>;
      final loaded = [
        for (final q in json['queues'] as List<dynamic>)
          NamedQueue.fromJson(q as Map<String, dynamic>),
      ];
      if (loaded.isEmpty) return;
      queues = loaded;
      active = (json['active'] as int? ?? 0).clamp(0, loaded.length - 1);
      notifyListeners();
    } catch (_) {
      // A damaged entry: start with one empty queue rather than fail.
    }
  }

  Future<void> _save() async {
    await (await SharedPreferences.getInstance()).setString(
      _key,
      jsonEncode({'active': active, 'queues': queues}),
    );
  }

  /// Copies what the player is playing into the active queue and saves.
  Future<void> saveActive(PlayerController player) async {
    final snapshot = player.snapshot();
    if (snapshot == null) return;
    current
      ..ids = [for (final song in snapshot.songs) song.id]
      ..index = snapshot.index
      ..positionMs = snapshot.position.inMilliseconds;
    await _save();
  }

  /// [queue]'s songs still in [library], and where to start among them.
  static ({List<Song> songs, int index})? resolve(
    NamedQueue queue,
    List<Song> library,
  ) {
    final byId = {for (final song in library) song.id: song};
    final playing = queue.index < queue.ids.length
        ? queue.ids[queue.index]
        : null;
    final songs = [for (final id in queue.ids) ?byId[id]];
    if (songs.isEmpty) return null;
    // Deleted songs shift the playing one; find it by id, else the start.
    final at = songs.indexWhere((song) => song.id == playing);
    return (songs: songs, index: at < 0 ? 0 : at);
  }

  /// Leaves the active queue where it is and plays queue [index] from its
  /// place, playing on if the player was playing. False when none of its
  /// songs are left.
  Future<bool> switchTo(int index, PlayerController player) async {
    if (index == active || index < 0 || index >= queues.length) return true;
    final playing = player.player.playing;
    await saveActive(player);
    final target = queues[index];
    final resolved = resolve(target, player.library);
    if (resolved == null) return false;
    active = index;
    notifyListeners();
    await player.restore(
      resolved.songs,
      resolved.index,
      // The saved spot belongs to the saved song; a moved index starts over.
      resolved.songs[resolved.index].id ==
              target.ids.elementAtOrNull(target.index)
          ? Duration(milliseconds: target.positionMs)
          : Duration.zero,
      play: playing,
    );
    await _save();
    return true;
  }

  /// Keeps the active queue and starts a new one playing [song]. False when
  /// there are already [maxQueues].
  Future<bool> playInNew(Song song, PlayerController player) async {
    if (queues.length >= maxQueues) return false;
    await saveActive(player);
    queues.add(NamedQueue(_freeName(), [song.id]));
    active = queues.length - 1;
    notifyListeners();
    await player.restore([song], 0, Duration.zero, play: true);
    await _save();
    return true;
  }

  /// Adds [songs] to the end of queue [index], one that is not playing.
  Future<void> addTo(int index, List<Song> songs) async {
    assert(index != active, 'the playing queue is the player\'s');
    queues[index].ids.addAll([for (final song in songs) song.id]);
    notifyListeners();
    await _save();
  }

  /// A new queue holding [songs], left waiting until switched to. False when
  /// there are already [maxQueues].
  Future<bool> addNew(List<Song> songs) async {
    if (queues.length >= maxQueues) return false;
    queues.add(NamedQueue(_freeName(), [for (final song in songs) song.id]));
    notifyListeners();
    await _save();
    return true;
  }

  String _freeName() {
    final names = {for (final q in queues) q.name};
    var n = queues.length + 1;
    while (names.contains('Queue $n')) {
      n++;
    }
    return 'Queue $n';
  }

  Future<void> rename(int index, String name) async {
    if (name.trim().isEmpty) return;
    queues[index].name = name.trim();
    notifyListeners();
    await _save();
  }

  /// Deletes queue [index]; the active one hands over to its neighbour
  /// first. The last queue stays.
  Future<void> delete(int index, PlayerController player) async {
    if (queues.length == 1) return;
    if (index == active) {
      final next = index == queues.length - 1 ? index - 1 : index + 1;
      if (!await switchTo(next, player)) active = next;
    }
    queues.removeAt(index);
    if (active > index) active--;
    notifyListeners();
    await _save();
  }
}
