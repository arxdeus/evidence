import 'dart:async';

import 'package:evidence/src/observer.dart';
import 'package:evidence/src/subscription.dart';
import 'package:listen/listen.dart';
import 'package:meta/meta.dart';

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

/// A value in the graph: a [Fact] or the result of a rule.
///
/// Reading [value] inside a rule makes it an input of the rule.
sealed class FactNode<T> implements ValueListenable<T> {
  FactNode._(this.label, bool Function(T, T)? equality)
    : _equality = equality == null ? null : _Equality(equality) {
    Observer.current?.created(this);
  }

  /// The name shown by the inspector.
  final String? label;

  /// The custom equality, if any.
  ///
  /// It may publish the same object again, so the object cannot tell a rule
  /// about the change. This one can: every change replaces it.
  _Equality<T>? _equality;

  late T _value;

  _Edge? _dependents;

  /// The first listener.
  _Listener? _listeners;

  /// What listeners have seen last, while a change waits for them.
  Object? _before = _nothing;

  FactFailure? get _failure => null;

  /// Identifies what a rule sees when it reads this value.
  Object? get _outcome;

  /// Whether listeners or subscribed rules depend on this value.
  bool get hasListeners => _dependents != null || _listeners != null;

  /// Called after the first subscriber is added.
  void _activate() {}

  /// Called after the last subscriber is removed.
  void _deactivate() {}

  void _refresh() {}

  /// Forgets that this value is up to date, unless it hears of changes.
  void _expire() {}

  /// Updates this value after a write.
  void _settle() {}

  /// Calls [listener] after each change, once all values are up to date.
  ///
  /// Its error goes to the zone and does not stop the other listeners.
  @override
  void addListener(void Function() listener) {
    final isFirst = !hasListeners;
    // A change from before the subscription is not news.
    if (isFirst) _refresh();
    _append(_Listener(listener));
    if (isFirst) _activate();
  }

  void _append(_Listener listener) {
    final first = _listeners;
    if (first == null) {
      _listeners = listener;
      return;
    }
    listener.previous = first.previous;
    first.previous.next = listener;
    first.previous = listener;
  }

  /// Removes [listener]. A change that is being delivered still reaches it.
  @override
  void removeListener(void Function() listener) {
    final first = _listeners;
    if (first == null) return;
    // Comparing callbacks is slow, and the newest one often goes first.
    var removed = first.previous;
    if (removed.callback != listener) {
      removed = first;
      while (removed.callback != listener) {
        final next = removed.next;
        if (next == null) return;
        removed = next;
      }
    }
    if (identical(_Graph.delivering, this)) {
      // The delivery goes on over the old nodes.
      _Graph.delivering = null;
      _listeners = null;
      for (_Listener? node = first; node != null; node = node.next) {
        if (!identical(node, removed)) _append(_Listener(node.callback));
      }
    } else {
      final next = removed.next;
      if (identical(removed, first)) {
        _listeners = next;
      } else {
        removed.previous.next = next;
      }
      (next ?? first).previous = removed.previous;
    }
    if (_listeners != null) return;
    _before = _nothing;
    if (!_isObserved) _deactivate();
  }

  /// Whether a listener depends on this value, directly or through rules.
  bool get _isObserved =>
      hasListeners && (!_Graph.hasCycles || _leadsToListener(Set.identity()));

  /// Tells a live rule from the members of a cycle that only keep each other.
  bool _leadsToListener(Set<FactNode<Object?>> visited) {
    if (_listeners != null) return true;
    if (!visited.add(this)) return false;
    for (var edge = _dependents; edge != null; edge = edge.next) {
      if (edge.target._leadsToListener(visited)) return true;
    }
    return false;
  }

  // In a cycle, activating or deactivating a rule can lead back to it. Both
  // steps may then meet edges that the inner one has already handled.

  void _attach(_Edge edge) {
    if (edge.isAttached) return;
    final isFirst = !hasListeners;
    edge.next = _dependents;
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
      ..previous = null
      ..next = null;
    if (!_isObserved) _deactivate();
  }

  void _invalidateDependents() {
    for (var edge = _dependents; edge != null; edge = edge.next) {
      edge.target._invalidate();
    }
  }

  @pragma('vm:prefer-inline')
  bool _isSame(T a, T b) {
    final equality = _equality;
    return equality == null
        ? identical(a, b) || a == b
        : equality.areSame(a, b);
  }

