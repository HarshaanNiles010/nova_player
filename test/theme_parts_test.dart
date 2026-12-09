import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nova_player/theme.dart';

void main() {
  const base = AppThemePreset(
    id: 'custom_1',
    name: 'Mine',
    brightness: Brightness.dark,
    background: Color(0xFF000000),
    surface: Color(0xFF111111),
    foreground: Color(0xFFFFFFFF),
    primary: Color(0xFFFF0000),
    secondary: Color(0xFF00FF00),
    parts: {
      ThemePart.miniPlayer: (color: Color(0xFFFFEE00), font: null),
      ThemePart.lyrics: (color: null, font: 'inter'),
    },
  );

  test('part colors and fonts survive a save and load', () {
    final json = base.toJson();
    final loaded = AppThemePreset.fromJson(json);
    expect(loaded.parts, base.parts);
    expect(loaded.isCustom, isTrue);
  });

  test('themes without parts, or with unknown ones, still load', () {
    final json = base.toJson()
      ..remove('parts')
      ..['parts'] = {
        'notAPart': {'color': '#123456'},
      };
    expect(AppThemePreset.fromJson(json).parts, isEmpty);
    expect(AppThemePreset.fromJson(base.toJson()..remove('parts')).parts, {});
  });

  testWidgets('a surface part gets its color and readable text', (
    tester,
  ) async {
    late ThemeData seen;
    await tester.pumpWidget(
      MaterialApp(
        theme: NovaTheme.build(
          base,
          Brightness.dark,
          partFont: (id) => 'Inter',
        ),
        home: ThemedPart(
          ThemePart.miniPlayer,
          child: Builder(
            builder: (context) {
              seen = Theme.of(context);
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    expect(seen.colorScheme.surfaceContainerHigh, const Color(0xFFFFEE00));
    // Yellow is light, so its text turns black.
    expect(seen.colorScheme.onSurface, Colors.black);
    expect(
      ThemedPart.styleOf(
        tester.element(find.byType(SizedBox)),
        ThemePart.lyrics,
      )?.font,
      'Inter',
    );
  });
}
