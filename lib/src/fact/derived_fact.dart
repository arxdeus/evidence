part of 'fact.dart';

/// The result of a rule.
final class _DerivedFact<T> extends FactNode<T> {
  _DerivedFact(this._compute, super.label, super.equality) : super._();

  /// There is an outcome.
  static const _isComputed = 1;

  /// The inputs report their changes to this rule.
  static const _isSubscribed = 2;

  /// The outcome needs no check: until an input changes or, without a
  /// subscription, until the outermost read ends.
  static const _isFresh = 4;
  static const _isRunning = 8;

  /// Up to this many inputs are searched one by one for a repeated read.
  static const _maxSearched = 32;

  final T Function() _compute;

  @override
  FactFailure? _failure;

  @override
  _Edge? _inputs;

  /// A set of the flags above.
  int _state = 0;

  @pragma('vm:prefer-inline')
  bool _has(int flags) => _state & flags != 0;

  @override
  Object? get _outcome =>
      _has(_isRunning) ? _nothing : _failure ?? _equality ?? _value;

  @override
  T get value {
    _refresh();
    // Record a cycle too, so that its members recover together.
    _Graph.reader?._record(this, _outcome);
    if (_has(_isRunning)) {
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
    if (_has(_isSubscribed)) return;
    _refresh();
    _state |= _isFresh | _isSubscribed;
    for (var edge = _inputs; edge != null; edge = edge.nextInput) {
      edge.source._attach(edge);
      if (!_has(_isSubscribed)) return;
    }
    _reportFailure();
  }

  @override
  void _deactivate() {
    if (!_has(_isSubscribed)) return;
    _state &= ~(_isSubscribed | _isFresh);
    for (var edge = _inputs; edge != null; edge = edge.nextInput) {
      edge.source._detach(edge);
    }
  }

  // Finding out whether the outcome is up to date.

  /// Schedules a check of this rule and of everything that depends on it.
  void _invalidate() {
    if (!_has(_isFresh)) return;
    _state &= ~_isFresh;
    _Graph.stale.add(this);
    _invalidateDependents();
  }

  @override
  void _expire() {
    if (!_has(_isSubscribed)) _state &= ~_isFresh;
  }

  @override
  void _settle() {
    if (!_has(_isSubscribed)) return;
    _refresh();
    _reportFailure();
  }

  @override
  @pragma('vm:prefer-inline')
  void _refresh() {
    if (!_has(_isFresh | _isRunning)) _check();
  }

  void _check() {
    final isOutermost = _Graph.beginRead();
    if (!_has(_isSubscribed)) _Graph.detached.add(this);
    // A write during the check makes this rule stale again.
    _state |= _isFresh | _isRunning;
    try {
      if (!_has(_isComputed) || _hasNewInputs()) _evaluate();
    } finally {
      _state &= ~_isRunning;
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
    if (!_has(_isComputed)) {
      _value = next;
      _state |= _isComputed;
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
    final isFirst = !_has(_isComputed);
    final before = isFirst ? null : _failure ?? _value;
    _failure = _inputFailure(error) ?? FactFailure._(error, stack);
    _state |= _isComputed;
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
  void _record(FactNode<Object?> source, Object? outcome) {
    final cursor = _Graph.cursor;
    final next = cursor == null ? _inputs : cursor.nextInput;
    if (next == null || !identical(next.source, source)) {
      return _insert(source, outcome, cursor, next);
    }
    next.outcome = outcome;
    _Graph.cursor = next;
    _Graph.recorded?.add(source);
  }

  void _insert(
    FactNode<Object?> source,
    Object? outcome,
    _Edge? cursor,
    _Edge? next,
  ) {
    if (cursor != null && _hasRecorded(source, cursor)) return;
    final edge = _Graph.cursor = _Edge(source, this, outcome, next);
    if (cursor == null) {
      _inputs = edge;
    } else {
      cursor.nextInput = edge;
    }
    if (_has(_isSubscribed)) source._attach(edge);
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
    if (!_has(_isSubscribed)) return;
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
  _Edge(this.source, this.target, this.outcome, this.nextInput);

  final FactNode<Object?> source;
  final _DerivedFact<Object?> target;

  /// The outcome of [source] that [target] has read.
  Object? outcome;

  _Edge? nextInput;

  // The neighbors among the dependents of [source].
  _Edge? previous;
  _Edge? next;

  /// Whether this edge is among the dependents of [source].
  bool get isAttached =>
      previous != null || identical(source._dependents, this);

  /// Whether [target] would read another outcome now.
  @pragma('vm:prefer-inline')
  bool get isOutdated {
    final source = this.source;
    if (source is _DerivedFact<Object?>) {
      source._refresh();
      // Only the next evaluation can tell whether the cycle is still there.
      if (source._has(_DerivedFact._isRunning)) return true;
    }
    return !identical(source._outcome, outcome);
  }
}