  /// Announces the outcome that has replaced [before], but not to listeners.
  @pragma('vm:prefer-inline')
  void _announce(Object? before) {
    if (_equality case final equality?) _equality = _Equality(equality.areSame);
    Observer.current?.changed(this, before, _failure ?? _value);
  }

  /// Announces the outcome that has replaced [before].
  void _publish(Object? before) {
    _announce(before);
    if (_listeners == null || !identical(_before, _nothing)) return;
    _before = before;
    _Graph.changed.add(this);
  }

  void _notify() {
    final before = _before;
    if (identical(before, _nothing)) return;
    _before = _nothing;
    // A failure has no value to show. Listeners will hear of the recovery.
    if (_failure != null) return;
    // Several writes may have led back to the first value.
    if (before is! FactFailure && _isSame(before as T, _value)) return;
    _callListeners();
  }

  void _callListeners() {
    var node = _listeners;
    // Later ones have not been here when the change happened.
    final last = node?.previous;
    _Graph.delivering = this;
    while (node != null) {
      try {
        node.callback();
      } on Object catch (error, stack) {
        Zone.current.handleUncaughtError(error, stack);
      }
      if (identical(node, last)) break;
      node = node.next;
    }
    _Graph.delivering = null;
  }
}

/// A piece of state.
///
/// A fact needs no disposal. It holds no resources and is collected like any
/// object.
final class Fact<T> extends FactNode<T> {
  /// Creates a state that starts with [initial] and changes through [value].
  ///
  /// Writing a value that is the same by [equality] changes nothing.
  Fact(T initial, {String? label, bool Function(T, T)? equality})
    : super._(label, equality) {
    _value = initial;
  }

  /// Creates a value computed by [compute], a pure function of facts.
  ///
  /// It cannot be written. The rule runs on demand and is subscribed to its
  /// inputs only while something listens to the result.
  ///
  /// An error is an outcome like any other: every read throws it until an input
  /// changes. While something listens, the error also goes to the zone, and the
  /// listeners are called once the rule recovers.
  static ValueListenable<T> derived<T>(
    T Function() compute, {
    String? label,
    bool Function(T, T)? equality,
  }) => _DerivedFact(compute, label, equality);

  @override
  Object? get _outcome => _equality ?? _value;

  /// The changes of this fact, without its current value.
  ///
  /// A paused subscription receives them after it resumes.
  Stream<T> get stream => _FactStream(this);

  @override
  @pragma('vm:prefer-inline')
  T get value {
    _Graph.reader?._record(this, _outcome);
    return _value;
  }

  /// Publishes the change at once or at the end of the outermost [batch].
  ///
  /// Throws a [StateError] inside a rule: it computes a value and has no
  /// effects.
  set value(T next) {
    if (_Graph.reader != null) {
      throw StateError('Cannot write a fact while computing another one');
    }
    final before = _value;
    if (_isSame(before, next)) return;
    _value = next;
    if (_Graph.isReading) _Graph.expireDetached();
    if (_dependents != null || _Graph.isHeld) {
      _publish(before);
      _invalidateDependents();
      return _Graph.settle();
    }
    // Nothing else can change, so the listeners need not wait in the queue.
    _announce(before);
    if (_listeners == null) return;
    _Graph.isHeld = true;
    try {
      _callListeners();
    } finally {
      _Graph.isHeld = false;
      _Graph.settle();
    }
  }

