import 'dart:collection';

import 'package:evidence/src/inspector/diagnostics.dart';

/// The kind of an entry in the Evidence diagnostic trace.
///
/// Kinds are open: `const TraceEntryKind('request.sent')` creates a new one.
extension type const TraceEntryKind(String name) {
  /// The fact's value changed.
  static const factChanged = TraceEntryKind('fact.changed');

  /// An optional fact was retracted (`null`).
  static const factRetracted = TraceEntryKind('fact.retracted');

  /// An event was emitted.
  static const eventEmitted = TraceEntryKind('event.emitted');

  /// A declarative reaction became active.
  static const reactionEntered = TraceEntryKind('reaction.entered');

  /// A declarative reaction became inactive.
  static const reactionExited = TraceEntryKind('reaction.exited');

  /// An effect scope was closed.
  static const scopeDisposed = TraceEntryKind('scope.disposed');
}

/// A single entry in the Evidence diagnostic log.
final class TraceEntry {
  /// Creates a log entry.
  const TraceEntry({
    required this.timestamp,
    required this.kind,
    required this.label,
    required this.detail,
    this.ownerLabel,
    this.scopeId,
  });

  /// The time of the event.
  final DateTime timestamp;

  /// The entry category.
  final TraceEntryKind kind;

  /// The name of the fact, event, reaction, or scope.
  final String label;

  /// A brief description of the change, blank or redacted for sensitive data.
  final String detail;

  /// The owner or source, if known.
  final String? ownerLabel;

  /// The emitting scope, independent of its display label.
  final ScopeId? scopeId;
}

/// A fixed-capacity ring buffer for the Evidence trace.
final class TraceLog {
  /// Creates a log that retains the most recent [capacity] entries.
  TraceLog(this.capacity);

  /// The maximum number of entries to retain.
  final int capacity;

  /// Whether recording is enabled.
  bool get enabled => capacity > 0;

  var _entries = ListQueue<TraceEntry>();
  List<TraceEntry>? _snapshot;

  /// An immutable snapshot of entries from oldest to newest.
  List<TraceEntry> get entries =>
      _snapshot ??= List<TraceEntry>.unmodifiable(_entries);

  /// Records an entry in the ring buffer.
  void record({
    required TraceEntryKind kind,
    required String label,
    Object? detail = '',
    String? ownerLabel,
    ScopeId? scopeId,
    bool redacted = false,
  }) {
    if (!enabled) return;
    // Describing a value runs its toString, which may clear this log.
    final entries = _entries;
    final description = describeValue(detail, redacted: redacted);
    if (!identical(entries, _entries)) return;
    final entry = TraceEntry(
      detail: description,
      timestamp: DateTime.now(),
      kind: kind,
      label: label,
      ownerLabel: ownerLabel,
      scopeId: scopeId,
    );
    if (entries.length == capacity) entries.removeFirst();
    entries.addLast(entry);
    _snapshot = null;
  }

  /// Clears the recorded history.
  void clear() {
    _entries = ListQueue<TraceEntry>();
    _snapshot = null;
  }
}
