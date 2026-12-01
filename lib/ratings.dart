import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'song.dart';

/// 1–5 star ratings by [Song.key], saved in shared preferences (so backups
/// include them). Unrated songs are 0.
class Ratings extends ChangeNotifier {
  Ratings._();

  // shortcut: one app-wide store, like PlaylistStore.
  static final instance = Ratings._().._load();

  static const _key = 'ratings';
  Map<String, int> _stars = {};

  int of(Song song) => _stars[song.key] ?? 0;

  /// Sets [song]'s rating; 0 clears it.
  Future<void> rate(Song song, int stars) async {
    stars == 0 ? _stars.remove(song.key) : _stars[song.key] = stars;
    notifyListeners();
    await (await SharedPreferences.getInstance()).setString(
      _key,
      jsonEncode(_stars),
    );
  }

  @visibleForTesting
  void restore(Map<String, int> stars) {
    _stars = {...stars};
    notifyListeners();
  }

  Future<void> _load() async {
    final json = (await SharedPreferences.getInstance()).getString(_key);
    if (json != null) {
      _stars = (jsonDecode(json) as Map<String, dynamic>).cast<String, int>();
      notifyListeners();
    }
  }
}

/// How much a rating moves a song in smart shuffle: unrated 1, one star
/// 0.6 up to five stars 1.4.
double ratingWeight(int stars) => stars == 0 ? 1 : 0.4 + stars * 0.2;