  /// Writes the value computed from the current one.
  void update(T Function(T current) transform) => value = transform(_value);
}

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

  final T Function() _compute;

  @override
  FactFailure? _failure;

  /// The first input, in read order.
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

  @override
  void addListener(void Function() listener) {
    final isOutermost = !_Graph.isReading;
    _Graph.isReading = true;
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
  @pragma('vm:prefer-inline')
  void _refresh() {
    if (!_has(_isFresh | _isRunning)) _check();
  }

  void _check() {
    final isOutermost = !_Graph.isReading;
    _Graph.isReading = true;
    if (!isOutermost && !_has(_isSubscribed)) _Graph.detached.add(this);
    // A write during the check makes this rule stale again.
    _state |= _isFresh | _isRunning;
    try {
      if (!_has(_isComputed) || _hasNewInputs()) _evaluate();
    } finally {
      _state &= ~_isRunning;
      if (isOutermost) {
        _expire();
        _Graph.endRead();
      }
    }
  }

  bool _hasNewInputs() {
    for (var edge = _inputs; edge != null; edge = edge.nextInput) {
      final source = edge.source;
      if (source is _DerivedFact<Object?>) {
        source._refresh();
        // Only the next evaluation can tell whether the cycle is still there.
        if (source._has(_isRunning)) return true;
      }
      if (!identical(source._outcome, edge.outcome)) return true;
    }
    return false;
  }

  void _evaluate() {
    final reader = _Graph.reader;
    final cursor = _Graph.cursor;
    final recorded = _Graph.recorded;
    _Graph.reader = this;
    _Graph.cursor = null;
    _Graph.recorded = null;
    try {
      _commit(_compute());
    } on Object catch (error, stack) {
      if (error is! MissingFactException || !_becomeAbsent()) {
        _fail(error, stack);
      }
    } finally {
      _dropUnread(_Graph.cursor);
      _Graph.reader = reader;
      _Graph.cursor = cursor;
      _Graph.recorded = recorded;
    }
  }

  /// Settles on `null`, if [T] allows it, because a required input is missing.
  bool _becomeAbsent() {
    if (null is! T) return false;
    try {
      _commit(null as T);
    } on Object catch (error, stack) {
      // The custom equality has failed.
      _fail(error, stack);
    }
    return true;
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
    final before = _has(_isComputed) ? _failure ?? _value : _nothing;
    _failure = _inputFailure(error) ?? FactFailure._(error, stack);
    _state |= _isComputed;
    if (!identical(before, _nothing)) _publish(before);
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
  void _reportFailure() {
    if (_failure case final failure?) failure._report();
  }

  @override
  void _settle() {
    if (!_has(_isSubscribed)) return;
    _refresh();
    _reportFailure();
  }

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
    var length = 0;
    for (var edge = _inputs!; !identical(edge, last); edge = edge.nextInput!) {
      if (identical(edge.source, source)) return true;
      length++;
    }
    if (length < 32) return false;
    // Too many to search through on every read.
    final recorded = _Graph.recorded = Set.identity()..add(source);
    for (var edge = _inputs!; !identical(edge, last); edge = edge.nextInput!) {
      recorded.add(edge.source);
    }
    recorded.add(last.source);
    return false;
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

/// Lets listeners hear of all writes in [action] once, after it returns.
///
/// Reads see each write at once. An error does not undo the earlier writes.
R batch<R>(R Function() action) {
  if (_Graph.isHeld) return action();
  _Graph.isHeld = true;
  try {
    return action();
  } finally {
    _Graph.isHeld = false;
    _Graph.settle();
  }
}

/// Reads facts without making them inputs of the current rule.
R untracked<R>(R Function() read) {
  final reader = _Graph.reader;
  _Graph.reader = null;
  try {
    return read();
  } finally {
    _Graph.reader = reader;
  }
}

/// Returns the value of [fact], or ends the current rule if it is `null`.
///
/// A rule with a nullable type then becomes `null` itself. Any other rule fails
/// with a [MissingFactException].
T require<T extends Object>(ValueListenable<T?> fact) =>
    fact.value ??
    (throw MissingFactException(fact is FactNode<T?> ? fact.label : null));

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

  void _report() {
    if (_isReported) return;
    _isReported = true;
    untracked(() => Zone.current.handleUncaughtError(error, stack));
  }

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
extension FactGraph on FactNode<Object?> {
  /// The facts read by the last evaluation, in order.
  List<FactNode<Object?>> get inputs => switch (this) {
    Fact() => const [],
    final _DerivedFact<Object?> rule => [
      for (var edge = rule._inputs; edge != null; edge = edge.nextInput)
        edge.source,
    ],
  };

  /// Whether a rule computes this fact.
  bool get isDerived => this is _DerivedFact;

  /// The number of listeners and subscribed rules.
  int get listenerCount {
    var count = 0;
    for (var node = _listeners; node != null; node = node.next) {
      count++;
    }
    for (var edge = _dependents; edge != null; edge = edge.next) {
      count++;
    }
    return count;
  }

  /// Whether [lastOutcome] exists.
  bool get isComputed => switch (this) {
    Fact() => true,
    final _DerivedFact<Object?> rule => rule._has(_DerivedFact._isComputed),
  };

  /// Whether the graph keeps [lastOutcome] up to date.
  bool get isCurrent => switch (this) {
    Fact() => true,
    final _DerivedFact<Object?> rule => rule._has(_DerivedFact._isSubscribed),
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

/// A callback in the list of its fact.
///
/// The list is a ring in one direction: the first node knows the last one as
/// its previous, but the last one has no next.
final class _Listener {
  _Listener(this.callback) {
    previous = this;
  }

  final void Function() callback;
  late _Listener previous;
  _Listener? next;
}

/// A custom equality and the identity of the last change.
final class _Equality<T> {
  _Equality(this.areSame);

  final bool Function(T, T) areSame;
}

@immutable
final class _FactStream<T> extends Stream<T> {
  const _FactStream(this._fact);

  final Fact<T> _fact;

  @override
  bool get isBroadcast => true;

  @override
  StreamSubscription<T> listen(
    void Function(T value)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _FactSubscription(_fact, onData);

  // A StreamBuilder must not subscribe again on every build.
  @override
  bool operator ==(Object other) =>
      other is _FactStream && identical(other._fact, _fact);

  @override
  int get hashCode => identityHashCode(_fact);
}

final class _FactSubscription<T> extends SyncSubscription<T> {
  _FactSubscription(Fact<T> fact, super.onData) : _fact = fact {
    fact.addListener(_forward);
  }

  Fact<T>? _fact;

  void _forward() {
    if (_fact case final fact?) add(fact._value);
  }

  @override
  bool get isCanceled => _fact == null;

  @override
  void detach() {
    _fact!.removeListener(_forward);
    _fact = null;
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

  _Edge? previous;
  _Edge? next;
  _Edge? nextInput;

  /// Whether this edge is among the dependents of [source].
  bool get isAttached =>
      previous != null || identical(source._dependents, this);
}

/// The state shared by all facts of an isolate.
///
/// Static, because a shared instance would cost one more load on every access.
// ignore: avoid_classes_with_only_static_members
abstract final class _Graph {
  /// The subscribed rules to check.
  static final stale = _Queue();

  /// The facts with listeners to call.
  static final changed = _Queue();

  /// The rules without subscribers that the current read has checked.
  static final detached = _Queue();

  /// Whether listeners wait for the end of a batch or of a delivery.
  static bool isHeld = false;

  /// Whether rules without subscribers are checked only once.
  static bool isReading = false;

  /// Whether a rule has ever depended on itself. Few programs pay for that.
  static bool hasCycles = false;

  /// The fact whose listeners are being called.
  static FactNode<Object?>? delivering;

  /// The rule whose reads are recorded.
  static _DerivedFact<Object?>? reader;

  /// The input that [reader] has read last.
  static _Edge? cursor;

  /// The inputs up to [cursor], if there are many.
  static Set<FactNode<Object?>>? recorded;

  static void endRead() {
    isReading = false;
    expireDetached();
  }

  /// Makes the rules without subscribers check their inputs again.
  static void expireDetached() {
    while (detached.isNotEmpty) {
      detached.removeFirst()._expire();
    }
  }

  /// Checks rules and then calls listeners, unless a batch is open.
  static void settle() {
    if (isHeld) return;
    isHeld = true;
    try {
      while (true) {
        try {
          if (stale.isNotEmpty) {
            stale.removeFirst()._settle();
          } else if (changed.isNotEmpty) {
            changed.removeFirst()._notify();
          } else {
            return;
          }
        } on Object catch (error, stack) {
          Zone.current.handleUncaughtError(error, stack);
        }
      }
    } finally {
      isHeld = false;
    }
  }
}

/// A first-in, first-out queue that reuses its storage.
final class _Queue {
  static const _length = 16;

  List<FactNode<Object?>?> _nodes = List.filled(_length, null);
  int _first = 0;
  int _end = 0;

  bool get isNotEmpty => _first != _end;

  void add(FactNode<Object?> node) {
    if (_end == _nodes.length) _makeRoom();
    _nodes[_end++] = node;
  }

  void _makeRoom() {
    final nodes = _nodes;
    final count = _end - _first;
    // Few nodes only need to move to the start.
    if (count > nodes.length ~/ 2) {
      _nodes = List.filled(nodes.length * 2, null);
    }
    _nodes
      ..setRange(0, count, nodes, _first)
      ..fillRange(count, _nodes.length, null);
    _first = 0;
    _end = count;
  }

  FactNode<Object?> removeFirst() {
    final node = _nodes[_first]!;
    _nodes[_first++] = null;
    if (_first == _end) {
      _first = _end = 0;
      // A rare burst must not occupy its storage forever.
      if (_nodes.length > 1024) _nodes = List.filled(_length, null);
    }
    return node;
  }
}

/// Stands for no value at all, where `null` may be one.
const _nothing = _Nothing();

final class _Nothing {
  const _Nothing();
}
