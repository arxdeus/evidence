/// Diagnostic settings for a new graph.
final class Diagnostics {
  /// Skips registration of facts, bindings, and events.
  const Diagnostics.disabled()
    : isEnabled = false,
      isFull = false,
      historyLimit = 0,
      traceCapacity = 0;

  /// Retains only safe state transitions for error reports.
  const Diagnostics.errors({this.historyLimit = 200})
    : isEnabled = true,
      isFull = false,
      traceCapacity = 0;

  /// Enables the inspector, explanations, and a bounded trace log.
  const Diagnostics.full({this.traceCapacity = 500, this.historyLimit = 200})
    : isEnabled = true,
      isFull = true;

  /// Whether to record node state for error reports.
  final bool isEnabled;

  /// Whether detailed diagnostics are enabled.
  final bool isFull;

  /// The maximum number of transitions in an error report.
  final int historyLimit;

  /// The maximum number of events in the inspector trace log.
  final int traceCapacity;
}

/// Summarizes a value without traversing collections.
///
/// Returns `<unavailable>` if `toString` throws.
String describeValue(Object? value, {bool redacted = false}) {
  if (redacted) return '<redacted>';
  try {
    final text = switch (value) {
      null => 'absent',
      List<Object?> items => 'List(length: ${items.length})',
      Set<Object?> items => 'Set(length: ${items.length})',
      Map<Object?, Object?> items => 'Map(length: ${items.length})',
      Iterable<Object?>() => 'Iterable',
      _ => '$value',
    };
    if (text.length <= 256) return text;
    final last = text.codeUnitAt(254);
    final end = last >= 0xd800 && last <= 0xdbff ? 254 : 255;
    return '${text.substring(0, end)}…';
  } on Object {
    return '<unavailable>';
  }
}

/// Anything with a name and a purpose: facts, events, scopes and snapshots.
abstract interface class Describable {
  /// The name shown by the inspector and in traces.
  String get label;

  /// An optional plain-language summary of what the object does.
  String? get description;
}

/// Opaque identity of a scope. Labels need not be unique.
final class ScopeId {
  /// Creates a fresh identity without retaining the scope.
  ScopeId();
}

/// Opaque identity of a fact. Labels need not be unique.
final class FactId {
  /// Creates a fresh identity without retaining the fact.
  FactId();
}
