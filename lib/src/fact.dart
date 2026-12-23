import 'dart:async';
import 'dart:collection';

import 'package:evidence/src/observer.dart';
import 'package:listen/listen.dart';

// How a change travels:
//
// 1. A write marks the subscribed rules below as stale and queues the fact for
//    its listeners.
// 2. The graph settles: it checks stale rules and then calls listeners, so they
//    never see a mix of old and new values.
// 3. A rule compares the outcomes of its inputs with those it has read and runs
//    only if one of them is another object.
//
// A rule without subscribers is not in the lists of its inputs, so nobody tells
// it about writes. It checks its inputs on read, once per outermost read.

/// A piece of state: written directly or computed from other facts.
///
/// Reading [value] inside a rule makes this fact an input of the rule. A fact
/// needs no disposal. It holds no resources and is collected like any object.
sealed class Fact<T> implements ValueListenable<T> {
  /// Creates a state that starts with [initial] and changes through [value].
  ///
  /// Writing a value that is the same by [equality] changes nothing.
  factory Fact(T initial, {String? label, bool Function(T, T)? equality}) =
      _SourceFact<T>;

  /// Creates a state computed by [compute], a pure function of other facts.
  ///
  /// The rule runs on demand and is subscribed to its inputs only while
  /// something is subscribed to this fact.
  ///
  /// An error is an outcome like any other: every read throws it until an input
  /// changes. A fact with subscribers also reports it to the zone, and calls the
  /// listeners once the rule recovers.
  factory Fact.derived(
    T Function() compute, {
    String? label,
    bool Function(T, T)? equality,
  }) = _DerivedFact<T>;

  Fact._(this.label, this._equality) {
    Observer.current?.created(this);
  }

  /// The name shown by the inspector.
  final String? label;

  final bool Function(T, T)? _equality;

  late T _value;

  /// The running rule that has already recorded this fact as an input.
  _DerivedFact<Object?>? _recordedBy;

  _Edge? _dependents;

  /// Replaced on every change, so that a delivery can iterate over it.
  List<void Function()>? _listeners;

  /// Whether the listeners have yet to hear of a change from [_before].
  bool _isPending = false;
  Object? _before;

  late final _controller = StreamController<T>.broadcast(
    sync: true,
    onListen: () => addListener(_forward),
    onCancel: () => removeListener(_forward),
  );

  FactFailure? get _failure => null;

  /// Stands for the value if a custom equality decides what counts as a change:
  /// it may publish the same object again.
  Object? _token;

  /// Identifies what a rule sees when it reads this fact.
  Object? get _outcome => _equality == null ? _value : _token;

  /// The current value.
  ///
  /// Throws the error of the rule if it has failed.
  @override
  T get value;

  /// Publishes the change at once or at the end of the outermost [batch].
  ///
  /// Throws a [StateError] if this fact is derived, and inside a rule: it
  /// computes a value and has no effects.
  set value(T next);

  /// Writes the value computed from the current one.
  void update(T Function(T current) transform) =>
      value = transform(untracked(() => value));

  /// Whether listeners or subscribed rules depend on this fact.
  bool get hasListeners => _dependents != null || _listeners != null;

  /// The changes of this fact, without its current value.
  ///
  /// A paused subscription receives them after it resumes.
  Stream<T> get stream => _controller.stream;

  void _forward() => _controller.add(_value);

  /// Called after the first subscriber is added.
  void _activate() {}

  /// Called after the last subscriber is removed.
  void _deactivate() {}

  void _refresh() {}

  /// Calls [listener] after each change, once all facts are up to date.
  ///
  /// Its error goes to the zone and does not stop the other listeners.
  @override
  void addListener(void Function() listener) {
    final isFirst = !hasListeners;
    final isOutermost = _graph.beginRead();
    try {
      // A change from before the subscription is not news.
      if (isFirst) _refresh();
      _listeners = [...?_listeners, listener];
      if (isFirst) _activate();
    } finally {
      if (isOutermost) _graph.endRead();
    }
  }

  /// Removes [listener]. A change that is being delivered still reaches it.
  @override
  void removeListener(void Function() listener) {
    final index = _listeners?.indexOf(listener) ?? -1;
    if (index < 0) return;
    final rest = [...?_listeners]..removeAt(index);
    if (rest.isNotEmpty) {
      _listeners = rest;
      return;
    }
    _listeners = null;
    _isPending = false;
    _before = null;
    if (!hasListeners) _deactivate();
  }

  // In a cycle, activating or deactivating a rule can lead back to it. Both
  // steps may then meet edges that the inner one has already handled.

