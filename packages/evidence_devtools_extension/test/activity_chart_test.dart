import 'package:evidence_devtools_extension/src/connection/timeline.dart';
import 'package:evidence_devtools_extension/src/ui/activity_chart.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_connection.dart';

void main() {
  test('counts by second and kind, the newest last', () {
    final bars = ActivityChart.countPerSecond([
      newEntry(1),
      newEntry(3),
      newEntry(3, kind: EntryKind.rule),
      newEntry(3, kind: EntryKind.rule),
    ]);
    expect(bars, hasLength(ActivityChart.seconds));
    expect(bars.last, {EntryKind.write: 1, EntryKind.rule: 2});
    expect(bars[ActivityChart.seconds - 2], isEmpty);
    expect(bars[ActivityChart.seconds - 3], {EntryKind.write: 1});
  });

  test('leaves out what is older than the chart', () {
    final bars = ActivityChart.countPerSecond([newEntry(0), newEntry(90)]);
    expect(bars.expand((bar) => bar.values), [1]);
  });

  test('is empty without entries', () {
    expect(
      ActivityChart.countPerSecond(const []).every((bar) => bar.isEmpty),
      isTrue,
    );
  });
}
