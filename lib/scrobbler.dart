import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'listening_history.dart';
import 'song.dart';

/// Settings keys starting with this are left out of backups and kept
/// through a restore: they hold secrets like the ListenBrainz token.
const secretKeyPrefix = 'secret_';

const _tokenKey = '${secretKeyPrefix}listenbrainz_token';
const _userKey = 'listenbrainz_user';
const _pendingKey = 'listenbrainz_pending';
final _api = Uri.parse('https://api.listenbrainz.org');
const _client = 'Nova Player';

/// ListenBrainz's rule: a listen counts after half the song or 4 minutes.
bool scrobbles(PlayRecord record) =>
    record.listenedMs >= 240000 ||
    (record.lengthMs > 0 && record.listenedMs * 2 >= record.lengthMs);

/// One listen as ListenBrainz's submit API wants it.
Map<String, Object> listenJson(PlayRecord record) => {
  'listened_at': record.start.millisecondsSinceEpoch ~/ 1000,
  'track_metadata': trackMetadata(
    title: record.title,
    artist: record.artist,
    album: record.album,
    lengthMs: record.lengthMs,
  ),
};

Map<String, Object> trackMetadata({
  required String title,
  required String artist,
  required String album,
  required int lengthMs,
}) => {
  'artist_name': artist,
  'track_name': title,
  // MediaStore's placeholder is not a real album.
  if (album.isNotEmpty && album != 'Unknown album') 'release_name': album,
  'additional_info': {
    if (lengthMs > 0) 'duration_ms': lengthMs,
    'media_player': _client,
    'submission_client': _client,
  },
};

/// Sends listens to ListenBrainz. Listens wait on the phone until they are
/// sent, so none are lost while offline.
class Scrobbler extends ChangeNotifier {
  Scrobbler._();

  static final instance = Scrobbler._();

  /// The connected ListenBrainz user; null when scrobbling is off.
  String? user;

  /// Listens not sent yet.
  int waiting = 0;

  Future<void>? _sending;

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    user = prefs.getString(_tokenKey) == null
        ? null
        : prefs.getString(_userKey);
    waiting = prefs.getStringList(_pendingKey)?.length ?? 0;
    notifyListeners();
    unawaited(flush());
  }

  /// Checks [token] with ListenBrainz and saves it; returns the user name,
  /// or null when ListenBrainz does not accept it. Throws when offline.
  Future<String?> connect(String token) async {
    final reply = await _request('GET', '/1/validate-token', token.trim());
    final json = jsonDecode(reply.body) as Map<String, dynamic>;
    if (reply.status != 200 || json['valid'] != true) return null;
    final name = json['user_name'] as String;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_tokenKey, token.trim());
    await prefs.setString(_userKey, name);
    user = name;
    notifyListeners();
    unawaited(flush());
    return name;
  }

  /// Stops scrobbling; listens not sent yet are dropped.
  Future<void> disconnect() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_tokenKey);
    await prefs.remove(_userKey);
    await prefs.remove(_pendingKey);
    user = null;
    waiting = 0;
    notifyListeners();
  }

  /// Queues [record] when it counts as a listen, then tries to send.
  Future<void> listened(PlayRecord record) async {
    if (user == null || !scrobbles(record)) return;
    final prefs = await SharedPreferences.getInstance();
    final pending = [
      ...?prefs.getStringList(_pendingKey),
      jsonEncode(listenJson(record)),
    ];
    await prefs.setStringList(_pendingKey, pending);
    waiting = pending.length;
    notifyListeners();
    unawaited(flush());
  }

  /// Tells ListenBrainz what is playing; best effort, never queued.
  Future<void> nowPlaying(Song song) async {
    final token = (await SharedPreferences.getInstance()).getString(_tokenKey);
    if (token == null) return;
    try {
      await _request(
        'POST',
        '/1/submit-listens',
        token,
        body: {
          'listen_type': 'playing_now',
          'payload': [
            {
              'track_metadata': trackMetadata(
                title: song.title,
                artist: song.artist,
                album: song.album,
                lengthMs: song.duration.inMilliseconds,
              ),
            },
          ],
        },
      );
    } catch (_) {}
  }

  /// Sends waiting listens, 100 at a time; one send runs at a time.
  Future<void> flush() =>
      _sending ??= _flush().whenComplete(() => _sending = null);

  Future<void> _flush() async {
    final prefs = await SharedPreferences.getInstance();
    while (true) {
      final token = prefs.getString(_tokenKey);
      final pending = prefs.getStringList(_pendingKey) ?? const [];
      if (token == null || pending.isEmpty) return;
      final batch = pending.take(100).toList();
      try {
        final reply = await _request(
          'POST',
          '/1/submit-listens',
          token,
          body: {
            'listen_type': batch.length == 1 ? 'single' : 'import',
            'payload': [for (final listen in batch) jsonDecode(listen)],
          },
        );
        // 400: ListenBrainz will never take these; sending them again would
        // block every later listen. Anything else (a revoked token, a server
        // down): keep them for the next try.
        if (reply.status != 200 && reply.status != 400) return;
      } catch (_) {
        return; // offline: try again with the next listen or start
      }
      // Listens queued while sending stay; only the sent ones go.
      final now = prefs.getStringList(_pendingKey) ?? const [];
      final left = now.skip(batch.length).toList();
      await prefs.setStringList(_pendingKey, left);
      waiting = left.length;
      notifyListeners();
    }
  }

  Future<({int status, String body})> _request(
    String method,
    String path,
    String token, {
    Object? body,
  }) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    try {
      final request = await client.openUrl(method, _api.resolve(path));
      request.headers
        ..set(HttpHeaders.authorizationHeader, 'Token $token')
        ..set(
          HttpHeaders.userAgentHeader,
          'Nova Player (https://github.com/HarshaanNiles010/nova_player)',
        );
      if (body != null) {
        request.headers.contentType = ContentType.json;
        request.write(jsonEncode(body));
      }
      final response = await request.close().timeout(
        const Duration(seconds: 20),
      );
      final text = await response.transform(utf8.decoder).join();
      return (status: response.statusCode, body: text);
    } finally {
      client.close(force: true);
    }
  }
}