  void _attach(_Edge edge) {
    if (edge.isAttached) return;
    final isFirst = !hasListeners;
    edge
      ..isAttached = true
      ..next = _dependents;
    _dependents?.previous = edge;
    _dependents = edge;
    if (isFirst) _activate();
  }

  void _detach(_Edge edge) {
    if (!edge.isAttached) return;
    final _Edge(:previous, :next) = edge;
    if (previous == null) {
      _dependents = next;
    } else {
      previous.next = next;
    }
    next?.previous = previous;
    edge
      ..isAttached = false
      ..previous = null
      ..next = null;
    if (!hasListeners) _deactivate();
  }

  void _invalidateDependents() {
    for (var edge = _dependents; edge != null; edge = edge.next) {
      edge.target._invalidate();
    }
  }

  @pragma('vm:prefer-inline')
  bool _isSame(T a, T b) {
    final equality = _equality;
    return equality == null ? identical(a, b) || a == b : equality(a, b);
  }

  /// Publishes the outcome that has replaced [before].
  void _publish(Object? before) {
    if (_equality != null) _token = Object();
    Observer.current?.changed(this, before, _failure ?? _value);
    if (_listeners == null || _isPending) return;
    _isPending = true;
    _before = before;
    _graph.changed.add(this);
  }

  void _notify() {
    if (!_isPending) return;
    final before = _before;
    _isPending = false;
    _before = null;
    // A failure has no value to show. Listeners will hear of the recovery.
    if (_failure != null) return;
    // Several writes may have led back to the first value.
    if (before is! FactFailure && _isSame(before as T, _value)) return;

    for (final listener in _listeners!) {
      try {
        listener();
      } on Object catch (error, stack) {
        Zone.current.handleUncaughtError(error, stack);
      }
    }
  }
}

final class _SourceFact<T> extends Fact<T> {
  _SourceFact(T initial, {String? label, bool Function(T, T)? equality})
    : super._(label, equality) {
    _value = initial;
  }

  @override
  @pragma('vm:prefer-inline')
  T get value {
    _graph.reader?._record(this);
    return _value;
  }

  @override
  @pragma('vm:prefer-inline')
  set value(T next) {
    final graph = _graph;
    if (graph.reader != null) {
      throw StateError('Cannot write a fact while computing another one');
    }
    if (_isSame(_value, next)) return;
    final before = _value;
    _value = next;
    graph.expireDetached();
    _publish(before);
    _invalidateDependents();
    graph.settle();
  }
}

final class _DerivedFact<T> extends Fact<T> {
  _DerivedFact(this._compute, {String? label, bool Function(T, T)? equality})
    : super._(label, equality);

  final T Function() _compute;

  @override
  FactFailure? _failure;

  /// The first input, in read order.
  _Edge? _inputs;

  /// The input read last by the running evaluation.
  _Edge? _cursor;

  bool _isComputed = false;

  /// Whether the inputs report their changes to this rule.
  bool _isSubscribed = false;

  /// Whether the outcome needs no check: until an input changes or, without a
  /// subscription, until the outermost read ends.
  bool _isFresh = false;
  bool _isRunning = false;

  @override
  Object? get _outcome => _isRunning ? _unknown : _failure ?? super._outcome;

  @override
  @pragma('vm:prefer-inline')
  T get value {
    // Record a cycle too, so that its members recover together.
    if (!_isRunning) _refresh();
    _graph.reader?._record(this);
    if (_isRunning) throw CyclicDerivationError(label);
    if (_failure case final failure?) {
      Error.throwWithStackTrace(failure.error, failure.stack);
    }
    return _value;
  }

  @override
  set value(T next) => throw StateError(
    'Cannot write ${label ?? 'a fact'}: it is derived',
  );

  @override
  void _activate() {
    if (_isSubscribed) return;
    _refresh();
    _isFresh = true;
    _isSubscribed = true;
    for (var edge = _inputs; edge != null; edge = edge.nextInput) {
      edge.source._attach(edge);
      if (!_isSubscribed) return;
    }
    _reportFailure();
  }

  @override
  void _deactivate() {
    if (!_isSubscribed) return;
    _isSubscribed = false;
    _isFresh = false;
    for (var edge = _inputs; edge != null; edge = edge.nextInput) {
      edge.source._detach(edge);
    }
  }

  /// Schedules a check of this rule and of everything that depends on it.
  void _invalidate() {
    if (!_isFresh) return;
    _isFresh = false;
    _graph.stale.add(this);
    _invalidateDependents();
  }

