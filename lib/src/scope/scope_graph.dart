part of 'package:evidence/src/scope/scope.dart';

/// The facts owned by one scope, and the graph they belong to.
///
/// Every branch has its own facts. The graph doubles as the storage of the
/// root, so an empty root needs neither.
sealed class _ScopeStorage {
  _ScopeGraph get graph;

  // Facts form a linked stack, so ownership costs one field per fact and
  // disposal in reverse creation order needs no search.
  Fact<Object?>? _newest;

  /// The owned facts, newest first.
  Iterable<Fact<Object?>> get facts sync* {
    for (var fact = _newest; fact != null; fact = fact._nextOwned) {
      yield fact;
    }
  }

  void add(Fact<Object?> fact) {
    fact._nextOwned = _newest;
    _newest = fact;
  }

  void remove(Fact<Object?> fact) {
    if (identical(_newest, fact)) {
      _newest = fact._nextOwned;
    } else {
      _unlink(fact);
    }
    fact._nextOwned = null;
  }

  void _unlink(Fact<Object?> fact) {
    var newer = _newest;
    while (newer != null && !identical(newer._nextOwned, fact)) {
      newer = newer._nextOwned;
    }
    newer?._nextOwned = fact._nextOwned;
  }

  /// Disposes the newest facts first, even if some of them fail.
  void disposeFacts(void Function(Object, StackTrace) onError) {
    for (var fact = _newest; fact != null; fact = _newest) {
      try {
        fact.dispose();
      } on Object catch (error, stack) {
        // The failure may have come before the fact removed itself.
        if (identical(_newest, fact)) remove(fact);
        onError(error, stack);
      }
    }
  }
}

final class _BranchStorage extends _ScopeStorage {
  _BranchStorage(this.graph);

  @override
  final _ScopeGraph graph;
}

/// State shared by a whole scope tree: queues, traversal and diagnostics.
final class _ScopeGraph extends _ScopeStorage {
  _ScopeGraph(this.diagnostics, this.errorReporter) {
    RangeError.checkNotNegative(diagnostics.historyLimit, 'historyLimit');
    RangeError.checkNotNegative(diagnostics.traceCapacity, 'traceCapacity');
  }

  @override
  _ScopeGraph get graph => this;

  final Diagnostics diagnostics;
  final ErrorReporter? errorReporter;
  late final trace = TraceLog(diagnostics.traceCapacity);
  late final errors = ErrorHistory(diagnostics.historyLimit);
  final batch = _Batch();

  // A detached read can reach a common input along several paths. Chain the
  // visited rules only for the duration of this synchronous traversal.
  bool walking = false;
  _Rule<Object?>? _visited;

  @pragma('vm:prefer-inline')
  void visit(_Rule<Object?> rule) {
    if (rule._previousVisit != null) return;
    rule._previousVisit = _visited ?? rule;
    _visited = rule;
  }

  @pragma('vm:prefer-inline')
  void endWalk() {
    walking = false;
    var rule = _visited;
    _visited = null;
    while (rule != null) {
      final previous = rule._previousVisit;
      rule._previousVisit = null;
      if (identical(previous, rule)) break;
      rule = previous;
    }
  }
}

/// Settles one scope tree: recomputes invalid rules, then notifies listeners.
final class _Batch {
  bool active = false;

  final _rules = ListQueue<_Rule<Object?>>();
  final _changed = ListQueue<Fact<Object?>>();

  @pragma('vm:prefer-inline')
  R run<R>(R Function() action) {
    if (active) return action();
    active = true;
    try {
      return action();
    } finally {
      active = false;
      flushIfReady();
    }
  }

  void queueRule(_Rule<Object?> rule) => _rules.addLast(rule);

  void queueListeners(Fact<Object?> fact) => _changed.addLast(fact);

  @pragma('vm:prefer-inline')
  void flushIfReady() {
    if (active) return;
    if (_rules.isNotEmpty || _changed.isNotEmpty) _flush();
  }

  void _flush() {
    active = true;
    while (_rules.isNotEmpty || _changed.isNotEmpty) {
      _settleNext();
    }
    active = false;
  }

  // Listeners run only when no rule is waiting, so they never see a value
  // computed from a mix of old and new inputs.
  @pragma('vm:prefer-inline')
  void _settleNext() {
    if (_rules.isNotEmpty) return _refreshNextRule();
    final fact = _changed.removeFirst();
    fact._status &= ~_inBatchBit;
    if (!fact._disposed) fact._publishChange();
  }

  @pragma('vm:prefer-inline')
  void _refreshNextRule() {
    final rule = _rules.removeFirst();
    rule._status &= ~_queuedBit;
    if (!rule._live || rule._disposed) return;
    rule
      .._refresh()
      .._reportFailure();
  }
}
