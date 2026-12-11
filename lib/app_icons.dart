import 'package:flutter/material.dart';

import 'music_library.dart';

/// Launcher icons the user can switch between. Each name matches an
/// `.Icon<name>` activity-alias in the manifest and a picture in
/// assets/app_icons, all made by tool/make_icon.py.
const appIcons = [
  'Default',
  'Daylight',
  'Ember',
  'Ocean',
  'Vinyl',
  'Equalizer',
  'Note',
  'Play',
  'Ripple',
  'Cassette',
];

/// The launcher icon as a launcher's rounded square shows it.
class AppIconPreview extends StatelessWidget {
  const AppIconPreview({super.key, required this.name, this.size = 56});

  final String name;
  final double size;

  @override
  Widget build(BuildContext context) => Image.asset(
    'assets/app_icons/${name.toLowerCase()}.png',
    width: size,
    height: size,
    semanticLabel: '$name icon',
  );
}

/// Settings page listing [appIcons]; tapping one switches the launcher icon.
class AppIconPicker extends StatefulWidget {
  const AppIconPicker({super.key});

  @override
  State<AppIconPicker> createState() => _AppIconPickerState();
}

class _AppIconPickerState extends State<AppIconPicker> {
  String? _current;

  @override
  void initState() {
    super.initState();
    MusicLibrary().getAppIcon().then((name) {
      if (mounted) setState(() => _current = name);
    });
  }

  Future<void> _choose(String name) async {
    if (name == _current) return;
    try {
      await MusicLibrary().setAppIcon(name);
      if (!mounted) return;
      setState(() => _current = name);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Icon changed. Your launcher may take a few seconds, '
            'and you may need to add Nova to the home screen again.',
          ),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not change the icon.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) => ListView(
    children: [
      for (final name in appIcons)
        ListTile(
          leading: AppIconPreview(name: name, size: 44),
          title: Text(name),
          trailing: name == _current ? const Icon(Icons.check_rounded) : null,
          onTap: _current == null ? null : () => _choose(name),
        ),
    ],
  );
}