  @override
  void _refresh() {
    if (_isFresh || _isRunning) return;
    final graph = _graph;
    final isOutermost = graph.beginRead();
    if (!_isSubscribed) graph.detached.add(this);
    // A write during the check makes this rule stale again.
    _isFresh = true;
    _isRunning = true;
    try {
      if (!_isComputed || _hasNewInputs()) _evaluate();
    } finally {
      _isRunning = false;
      if (isOutermost) graph.endRead();
    }
  }

  bool _hasNewInputs() {
    for (var edge = _inputs; edge != null; edge = edge.nextInput) {
      final outcome = (edge.source.._refresh())._outcome;
      // In a cycle only the next evaluation can tell whether it is still there.
      if (identical(outcome, _unknown)) return true;
      if (!identical(outcome, edge.outcome)) return true;
    }
    return false;
  }

  void _evaluate() {
    final reader = _graph.reader;
    _graph.reader = this;
    _cursor = null;
    try {
      _commit(_computeOrAbsent());
    } on Object catch (error, stack) {
      _fail(_inputFailure(error) ?? FactFailure._(error, stack));
    } finally {
      _graph.reader = reader;
      _finishInputs();
    }
  }

  T _computeOrAbsent() {
    try {
      return _compute();
    } on MissingFactException {
      if (null case final T absent) return absent;
      rethrow;
    }
  }

  void _commit(T next) {
    final failure = _failure;
    if (!_isComputed) {
      _value = next;
      _isComputed = true;
    } else if (failure != null) {
      _failure = null;
      _value = next;
      _publish(failure);
    } else if (!_isSame(_value, next)) {
      final before = _value;
      _value = next;
      _publish(before);
    }
  }

  void _fail(FactFailure failure) {
    final before = _isComputed ? _failure ?? _value : null;
    _failure = failure;
    if (_isComputed) {
      _publish(before);
    } else {
      _isComputed = true;
    }
  }

  /// The failure that [error] came from, which is reported only once.
  FactFailure? _inputFailure(Object error) {
    for (var edge = _inputs; edge != null; edge = edge.nextInput) {
      final failure = edge.source._failure;
      if (identical(failure?.error, error)) return failure;
    }
    return null;
  }

  void _reportFailure() {
    final failure = _failure;
    if (failure == null || failure._isReported) return;
    failure._isReported = true;
    untracked(
      () => Zone.current.handleUncaughtError(failure.error, failure.stack),
    );
  }

  /// Records that the running evaluation has read [source].
  ///
  /// Most rules read the same inputs in the same order, which only moves the
  /// cursor. Any other read inserts an edge there, and the edges left behind
  /// the last read are dropped in the end.
  @pragma('vm:prefer-inline')
  void _record(Fact<Object?> source) {
    if (identical(source._recordedBy, this)) return;
    source._recordedBy = this;

    final cursor = _cursor;
    final next = cursor == null ? _inputs : cursor.nextInput;
    if (next != null && identical(next.source, source)) {
      next.outcome = source._outcome;
      _cursor = next;
      return;
    }
    final edge = _Edge(source, this, source._outcome)..nextInput = next;
    _cursor = edge;
    if (cursor == null) {
      _inputs = edge;
    } else {
      cursor.nextInput = edge;
    }
    if (_isSubscribed) source._attach(edge);
  }

  void _finishInputs() {
    for (var edge = _inputs; edge != null; edge = edge.nextInput) {
      final source = edge.source;
      if (identical(source._recordedBy, this)) source._recordedBy = null;
    }
    final cursor = _cursor;
    var unread = _inputs;
    if (cursor == null) {
      _inputs = null;
    } else {
      unread = cursor.nextInput;
      cursor.nextInput = null;
    }
    _cursor = null;
    if (!_isSubscribed) return;
    for (; unread != null; unread = unread.nextInput) {
      unread.source._detach(unread);
    }
  }
}

/// Lets listeners hear of all writes in [action] once, after it returns.
///
/// Reads see each write at once. An error does not undo the earlier writes.
R batch<R>(R Function() action) {
  if (_graph.isHeld) return action();
  _graph.isHeld = true;
  try {
    return action();
  } finally {
    _graph.isHeld = false;
    _graph.settle();
  }
}

/// Reads facts without making them inputs of the current rule.
R untracked<R>(R Function() read) {
  final reader = _graph.reader;
  _graph.reader = null;
  try {
    return read();
  } finally {
    _graph.reader = reader;
  }
}

/// Returns the value of [fact], or ends the current rule if it is `null`.
///
/// A rule with a nullable type then becomes `null` itself. Any other rule fails
/// with a [MissingFactException].
T require<T extends Object>(Fact<T?> fact) =>
    fact.value ?? (throw MissingFactException(fact.label));

