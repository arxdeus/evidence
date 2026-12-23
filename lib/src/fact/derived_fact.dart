part of 'fact.dart';

/// The result of a rule.
final class _DerivedFact<T> extends FactNode<T> {
  _DerivedFact(this._compute, super.label, super.equality) : super._();

  /// Up to this many inputs are searched one by one for a repeated read.
  static const _maxSearched = 32;

  final T Function() _compute;

  @override
  FactFailure? _failure;

  @override
  _Edge? _inputs;

  _RuleState _state = _RuleState.none;

  @override
  Object? get _identity =>
      _state.isRunning ? _nothing : _failure ?? _equality ?? _value;

  @override
  T get value {
    _refresh();
    // Record a cycle too, so that its members recover together.
    _Graph.reader?._record(this, _identity);
    if (_state.isRunning) {
      _Graph.hasCycles = true;
      throw CyclicDerivationError(label);
    }
    if (_failure case final failure?) {
      Error.throwWithStackTrace(failure.error, failure.stack);
    }
    return _value;
  }

  // Subscribing.

  @override
  void addListener(void Function() listener) {
    final isOutermost = _Graph.beginRead();
    try {
      super.addListener(listener);
    } finally {
      if (isOutermost) _Graph.endRead();
    }
  }

  @override
  void _activate() {
    if (_state.isSubscribed) return;
    _refresh();
    _state |= _RuleState.fresh | _RuleState.subscribed;
    for (var edge = _inputs; edge != null; edge = edge.nextInput) {
      edge.source._attach(edge);
      if (!_state.isSubscribed) return;
    }
    _reportFailure();
  }

  @override
  void _deactivate() {
    if (!_state.isSubscribed) return;
    _state -= _RuleState.subscribed | _RuleState.fresh;
    for (var edge = _inputs; edge != null; edge = edge.nextInput) {
      edge.source._detach(edge);
    }
  }

  // Finding out whether the outcome is up to date.

  /// Schedules a check of this rule and of everything that depends on it.
  void _invalidate() {
    if (!_state.isFresh) return;
    _state -= _RuleState.fresh;
    _Graph.stale.add(this);
    _invalidateDependents();
  }

  @override
  void _expire() {
    if (!_state.isSubscribed) _state -= _RuleState.fresh;
  }

  @override
  void _settle() {
    if (!_state.isSubscribed) return;
    _refresh();
    _reportFailure();
  }

  @override
  @pragma('vm:prefer-inline')
  void _refresh() {
    if (_state.needsCheck) _check();
  }

  void _check() {
    final isOutermost = _Graph.beginRead();
    if (!_state.isSubscribed) _Graph.detached.add(this);
    // A write during the check makes this rule stale again.
    _state |= _RuleState.fresh | _RuleState.running;
    try {
      if (!_state.isComputed || _hasNewInputs()) _evaluate();
    } finally {
      _state -= _RuleState.running;
      if (isOutermost) _Graph.endRead();
    }
  }

  bool _hasNewInputs() {
    for (var edge = _inputs; edge != null; edge = edge.nextInput) {
      if (edge.isOutdated) return true;
    }
    return false;
  }

  // Computing the outcome.

  void _evaluate() {
    final reader = _Graph.reader;
    final cursor = _Graph.cursor;
    final recorded = _Graph.recorded;
    _Graph.reader = this;
    _Graph.cursor = null;
    _Graph.recorded = null;
    try {
      _run();
    } finally {
      _dropUnread(_Graph.cursor);
      _Graph.reader = reader;
      _Graph.cursor = cursor;
      _Graph.recorded = recorded;
    }
  }

  @pragma('vm:prefer-inline')
  void _run() {
    try {
      _commit(_compute());
    } on Object catch (error, stack) {
      if (error is MissingFactException && null is T) return _commitAbsent();
      _fail(error, stack);
    }
  }

  /// Settles on `null`, because [T] allows it and a required input is missing.
  void _commitAbsent() {
    try {
      _commit(null as T);
    } on Object catch (error, stack) {
      // The custom equality has failed.
      _fail(error, stack);
    }
  }

  void _commit(T next) {
    if (!_state.isComputed) {
      _value = next;
      _state |= _RuleState.computed;
    } else if (_failure case final failure?) {
      _failure = null;
      _value = next;
      _publish(failure);
    } else {
      final before = _value;
      if (_isSame(before, next)) return;
      _value = next;
      _publish(before);
    }
  }

