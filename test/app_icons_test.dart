import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nova_player/app_icons.dart';

void main() {
  test('every app icon has a launcher alias and only Default starts on', () {
    final manifest = File('android/app/src/main/AndroidManifest.xml')
        .readAsStringSync();
    final aliases = RegExp(
      r'android:name="\.Icon(\w+)"\s+android:targetActivity="\.MainActivity"\s+android:enabled="(\w+)"',
    ).allMatches(manifest).map((m) => (m[1], m[2])).toList();
    expect(aliases, [
      for (final name in appIcons) (name, name == 'Default' ? 'true' : 'false'),
    ]);
    for (final icon in appIcons) {
      final name = icon.toLowerCase();
      expect(File('assets/app_icons/$name.png').existsSync(), isTrue);
      if (icon == 'Default') continue;
      expect(
        File('android/app/src/main/res/mipmap-anydpi-v26/ic_launcher_$name.xml')
            .existsSync(),
        isTrue,
        reason: name,
      );
    }
  });
}