/// A fact passed to [require] has no value.
final class MissingFactException implements Exception {
  /// Creates an exception for the fact named [label].
  const MissingFactException(this.label);

  /// The label of the missing fact.
  final String? label;

  @override
  String toString() => 'Missing required fact ${label ?? 'without a label'}';
}

/// The error of a rule, which takes the place of its value.
final class FactFailure {
  FactFailure._(this.error, this.stack);

  /// What the rule has thrown.
  final Object error;

  /// Where it was thrown.
  final StackTrace stack;

  bool _isReported = false;

  @override
  String toString() => 'failed: $error';
}

/// A rule depends on its own result.
final class CyclicDerivationError extends StateError {
  /// Creates an error for the fact named [label].
  CyclicDerivationError(String? label)
    : super('Cyclic derivation of ${label ?? 'a fact'}');
}

/// The place of a fact in the graph, for the inspector.
extension FactGraph on Fact<Object?> {
  /// The facts read by the last evaluation, in order.
  List<Fact<Object?>> get inputs => switch (this) {
    _SourceFact() => const [],
    final _DerivedFact<Object?> rule => [
      for (var edge = rule._inputs; edge != null; edge = edge.nextInput)
        edge.source,
    ],
  };

  /// Whether a rule computes this fact.
  bool get isDerived => this is _DerivedFact;

  /// The number of listeners and subscribed rules.
  int get listenerCount {
    var count = _listeners?.length ?? 0;
    for (var edge = _dependents; edge != null; edge = edge.next) {
      count++;
    }
    return count;
  }

  /// Whether [lastOutcome] exists.
  bool get isComputed => switch (this) {
    _SourceFact() => true,
    final _DerivedFact<Object?> rule => rule._isComputed,
  };

  /// Whether the graph keeps [lastOutcome] up to date.
  bool get isCurrent => switch (this) {
    _SourceFact() => true,
    final _DerivedFact<Object?> rule => rule._isSubscribed,
  };

  /// The value or the [FactFailure] of the last evaluation, or `null` before
  /// the first one. Computes nothing.
  Object? get lastOutcome => isComputed ? _failure ?? _value : null;

  /// The value or the [FactFailure], computed if necessary. Never throws.
  Object? get outcome {
    untracked(_refresh);
    return lastOutcome;
  }
}

/// A read of [source] by [target].
///
/// Belongs to the inputs of [target] and, while that has subscribers, also to
/// the dependents of [source].
final class _Edge {
  _Edge(this.source, this.target, this.outcome);

  final Fact<Object?> source;
  final _DerivedFact<Object?> target;

  /// The outcome of [source] that [target] has read.
  Object? outcome;

  /// Whether this edge is among the dependents of [source].
  bool isAttached = false;

  _Edge? previous;
  _Edge? next;
  _Edge? nextInput;
}

/// The state shared by all facts of an isolate.
final class _Graph {
  /// The subscribed rules to check.
  final stale = ListQueue<_DerivedFact<Object?>>();

  /// The facts with listeners to call.
  final changed = ListQueue<Fact<Object?>>();

  /// The rules without subscribers that the current read has checked.
  final detached = <_DerivedFact<Object?>>[];

  /// Whether listeners wait for the end of a batch or of a delivery.
  bool isHeld = false;

  bool _isReading = false;

  /// The rule whose reads are recorded.
  _DerivedFact<Object?>? reader;

  /// Lets rules without subscribers be checked once until [endRead].
  ///
  /// Returns whether the caller has to call it.
  bool beginRead() {
    if (_isReading) return false;
    return _isReading = true;
  }

  void endRead() {
    _isReading = false;
    expireDetached();
  }

  /// Makes the rules without subscribers check their inputs again.
  void expireDetached() {
    if (detached.isEmpty) return;
    for (final rule in detached) {
      if (!rule._isSubscribed) rule._isFresh = false;
    }
    detached.clear();
  }

  /// Checks rules and then calls listeners, unless a batch is open.
  void settle() {
    if (isHeld || (stale.isEmpty && changed.isEmpty)) return;
    isHeld = true;
    while (true) {
      try {
        if (stale.isNotEmpty) {
          _update(stale.removeFirst());
        } else if (changed.isNotEmpty) {
          changed.removeFirst()._notify();
        } else {
          break;
        }
      } on Object catch (error, stack) {
        Zone.current.handleUncaughtError(error, stack);
      }
    }
    isHeld = false;
  }

  void _update(_DerivedFact<Object?> fact) {
    if (!fact._isSubscribed) return;
    fact
      .._refresh()
      .._reportFailure();
  }
}

final _graph = _Graph();

/// The outcome of a rule that is running. Differs from every real one.
final _unknown = Object();
