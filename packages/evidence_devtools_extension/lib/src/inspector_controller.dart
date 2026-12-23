import 'dart:async';
import 'dart:math';

import 'package:evidence/evidence.dart';
import 'package:evidence_devtools_extension/src/connection/app_connection.dart';
import 'package:evidence_devtools_extension/src/connection/timeline.dart';
import 'package:evidence_devtools_extension/src/heap/collector.dart';
import 'package:evidence_devtools_extension/src/heap/inspection.dart';
import 'package:evidence_devtools_extension/src/heap/snapshot.dart';

/// Which facts to show.
enum FactFilter {
  /// All of them.
  all('All'),

  /// Those that the app writes.
  facts('Facts'),

  /// Those that are computed.
  rules('Rules'),

  /// Rules that have thrown an error.
  failed('Failed'),

  /// Those that nobody listens to and no live rule reads.
  unused('Not observed');

  const FactFilter(this.title);

  /// The text on the button.
  final String title;

  /// Whether to show [fact].
  bool accepts(FactInfo fact) => switch (this) {
    all => true,
    facts => !fact.isDerived,
    rules => fact.isDerived,
    failed => fact.hasFailed,
    unused => fact.listenerCount == 0 && fact.readers.isEmpty,
  };
}

/// Whether the timeline can be shown.
enum TimelineStatus {
  /// The first answer has not arrived yet.
  unknown,

  /// The app does not call `enableEvidenceTimeline`.
  unavailable,

  /// The app records changes.
  recording,

  /// The user has paused the recording.
  paused,
}

/// The object that the details pane shows.
typedef Selection = ({Collector collector, int id});

/// The state of the tab for one connected isolate.
final class InspectorController with Scope {
  /// Starts to read from [connection].
  InspectorController(this.connection) {
    whenPresent(selection, (_, selected) => _inspect(selected));
    periodic(_tickLength, _tick);
    onDispose(() => unawaited(connection.close()));
    unawaited(refresh());
  }

  /// The inspected app.
  final AppConnection connection;

  static const _maxEntries = 5000;
  static const _tickLength = Duration(milliseconds: 500);

  late final _reads = pipeline(transformer: droppable());
  late final _looks = pipeline(transformer: restartable());
  late final _polls = pipeline(transformer: droppable());

  /// The last known state of the app.
  late final snapshot = fact<Snapshot?>(null);

  /// Why there is no newer [snapshot].
  late final error = fact<String?>(null);

  /// Whether the app is known not to use evidence.
  late final isMissing = fact(false);

  /// Whether the snapshot is renewed without a click.
  late final isAutomatic = fact(true);

  /// The text to look for in names, types and values.
  late final query = fact('');

  /// Which facts to show.
  late final filter = fact(FactFilter.all);

  /// What the details pane shows.
  late final selection = fact<Selection?>(null);

  /// A closer look at [selection], or `null` while it is loading.
  late final inspection = fact<Inspection?>(null);

  /// Whether [selection] was no longer in memory.
  late final isGone = fact(false);

  /// The recorded changes and events, oldest first.
  late final entries = fact(const <TimelineEntry>[]);

  /// Whether the timeline can be shown.
  late final timelineStatus = fact(TimelineStatus.unknown);

  /// Whether to record where changes come from.
  late final hasStacks = fact(false);

