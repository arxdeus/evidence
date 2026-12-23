import 'package:evidence_devtools_extension/src/heap/collector.dart';
import 'package:evidence_devtools_extension/src/heap/inspection.dart';
import 'package:evidence_devtools_extension/src/inspector_controller.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_connection.dart';

void main() {
  late FakeConnection app;
  setUp(() => app = FakeConnection());

  /// Runs [body] with a controller whose timers obey the fake clock.
  void check(
    String name,
    Future<void> Function(WidgetTester tester, InspectorController inspector)
    body,
  ) => testWidgets(name, (tester) async {
    final inspector = InspectorController(app);
    await tester.pump();
    await body(tester, inspector);
    inspector.dispose();
    await tester.pump(const Duration(seconds: 1));
    expect(app.isClosed, isTrue);
  });

  List<String> names(InspectorController inspector) => [
    for (final fact in inspector.visibleFacts.value) fact.name,
  ];

  check('shows the facts by name', (tester, inspector) async {
    expect(names(inspector), [
      'broken',
      'Cart.count',
      'isEmpty',
      'items',
      'lazy',
      'unread',
    ]);
  });

  check('filters by kind and text', (tester, inspector) async {
    inspector.filter.value = FactFilter.failed;
    expect(names(inspector), ['broken']);
    inspector.filter.value = FactFilter.facts;
    expect(names(inspector), ['items']);
    inspector.filter.value = FactFilter.unused;
    expect(names(inspector), ['broken', 'isEmpty', 'lazy', 'unread']);
    inspector
      ..filter.value = FactFilter.all
      ..query.value = 'BOOL';
    expect(names(inspector), ['isEmpty']);
  });

  check('renews the snapshot, but not too often', (tester, inspector) async {
    app.snapshot = shop(duration: const Duration(milliseconds: 200));
    await inspector.refresh();
    final before = app.snapshotReads;
    await tester.pump(const Duration(seconds: 1));
    expect(app.snapshotReads, before, reason: 'a read has taken 200 ms');
    inspector.isAutomatic.value = false;
    await tester.pump(const Duration(seconds: 9));
    expect(app.snapshotReads, before);
  });

  check('keeps the last snapshot after an error', (tester, inspector) async {
    app.failure = 'gone';
    await inspector.refresh();
    expect(inspector.error.value, contains('gone'));
    expect(inspector.snapshot.value, isNotNull);
    app.failure = null;
    await tester.pump();
    await inspector.refresh();
    expect(inspector.error.value, isNull);
  });

  check('knows an app without evidence', (tester, inspector) async {
    app.snapshot = null;
    await inspector.refresh();
    expect(inspector.isMissing.value, isTrue);
  });

  group('the timeline', () {
    check('may be unavailable', (tester, inspector) async {
      await tester.pump(const Duration(milliseconds: 500));
      expect(inspector.timelineStatus.value, TimelineStatus.unavailable);
    });

    check('collects entries in order', (tester, inspector) async {
      app.entries = [newEntry(1), newEntry(2, id: 2)];
      await tester.pump(const Duration(milliseconds: 500));
      app.entries = [...?app.entries, newEntry(3, id: 99)];
      await tester.pump(const Duration(milliseconds: 500));
      expect(inspector.entries.value.map((entry) => entry.number), [1, 2, 3]);
      expect(inspector.entries.value.map(inspector.nameOf), [
        'items',
        'Cart.count',
        'Fact<int>',
      ]);
      expect(inspector.timelineStatus.value, TimelineStatus.recording);
    });

    check('starts again after a restart of the app', (tester, inspector) async {
      app.entries = [newEntry(7)];
      await tester.pump(const Duration(milliseconds: 500));
      app.entries = [newEntry(1), newEntry(2)];
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
      expect(inspector.entries.value.map((entry) => entry.number), [7, 1, 2]);
    });

    check('stops while paused', (tester, inspector) async {
      app.entries = [];
      await tester.pump(const Duration(milliseconds: 500));
      inspector.toggleRecording();
      app.entries = [newEntry(1)];
      await tester.pump(const Duration(seconds: 2));
      expect(inspector.entries.value, isEmpty);
      inspector.toggleRecording();
      await tester.pump(const Duration(milliseconds: 500));
      expect(inspector.entries.value, hasLength(1));
      inspector.clearTimeline();
      expect(inspector.entries.value, isEmpty);
    });

    check('saves snapshots while nothing happens', (tester, inspector) async {
      app.entries = [];
      await tester.pump(const Duration(milliseconds: 500));
      final before = app.snapshotReads;
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 500));
      }
      expect(app.snapshotReads, before);
      app.entries = [newEntry(1)];
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
      expect(app.snapshotReads, before + 1);
    });
  });

  group('a selection', () {
    check('is inspected', (tester, inspector) async {
      inspector.selectAny(1);
      await tester.pump();
      expect(inspector.selection.value?.collector, Collector.facts);
      expect(inspector.inspection.value?.holders, ['Session.user']);
      inspector.selectAny(8);
      await tester.pump();
      expect(inspector.selection.value?.collector, Collector.scopes);
      expect(app.inspected, [1, 8]);
    });

    check('may be gone', (tester, inspector) async {
      app.inspection = null;
      inspector.selectAny(1);
      await tester.pump();
      expect(inspector.isGone.value, isTrue);
      app.inspection = const Inspection();
      inspector.inspectAgain();
      await tester.pump();
      expect(inspector.isGone.value, isFalse);
    });

    check('ignores what the snapshot does not know', (tester, inspector) async {
      inspector.selectAny(12345);
      expect(inspector.selection.value, isNull);
    });
  });
}
