import 'package:flutter/material.dart';
import 'package:flutter_colorpicker/flutter_colorpicker.dart';
import 'package:google_fonts/google_fonts.dart';

import 'theme.dart';

/// Makes a new theme from [base], or edits [base] when it is a custom theme.
class ThemeEditorPage extends StatefulWidget {
  const ThemeEditorPage({
    super.key,
    required this.controller,
    required this.base,
  });

  final ThemeController controller;
  final AppThemePreset base;

  @override
  State<ThemeEditorPage> createState() => _ThemeEditorPageState();
}

class _ThemeEditorPageState extends State<ThemeEditorPage> {
  late final _name = TextEditingController(
    text: widget.base.isCustom ? widget.base.name : 'My theme',
  );
  late Brightness _brightness = widget.base.brightness;
  late final _colors = <String, Color>{
    'Background': widget.base.background,
    'Cards and bars': widget.base.surface,
    'Text': widget.base.foreground,
    'Accent': widget.base.primary,
    'Second accent': widget.base.secondary,
  };
  late final _parts = {...widget.base.parts};

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  AppThemePreset get _draft => AppThemePreset(
    id: widget.base.isCustom
        ? widget.base.id
        : 'custom_${DateTime.now().millisecondsSinceEpoch}',
    name: _name.text.trim().isEmpty ? 'My theme' : _name.text.trim(),
    brightness: _brightness,
    background: _colors['Background']!,
    surface: _colors['Cards and bars']!,
    foreground: _colors['Text']!,
    primary: _colors['Accent']!,
    secondary: _colors['Second accent']!,
    parts: {
      for (final MapEntry(:key, :value) in _parts.entries)
        if (value.color != null || value.font != null) key: value,
    },
  );

  Future<void> _save() async {
    final theme = _draft;
    await widget.controller.installTheme(theme);
    await widget.controller.selectPreset(theme);
    if (mounted) Navigator.pop(context);
  }

  Future<void> _delete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text('Delete ${widget.base.name}?'),
        content: const Text('This theme and its colors are gone for good.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await widget.controller.removeTheme(widget.base);
    if (mounted) Navigator.pop(context);
  }

  void _setPart(ThemePart part, {Color? color, String? font}) => setState(
    () => _parts[part] = (
      color: color ?? _parts[part]?.color,
      font: font ?? _parts[part]?.font,
    ),
  );

