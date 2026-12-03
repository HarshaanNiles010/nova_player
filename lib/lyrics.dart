class LyricLine {
  const LyricLine(this.time, this.text);

  /// Null when the lyrics have no timestamps.
  final Duration? time;
  final String text;
}

final _timestamp = RegExp(r'\[(\d{1,3}):(\d{1,2}(?:[.:]\d{1,3})?)\]');

/// Whether [raw] has at least one LRC timestamp.
bool isSyncedLyrics(String raw) => _timestamp.hasMatch(raw);

/// [lines] as LRC, each "[mm:ss.xx]text"; lines without a time are left out.
String toLrc(List<LyricLine> lines) => [
  for (final line in lines)
    if (line.time case final time?)
      '[${time.inMinutes.toString().padLeft(2, '0')}:'
          '${(time.inMilliseconds % 60000 / 1000).toStringAsFixed(2).padLeft(5, '0')}]'
          '${line.text}',
].join('\n');

/// [lines] as text to edit: LRC when synced, so saving keeps the times.
String editableLyrics(List<LyricLine> lines) =>
    lines.any((line) => line.time != null)
    ? toLrc(lines)
    : lines.map((line) => line.text).join('\n');

/// Parses LRC ("[mm:ss.xx]text"); text without timestamps becomes plain lines.
/// Metadata tags like [ar:...] are dropped.
List<LyricLine> parseLyrics(String raw) {
  final timed = <LyricLine>[];
  final plain = <LyricLine>[];
  for (final line in raw.replaceAll('\r', '').split('\n')) {
    final stamps = _timestamp.allMatches(line).toList();
    if (stamps.isEmpty) {
      final trimmed = line.trim();
      final isTag = RegExp(r'^\[[a-zA-Z]+:.*\]$').hasMatch(trimmed);
      if (trimmed.isNotEmpty && !isTag) plain.add(LyricLine(null, trimmed));
      continue;
    }
    final text = line.substring(stamps.last.end).trim();
    for (final stamp in stamps) {
      final seconds = double.parse(stamp.group(2)!.replaceAll(':', '.'));
      timed.add(
        LyricLine(
          Duration(
            minutes: int.parse(stamp.group(1)!),
            milliseconds: (seconds * 1000).round(),
          ),
          text,
        ),
      );
    }
  }
  if (timed.isEmpty) return plain;
  return timed..sort((a, b) => a.time!.compareTo(b.time!));
}

/// Index of the line being sung at [position], or -1 before the first line.
int activeLyricIndex(List<LyricLine> lines, Duration position) {
  var active = -1;
  for (var i = 0; i < lines.length; i++) {
    final time = lines[i].time;
    if (time == null || time > position) break;
    active = i;
  }
  return active;
}

/// How many lines fit on a shared lyrics card.
const maxPickedLines = 5;

/// Ticks or unticks line [index]; false when the card is already full.
bool togglePickedLine(Set<int> picked, int index) {
  if (picked.remove(index)) return true;
  if (picked.length >= maxPickedLines) return false;
  picked.add(index);
  return true;
}