  /// The facts that match [query] and [filter], by name.
  late final visibleFacts = derived(() {
    final text = query.value.toLowerCase();
    final accepts = filter.value.accepts;
    return [
      for (final fact in snapshot.value?.facts.values ?? const <FactInfo>[])
        if (accepts(fact) && _matches(fact, text)) fact,
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  });

  /// The entries that match [query].
  late final visibleEntries = derived(() {
    final text = query.value.toLowerCase();
    if (text.isEmpty) return entries.value;
    return [
      for (final entry in entries.value)
        if ('${nameOf(entry)} ${entry.after}'.toLowerCase().contains(text))
          entry,
    ];
  });

  int _lastNumber = 0;
  int _createdCount = 0;

  /// Whether the app has changed since the last snapshot.
  bool _isStale = false;
  int _ticksSinceRead = 0;

  static bool _matches(FactInfo fact, String text) =>
      text.isEmpty ||
      '${fact.name} ${fact.type} ${fact.value}'.toLowerCase().contains(text);

  /// The best name for the source of [entry].
  String nameOf(TimelineEntry entry) =>
      entry.label ?? snapshot.value?.nameOf(entry.id) ?? entry.type;

  /// Takes a new snapshot.
  Future<void> refresh() => _reads.run((context) async {
    // A dropped task learns only here that another one is running.
    await null;
    if (!context.isActive) return;
    _isStale = false;
    try {
      final next = await connection.readSnapshot();
      if (isDisposed) return;
      batch(() {
        error.value = null;
        isMissing.value = next == null;
        snapshot.value = next;
      });
    } on Object catch (exception) {
      if (!isDisposed) error.value = '$exception';
    } finally {
      _ticksSinceRead = 0;
    }
  });

  void _tick() {
    unawaited(_poll());
    _ticksSinceRead++;
    final isRested = _tickLength * _ticksSinceRead >= _pauseBetweenReads;
    if (!isAutomatic.value || !isRested) return;
    // Without a timeline nobody tells whether something has changed.
    if (_isStale || timelineStatus.value != TimelineStatus.recording) {
      unawaited(refresh());
    }
  }

  /// Reading stops the app for a moment, so it may take only 5 % of the time.
  Duration get _pauseBetweenReads {
    final duration = snapshot.value?.duration ?? Duration.zero;
    return Duration(
      milliseconds: max(1000, duration.inMilliseconds * 20),
    );
  }

  Future<void> _poll() => _polls.run((context) async {
    await null;
    if (!context.isActive) return;
    if (timelineStatus.value == TimelineStatus.paused) return;
    final TimelinePage? page;
    try {
      page = await connection.readTimeline(
        after: _lastNumber,
        stacks: hasStacks.value,
      );
    } on Object {
      // The app may be restarting. The next snapshot reports a real problem.
      return;
    }
    if (isDisposed || timelineStatus.value == TimelineStatus.paused) return;
    if (page == null) {
      timelineStatus.value = TimelineStatus.unavailable;
    } else {
      _append(page);
    }
  });

  void _append(TimelinePage page) {
    if (page.last < _lastNumber) {
      // The app was restarted and counts from the beginning again.
      _lastNumber = 0;
      return;
    }
    _isStale =
        _isStale || page.entries.isNotEmpty || page.created != _createdCount;
    _lastNumber = page.last;
    _createdCount = page.created;
    batch(() {
      timelineStatus.value = TimelineStatus.recording;
      if (page.entries.isEmpty) return;
      final all = [...entries.value, ...page.entries];
      entries.value = all.sublist(max(0, all.length - _maxEntries));
    });
  }

  /// Pauses or resumes the timeline. A paused app records nothing.
  void toggleRecording() {
    timelineStatus.value = timelineStatus.value == TimelineStatus.paused
        ? TimelineStatus.unknown
        : TimelineStatus.paused;
  }

  /// Forgets the recorded entries.
  void clearTimeline() => entries.value = const [];

  /// Shows [id] in the details pane.
  void select(Collector collector, int id) =>
      selection.value = (collector: collector, id: id);

  /// Shows whatever has the identity [id], if the last snapshot knows it.
  void selectAny(int id) {
    final snapshot = this.snapshot.value;
    if (snapshot == null) return;
    if (snapshot.facts.containsKey(id)) return select(Collector.facts, id);
    if (snapshot.events.containsKey(id)) return select(Collector.events, id);
    if (snapshot.scopes.containsKey(id)) return select(Collector.scopes, id);
    if (snapshot.pipelines.containsKey(id)) select(Collector.pipelines, id);
  }

  /// Looks at the selected object again.
  void inspectAgain() {
    if (selection.value case final selected?) _inspect(selected);
  }

  void _inspect(Selection selected) => unawaited(
    _looks.run((context) async {
      batch(() {
        inspection.value = null;
        isGone.value = false;
      });
      try {
        final result = await connection.inspect(
          selected.collector,
          selected.id,
        );
        if (!context.isActive || isDisposed) return;
        batch(() {
          inspection.value = result;
          isGone.value = result == null;
        });
      } on Object catch (exception) {
        if (context.isActive && !isDisposed) error.value = '$exception';
      }
    }),
  );
}
