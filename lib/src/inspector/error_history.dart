import 'dart:collection';

typedef _Change = ({DateTime at, String label, String before, String after});

/// A bounded history of fact transitions for error reports.
///
/// Holds only technical labels and state names, never user data.
final class ErrorHistory {
  /// Creates a history that keeps the most recent [limit] transitions.
  ErrorHistory(this.limit);

  static const _maxFactsLength = 128 * 1024;

  /// The maximum number of transitions to keep.
  final int limit;

  final _changes = ListQueue<_Change>();

  /// Forgets all recorded transitions.
  void clear() => _changes.clear();

  /// Records that the fact named [label] went from [before] to [after].
  void record(String label, DateTime at, String before, String after) {
    if (limit <= 0) return;
    if (_changes.length >= limit) _changes.removeFirst();
    _changes.addLast((at: at, label: label, before: before, after: after));
  }

  /// Lists the current [facts], one line each, and then the transitions.
  String report(List<String> facts) {
    final now = DateTime.now().toUtc().toIso8601String();
    final out = StringBuffer()
      ..writeln('Evidence @ $now')
      ..writeln('Facts (${facts.length}); cached = last observed, not live');
    for (final fact in facts) {
      if (out.length >= _maxFactsLength) {
        out.writeln('[facts truncated]');
        break;
      }
      out.writeln(fact);
    }
    out.writeln('Recent changes (${_changes.length}, oldest first, UTC)');
    for (final (:at, :label, :before, :after) in _changes) {
      final time = at.toUtc().toIso8601String();
      out.writeln('$time $label: $before -> $after');
    }
    return out.toString();
  }
}
