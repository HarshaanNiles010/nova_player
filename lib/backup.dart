import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'listening_history.dart';
import 'music_library.dart';
import 'scrobbler.dart';

const _formatKey = 'nova_backup';
const _formatVersion = 1;

/// Every setting (playlists, smart playlists, favourites, themes, queue...)
/// plus the listening history, as one JSON text.
Future<String> createBackup() async {
  final prefs = await SharedPreferences.getInstance();
  return encodeBackup({
    for (final key in prefs.getKeys())
      // Tokens stay on this phone, out of files that may be shared.
      if (!key.startsWith(secretKeyPrefix)) key: prefs.get(key)!,
  }, await ListeningHistory.instance.exportText());
}

String encodeBackup(Map<String, Object> settings, String history) => jsonEncode(
  {_formatKey: _formatVersion, 'settings': settings, 'history': history},
);

/// Reads a backup made by [encodeBackup]; throws [FormatException] for any
/// other file, so a wrong pick never overwrites the user's data.
({Map<String, Object> settings, String history}) decodeBackup(String text) {
  final Object? json;
  try {
    json = jsonDecode(text);
  } on FormatException {
    throw const FormatException('Not a Nova backup');
  }
  if (json is! Map<String, dynamic> ||
      json[_formatKey] != _formatVersion ||
      json['settings'] is! Map<String, dynamic> ||
      json['history'] is! String) {
    throw const FormatException('Not a Nova backup');
  }
  final settings = <String, Object>{};
  for (final MapEntry(:key, :value)
      in (json['settings'] as Map<String, dynamic>).entries) {
    settings[key] = switch (value) {
      final String v => v,
      final bool v => v,
      final int v => v,
      final double v => v,
      final List<dynamic> v when v.every((e) => e is String) =>
        v.cast<String>().toList(),
      _ => throw FormatException('Bad value for $key'),
    };
  }
  return (settings: settings, history: json['history'] as String);
}

/// Replaces all settings and the listening history with [text]'s.
Future<void> restoreBackup(String text) async {
  final backup = decodeBackup(text);
  final prefs = await SharedPreferences.getInstance();
  // This phone's tokens survive the restore; a backup never brings any.
  for (final key in prefs.getKeys().toList()) {
    if (!key.startsWith(secretKeyPrefix)) await prefs.remove(key);
  }
  for (final MapEntry(:key, :value) in backup.settings.entries) {
    if (key.startsWith(secretKeyPrefix)) continue;
    switch (value) {
      case final String v:
        await prefs.setString(key, v);
      case final bool v:
        await prefs.setBool(key, v);
      case final int v:
        await prefs.setInt(key, v);
      case final double v:
        await prefs.setDouble(key, v);
      case final List<String> v:
        await prefs.setStringList(key, v);
    }
  }
  await ListeningHistory.instance.importText(backup.history);
}

const autoBackupKeep = 5;
const autoBackupEvery = Duration(days: 7);
const _lastAutoBackupKey = 'auto_backup_last';

/// "nova-auto-backup-2026-12-09.json": dated, so names sort oldest first.
String autoBackupName(DateTime day) =>
    'nova-auto-backup-${day.toIso8601String().substring(0, 10)}.json';

bool autoBackupDue(DateTime? last, DateTime now) =>
    last == null || now.difference(last) >= autoBackupEvery;

/// When the last automatic backup was saved, if ever.
Future<DateTime?> lastAutoBackup() async {
  final ms = (await SharedPreferences.getInstance()).getInt(_lastAutoBackupKey);
  return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
}

/// Saves a backup to the picked folder when one is due (or [force]d).
/// True when one was written.
Future<bool> runAutoBackup({bool force = false}) async {
  final library = MusicLibrary();
  if (await library.backupFolder() == null) return false;
  final now = DateTime.now();
  if (!force && !autoBackupDue(await lastAutoBackup(), now)) return false;
  final written = await library.writeAutoBackup(
    autoBackupName(now),
    await createBackup(),
    autoBackupKeep,
  );
  if (written) {
    await (await SharedPreferences.getInstance()).setInt(
      _lastAutoBackupKey,
      now.millisecondsSinceEpoch,
    );
  }
  return written;
}
