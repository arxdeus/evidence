import 'dart:collection';

import 'package:evidence/src/diagnostics.dart';

/// The kind of entry in the Evidence diagnostic trace.
enum TraceEntryKind {
  /// The fact's value changed.
  factChanged,

  /// An optional fact was retracted (`null`).
  factRetracted,

  /// An event was sent to a channel.
  eventEmitted,

  /// A declarative reaction became active.
  reactionEntered,

  /// A declarative reaction became inactive.
  reactionExited,

  /// An effect scope was closed.
  scopeDisposed,
}

/// A single entry in the Evidence diagnostic log.
final class TraceEntry {
  /// Creates a log entry.
  const TraceEntry({
    required this.id,
    required this.timestamp,
    required this.kind,
    required this.label,
    required this.detail,
    this.ownerLabel,
  });

  /// The entry's sequence number.
  final int id;

  /// The time of the event.
  final DateTime timestamp;

  /// The entry category.
  final TraceEntryKind kind;

  /// The name of the fact, channel, operation, or scope.
  final String label;

  /// A brief description of the change, blank or redacted for sensitive data.
  final String detail;

  /// The owner or source, if known.
  final String? ownerLabel;
}

/// A fixed-capacity ring buffer for the Evidence trace.
final class TraceLog {
  /// Creates a log that retains the most recent [capacity] entries.
  TraceLog({int capacity = 500, bool enabled = true})
    : _capacity = capacity,
      _enabled = enabled;

  /// The shared trace log for the inspector.
  static final TraceLog global = TraceLog();

  final int _capacity;

  /// The maximum number of entries to retain.
  int get capacity =>
      identical(this, global) ? Evidence.diagnostics.traceCapacity : _capacity;

  bool _enabled;

  /// Whether recording is enabled.
  bool get enabled =>
      _enabled && (!identical(this, global) || Evidence.diagnostics.isFull);
  set enabled(bool value) => _enabled = value;

  final _entries = ListQueue<TraceEntry>();
  List<TraceEntry>? _snapshot;
  int _generation = 0;
  int _nextId = 1;

  /// An immutable snapshot of entries from oldest to newest.
  List<TraceEntry> get entries =>
      _snapshot ??= List<TraceEntry>.unmodifiable(_entries);

  /// Records an entry in the ring buffer.
  void record({
    required TraceEntryKind kind,
    required String label,
    Object? detail = '',
    String? ownerLabel,
    bool redacted = false,
  }) {
    if (!enabled || capacity <= 0) return;
    final generation = _generation;
    final description = redacted ? '<redacted>' : describeValue(detail);
    if (!enabled || generation != _generation) return;
    final entry = TraceEntry(
      detail: description,
      id: _nextId++,
      timestamp: DateTime.now(),
      kind: kind,
      label: label,
      ownerLabel: ownerLabel,
    );
    if (_entries.length == capacity) _entries.removeFirst();
    _entries.addLast(entry);
    _snapshot = null;
  }

  /// Clears the recorded history.
  void clear() {
    _generation++;
    _entries.clear();
    _snapshot = null;
  }
}