  void _fail(Object error, StackTrace stack) {
    final isFirst = !_state.isComputed;
    final before = isFirst ? null : _failure ?? _value;
    _failure = _inputFailure(error) ?? FactFailure._(error, stack);
    _state |= _RuleState.computed;
    if (!isFirst) _publish(before);
  }

  /// The failure that [error] came from, which is reported only once.
  FactFailure? _inputFailure(Object error) {
    for (var edge = _inputs; edge != null; edge = edge.nextInput) {
      final failure = edge.source._failure;
      if (identical(failure?.error, error)) return failure;
    }
    return null;
  }

  @pragma('vm:prefer-inline')
  void _reportFailure() => _failure?._report();

  // Recording the inputs.

  /// Records that the running evaluation has read [source].
  ///
  /// Most rules read the same inputs in the same order, which only moves the
  /// cursor. Any other read inserts an edge there, and the edges left behind
  /// the last read are dropped in the end.
  @pragma('vm:prefer-inline')
  void _record(FactNode<Object?> source, Object? identity) {
    final cursor = _Graph.cursor;
    final next = cursor == null ? _inputs : cursor.nextInput;
    if (next == null || !identical(next.source, source)) {
      return _insert(source, identity, cursor, next);
    }
    next.identity = identity;
    _Graph.cursor = next;
    _Graph.recorded?.add(source);
  }

  void _insert(
    FactNode<Object?> source,
    Object? identity,
    _Edge? cursor,
    _Edge? next,
  ) {
    if (cursor != null && _hasRecorded(source, cursor)) return;
    final edge = _Graph.cursor = _Edge(source, this, identity, next);
    if (cursor == null) {
      _inputs = edge;
    } else {
      cursor.nextInput = edge;
    }
    if (_state.isSubscribed) source._attach(edge);
  }

  /// Whether an edge up to [last] leads to [source].
  bool _hasRecorded(FactNode<Object?> source, _Edge last) {
    if (identical(last.source, source)) return true;
    if (_Graph.recorded case final recorded?) return !recorded.add(source);
    var searched = 0;
    for (var edge = _inputs!; !identical(edge, last); edge = edge.nextInput!) {
      if (identical(edge.source, source)) return true;
      searched++;
    }
    if (searched >= _maxSearched) {
      _Graph.recorded = _sourcesUpTo(last)..add(source);
    }
    return false;
  }

  Set<FactNode<Object?>> _sourcesUpTo(_Edge last) {
    final sources = Set<FactNode<Object?>>.identity()..add(last.source);
    for (var edge = _inputs!; !identical(edge, last); edge = edge.nextInput!) {
      sources.add(edge.source);
    }
    return sources;
  }

  /// Forgets the inputs that the evaluation has not read, those after [last].
  void _dropUnread(_Edge? last) {
    var edge = last == null ? _inputs : last.nextInput;
    if (edge == null) return;
    if (last == null) {
      _inputs = null;
    } else {
      last.nextInput = null;
    }
    if (!_state.isSubscribed) return;
    for (; edge != null; edge = edge.nextInput) {
      edge.source._detach(edge);
    }
  }
}

/// A read of [source] by [target].
///
/// Belongs to the inputs of [target] and, while that has subscribers, also to
/// the dependents of [source].
final class _Edge {
  _Edge(this.source, this.target, this.identity, this.nextInput);

  final FactNode<Object?> source;
  final _DerivedFact<Object?> target;

  /// The identity of [source] when [target] has read it.
  Object? identity;

  _Edge? nextInput;

  // The neighbors among the dependents of [source].
  _Edge? previous;
  _Edge? next;

  /// Whether this edge is among the dependents of [source].
  bool get isAttached =>
      previous != null || identical(source._dependents, this);

  /// Whether [source] has changed since [target] has read it.
  @pragma('vm:prefer-inline')
  bool get isOutdated {
    final source = this.source;
    if (source is _DerivedFact<Object?>) {
      source._refresh();
      // Only the next evaluation can tell whether the cycle is still there.
      if (source._state.isRunning) return true;
    }
    return !identical(source._identity, identity);
  }
}