  Future<void> _editPart(ThemePart part) async {
    final style = _parts[part];
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.palette_outlined),
              title: const Text('Pick a color'),
              subtitle: Text(part.colorHint),
              onTap: () => Navigator.pop(sheet, 'color'),
            ),
            ListTile(
              leading: const Icon(Icons.text_fields_rounded),
              title: const Text('Pick a font'),
              onTap: () => Navigator.pop(sheet, 'font'),
            ),
            if (style?.color != null)
              ListTile(
                leading: const Icon(Icons.format_color_reset_outlined),
                title: const Text('Use the theme color'),
                onTap: () => Navigator.pop(sheet, 'reset color'),
              ),
            if (style?.font != null)
              ListTile(
                leading: const Icon(Icons.format_clear_rounded),
                title: const Text('Use the app font'),
                onTap: () => Navigator.pop(sheet, 'reset font'),
              ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    switch (action) {
      case 'color':
        final color = await pickColor(
          context,
          style?.color ?? _colors['Accent']!,
          part.label,
        );
        if (color != null) _setPart(part, color: color);
      case 'font':
        final id = await pickFontId(context, widget.controller);
        if (id != null) _setPart(part, font: id);
      case 'reset color':
        setState(() => _parts[part] = (color: null, font: style?.font));
      case 'reset font':
        setState(() => _parts[part] = (color: style?.color, font: null));
    }
  }

  String _fontName(String id) =>
      widget.controller.allFonts
          .where((font) => font.id == id)
          .firstOrNull
          ?.name ??
      'Missing font';

  @override
  Widget build(BuildContext context) {
    final draft = _draft;
    final contrast = contrastRatio(draft.foreground, draft.background);
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.base.isCustom ? 'Edit theme' : 'Create theme'),
        actions: [
          if (widget.base.isCustom)
            IconButton(
              tooltip: 'Delete theme',
              onPressed: _delete,
              icon: const Icon(Icons.delete_outline_rounded),
            ),
          TextButton(onPressed: _save, child: const Text('Save')),
        ],
      ),
      body: Column(
        children: [
          // The preview stays in view while the options scroll.
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
            child: Theme(
              data: NovaTheme.build(
                draft,
                draft.brightness,
                fontFamily: widget.controller.font.family,
                partFont: widget.controller.familyOf,
              ),
              child: const _ThemePreview(),
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
              children: [
                TextField(
                  controller: _name,
                  decoration: const InputDecoration(labelText: 'Name'),
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 16),
                SegmentedButton<Brightness>(
                  segments: const [
                    ButtonSegment(
                      value: Brightness.light,
                      icon: Icon(Icons.light_mode_rounded),
                      label: Text('Light'),
                    ),
                    ButtonSegment(
                      value: Brightness.dark,
                      icon: Icon(Icons.dark_mode_rounded),
                      label: Text('Dark'),
                    ),
                  ],
                  selected: {_brightness},
                  onSelectionChanged: (value) =>
                      setState(() => _brightness = value.first),
                ),
                _heading(context, 'Theme colors'),
                for (final MapEntry(:key, :value) in _colors.entries)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: _Swatch(color: value),
                    title: Text(key),
                    subtitle: Text(_hex(value)),
                    onTap: () async {
                      final color = await pickColor(context, value, key);
                      if (color != null) setState(() => _colors[key] = color);
                    },
                  ),
                if (contrast < 4.5)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.warning_amber_rounded),
                    title: const Text('Text may be hard to read'),
                    subtitle: Text(
                      'Text on the background has a contrast of '
                      '${contrast.toStringAsFixed(1)}:1. Aim for 4.5:1 or more.',
                    ),
                  ),
                _heading(context, 'Parts of the app'),
                Text(
                  'Give a part its own color or font. Parts you leave alone '
                  'follow the theme.',
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
                for (final part in ThemePart.values)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: _Swatch(color: _parts[part]?.color),
                    title: Text(part.label),
                    subtitle: Text(
                      [
                        if (_parts[part]?.color case final color?)
                          _hex(color)
                        else
                          'Theme color',
                        if (_parts[part]?.font case final font?)
                          _fontName(font)
                        else
                          'App font',
                      ].join(' · '),
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => _editPart(part),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _heading(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.only(top: 24, bottom: 4),
    child: Text(text, style: Theme.of(context).textTheme.titleMedium),
  );
}

String _hex(Color color) =>
    '#${(color.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

class _Swatch extends StatelessWidget {
  const _Swatch({required this.color});

  /// Null shows an empty ring: the part follows the theme.
  final Color? color;

  @override
  Widget build(BuildContext context) => Container(
    width: 32,
    height: 32,
    decoration: BoxDecoration(
      color: color,
      shape: BoxShape.circle,
      border: Border.all(color: Theme.of(context).colorScheme.outline),
    ),
  );
}

/// A color wheel in a dialog; null when cancelled.
Future<Color?> pickColor(BuildContext context, Color start, String title) {
  var picked = start;
  return showDialog<Color>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text(title),
      content: SingleChildScrollView(
        child: ColorPicker(
          pickerColor: start,
          onColorChanged: (color) => picked = color,
          paletteType: PaletteType.hueWheel,
          enableAlpha: false,
          hexInputBar: true,
          labelTypes: const [],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialog, picked),
          child: const Text('Use color'),
        ),
      ],
    ),
  );
}

/// Picks a font for a part: an installed one, or a Google font, which is
/// downloaded first. Returns the [AppFont] id, or null.
Future<String?> pickFontId(
  BuildContext context,
  ThemeController controller,
) async {
  final name = await pickGoogleFont(context, installed: controller.allFonts);
  if (name == null || !context.mounted) return null;
  if (controller.allFonts.where((font) => font.name == name).firstOrNull
      case final font?) {
    return font.id;
  }
  final messenger = ScaffoldMessenger.of(context)
    ..showSnackBar(SnackBar(content: Text('Downloading $name...')));
  try {
    await controller.installFont(name, select: false);
    messenger.hideCurrentSnackBar();
    return AppFont.downloaded(name).id;
  } catch (_) {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('Could not download $name. Check your connection.'),
        ),
      );
    return null;
  }
}

/// Searchable list of every Google Fonts family, each shown in its own face;
/// [installed] fonts are listed first. Returns the family name.
Future<String?> pickGoogleFont(
  BuildContext context, {
  List<AppFont> installed = const [],
}) => showModalBottomSheet<String>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (sheet) => _FontPicker(installed: installed),
);

