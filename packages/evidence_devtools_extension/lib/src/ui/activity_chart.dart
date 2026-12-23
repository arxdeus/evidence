import 'dart:math';

import 'package:devtools_app_shared/ui.dart';
import 'package:evidence_devtools_extension/src/connection/timeline.dart';
import 'package:evidence_devtools_extension/src/ui/style.dart';
import 'package:material_ui/material_ui.dart';

/// How busy the app was: one bar for every second, one color for every kind.
class ActivityChart extends StatelessWidget {
  /// Creates a chart of [entries], which are in the order of time.
  const ActivityChart(this.entries, {super.key});

  /// The recorded entries.
  final List<TimelineEntry> entries;

  /// How many seconds the chart covers.
  static const seconds = 60;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bars = countPerSecond(entries);
    final highest = bars.map(_total).fold(0, max);
    return SizedBox(
      height: 56,
      child: Stack(
        children: [
          Positioned.fill(
            child: CustomPaint(
              painter: _BarPainter(bars, max(highest, 1), theme.colorScheme),
            ),
          ),
          Positioned(
            left: denseSpacing,
            top: densePadding,
            child: Text(
              'Last $seconds s, at most $highest per second',
              style: theme.subtleTextStyle.copyWith(fontSize: smallFontSize),
            ),
          ),
        ],
      ),
    );
  }

  /// The number of entries of every kind in each of the last [seconds], the
  /// newest last. The clock of the app may differ from the one here, so the
  /// newest entry is the end.
  static List<Map<EntryKind, int>> countPerSecond(List<TimelineEntry> entries) {
    final bars = List.generate(seconds, (_) => <EntryKind, int>{});
    if (entries.isEmpty) return bars;
    final end = entries.last.time;
    for (final entry in entries.reversed) {
      final age = end.difference(entry.time).inSeconds;
      if (age >= seconds) break;
      // The clock of a device may have been set back.
      if (age < 0) continue;
      bars[seconds - 1 - age].update(
        entry.kind,
        (count) => count + 1,
        ifAbsent: () => 1,
      );
    }
    return bars;
  }

  static int _total(Map<EntryKind, int> bar) =>
      bar.values.fold(0, (sum, count) => sum + count);
}

/// The kind of object behind a kind of entry.
ObjectKind kindOf(EntryKind entry) => switch (entry) {
  EntryKind.write => ObjectKind.fact,
  EntryKind.rule => ObjectKind.rule,
  EntryKind.event => ObjectKind.event,
};

class _BarPainter extends CustomPainter {
  const _BarPainter(this.bars, this.highest, this.colors);

  final List<Map<EntryKind, int>> bars;
  final int highest;
  final ColorScheme colors;

  /// The space for the text above the bars.
  static const _top = 18.0;

  @override
  void paint(Canvas canvas, Size size) {
    final width = size.width / bars.length;
    final unit = (size.height - _top) / highest;
    for (final (index, bar) in bars.indexed) {
      var bottom = size.height;
      for (final kind in EntryKind.values) {
        final height = (bar[kind] ?? 0) * unit;
        if (height == 0) continue;
        final area = Rect.fromLTWH(
          index * width + 1,
          bottom - height,
          max(width - 2, 1),
          height,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(area, const Radius.circular(1.5)),
          Paint()..color = kindOf(kind).colorIn(colors).withValues(alpha: 0.85),
        );
        bottom -= height;
      }
    }
  }

  @override
  bool shouldRepaint(_BarPainter old) =>
      old.bars != bars || old.colors != colors;
}