class _FontPicker extends StatefulWidget {
  const _FontPicker({required this.installed});

  final List<AppFont> installed;

  @override
  State<_FontPicker> createState() => _FontPickerState();
}

class _FontPickerState extends State<_FontPicker> {
  static final _google = GoogleFonts.asMap().keys.toList();
  var _query = '';

  @override
  Widget build(BuildContext context) {
    final query = _query.toLowerCase();
    bool matches(String name) => name.toLowerCase().contains(query);
    final installed = widget.installed.where((font) => matches(font.name));
    final names = {for (final font in widget.installed) font.name};
    final google = _google
        .where((name) => !names.contains(name) && matches(name))
        .toList();
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.8,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: TextField(
              autofocus: true,
              decoration: const InputDecoration(
                hintText: 'Search Google Fonts',
                prefixIcon: Icon(Icons.search_rounded),
              ),
              onChanged: (value) => setState(() => _query = value.trim()),
            ),
          ),
          Expanded(
            child: ListView.builder(
              itemCount: installed.length + google.length,
              itemBuilder: (context, index) {
                if (index < installed.length) {
                  final font = installed.elementAt(index);
                  return ListTile(
                    title: Text(
                      font.name,
                      style: TextStyle(fontFamily: font.family ?? 'Roboto'),
                    ),
                    trailing: const Icon(Icons.check_rounded),
                    onTap: () => Navigator.pop(context, font.name),
                  );
                }
                final name = google[index - installed.length];
                return ListTile(
                  // Fetched and cached by google_fonts as the row scrolls in.
                  title: Text(name, style: GoogleFonts.getFont(name)),
                  trailing: const Icon(Icons.download_rounded),
                  onTap: () => Navigator.pop(context, name),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// A small screen of the parts a theme can color, drawn with the theme.
class _ThemePreview extends StatelessWidget {
  const _ThemePreview();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      height: 220,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: theme.scaffoldBackgroundColor,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Row(
          children: [
            ThemedPart(
              ThemePart.drawer,
              child: Builder(
                builder: (context) => Container(
                  width: 64,
                  color: Theme.of(context).drawerTheme.backgroundColor,
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: const Column(
                    children: [
                      Icon(Icons.music_note_rounded),
                      SizedBox(height: 16),
                      Icon(Icons.album_rounded),
                      SizedBox(height: 16),
                      Icon(Icons.settings_rounded),
                    ],
                  ),
                ),
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ThemedPart(
                      ThemePart.searchBar,
                      child: Builder(
                        builder: (context) => Container(
                          height: 32,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          color: Theme.of(context).colorScheme.surfaceContainer,
                          child: const Row(
                            children: [
                              Icon(Icons.search_rounded, size: 18),
                              SizedBox(width: 6),
                              Text('Search'),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const ThemedPart(
                      ThemePart.songList,
                      child: Padding(
                        padding: EdgeInsets.symmetric(vertical: 6),
                        child: Text('A song in the list'),
                      ),
                    ),
                    ThemedPart(
                      ThemePart.nowPlaying,
                      child: Text(
                        'Now playing title',
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                    ThemedPart(
                      ThemePart.lyrics,
                      child: Builder(
                        builder: (context) => Text(
                          'A line of lyrics',
                          style: TextStyle(
                            fontFamily:
                                ThemedPart.styleOf(
                                  context,
                                  ThemePart.lyrics,
                                )?.font ??
                                'JetBrainsMonoNF',
                          ),
                        ),
                      ),
                    ),
                    ThemedPart(
                      ThemePart.progressBar,
                      child: Builder(
                        builder: (context) => Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: LinearProgressIndicator(
                            value: 0.4,
                            color: Theme.of(context).colorScheme.onSurface,
                            backgroundColor: Theme.of(context)
                                .colorScheme
                                .onSurface
                                .withValues(alpha: 0.2),
                          ),
                        ),
                      ),
                    ),
                    const Spacer(),
                    ThemedPart(
                      ThemePart.miniPlayer,
                      child: Builder(
                        builder: (context) => Material(
                          color: Theme.of(context)
                              .colorScheme
                              .surfaceContainerHigh,
                          borderRadius: BorderRadius.circular(12),
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(10, 4, 4, 4),
                            child: Row(
                              children: [
                                const Expanded(child: Text('Mini player')),
                                ThemedPart(
                                  ThemePart.playerControls,
                                  child: IconButton.filled(
                                    onPressed: () {},
                                    icon: const Icon(Icons.play_arrow_rounded),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
