import 'dart:async';

import 'package:evidence/src/fact/listeners.dart';
import 'package:evidence/src/observer.dart';
import 'package:evidence/src/scope.dart';
import 'package:evidence/src/subscription.dart';
import 'package:listen/listen.dart';

part 'derived_fact.dart';
part 'failures.dart';
part 'graph.dart';
part 'rule_state.dart';

// How a change travels:
//
// 1. A write marks the subscribed rules below as stale and queues the fact for
//    its listeners.
// 2. The graph settles: it checks stale rules and then calls listeners, so they
//    never see a mix of old and new values.
// 3. A rule compares the identities of its inputs with those it has read and
//    runs only if one of them is another object.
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

  Listener? _listeners;

  /// What listeners have seen last, while a change waits for them.
  Object? _before = _nothing;

  FactFailure? get _failure => null;

  /// The first input, in read order.
  _Edge? get _inputs => null;

  /// An object that is replaced whenever this value changes.
  ///
  /// A rule keeps the one it has read and later compares it with the current
  /// one. Usually the value itself, but a failure, a cycle or a custom equality
  /// needs another object.
  Object? get _identity;

  /// Whether listeners or subscribed rules depend on this value.
  bool get hasListeners => _dependents != null || _listeners != null;

  /// Called after the first subscriber is added.
  void _activate() {}

  /// Called after the last subscriber is removed.
  void _deactivate() {}

  /// Brings this value up to date for a read.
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
    _listeners = _listeners.add(listener);
    if (isFirst) _activate();
  }

  /// Removes [listener]. A change that is being delivered still reaches it.
  @override
  void removeListener(void Function() listener) {
    if (_listeners == null) return;
    _listeners = _listeners.remove(listener);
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

  /// Forgets everyone who waits for a change.
  ///
  /// Also unlinks the rules, which would otherwise refer to each other.
  void _dropSubscribers() {
    _listeners = null;
    var edge = _dependents;
    _dependents = null;
    while (edge != null) {
      final next = edge.next;
      edge
        ..previous = null
        ..next = null;
      edge = next;
    }
  }

  @pragma('vm:prefer-inline')
  bool _isSame(T a, T b) {
    final equality = _equality;
    return equality == null
        ? identical(a, b) || a == b
        : equality.areSame(a, b);
  }

  /// Tells the observer and the rules that the outcome is no longer [before].
  @pragma('vm:prefer-inline')
  void _replaceOutcome(Object? before) {
    if (_equality case final equality?) _equality = _Equality(equality.areSame);
    Observer.current?.changed(this, before, _failure ?? _value);
  }

  /// Tells everyone that the outcome is no longer [before], listeners later.
  void _publish(Object? before) {
    _replaceOutcome(before);
    if (_listeners == null || !identical(_before, _nothing)) return;
    _before = before;
    _Graph.changed.add(this);
  }

  /// Calls the listeners, if they have not seen the current value yet.
  void _notify() {
    final before = _before;
    if (identical(before, _nothing)) return;
    _before = _nothing;
    // A failure has no value to show. Listeners will hear of the recovery.
    if (_failure != null) return;
    // Several writes may have led back to the first value.
    if (before is! FactFailure && _isSame(before as T, _value)) return;
    _listeners.callAll();
  }
}

/// A custom equality and the identity of the last change.
final class _Equality<T> {
  _Equality(this.areSame);

  final bool Function(T, T) areSame;
}

/// A piece of state.
///
/// Holds no resources and is collected like any object, so [dispose] is
/// optional. It helps if somebody may still refer to the fact or listen to it.
final class Fact<T> extends FactNode<T> with Ownable implements Disposable {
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
  Object? get _identity => _equality ?? _value;

  /// Turns this fact into a constant: it keeps its value and forgets all
  /// listeners, streams and rules that wait for a change.
  ///
  /// Reading it stays possible, and rules that have read it keep working. A new
  /// listener is ignored, and [stream] stays silent without a done event.
  /// Writing is a mistake: it fails an assertion in debug builds and does
  /// nothing in release builds.
  ///
  /// A scope disposes the facts that it has created with `scope.fact` or got
  /// through [Scope.own]. A scope that only listens to this fact refers to it
  /// until that scope ends.
  @override
  void dispose() {
    leaveOwners();
    _dropSubscribers();
  }

  @override
  void addListener(void Function() listener) {
    if (!hasEnded) super.addListener(listener);
  }

  @override
  void _attach(_Edge edge) {
    if (!hasEnded) super._attach(edge);
  }

  /// The changes of this fact, without its current value.
  ///
  /// A paused subscription receives them after it resumes.
  Stream<T> get stream =>
      SyncStream(this, (onData) => _FactSubscription(this, onData));

  @override
  @pragma('vm:prefer-inline')
  T get value {
    _Graph.reader?._record(this, _identity);
    return _value;
  }

  /// Publishes the change at once or at the end of the outermost [batch].
  ///
  /// Throws a [StateError] inside a rule: it computes a value and has no
  /// effects. Does nothing after [dispose], except for a failed assertion.
  set value(T next) {
    if (_Graph.reader != null) {
      throw StateError('Cannot write a fact while computing another one');
    }
    if (hasEnded) {
      assert(false, 'Cannot write ${label ?? 'a fact'} after its disposal');
      return;
    }
    final before = _value;
    if (_isSame(before, next)) return;
    _value = next;
    if (_Graph.isReading) _Graph.expireDetached();
    if (_dependents == null && !_Graph.isHeld) return _publishAlone(before);
    _publish(before);
    _invalidateDependents();
    _Graph.settle();
  }

  /// Skips the queues: nothing else can change, so listeners need not wait.
  void _publishAlone(Object? before) {
    _replaceOutcome(before);
    if (_listeners == null) return;
    _Graph.isHeld = true;
    try {
      _listeners.callAll();
    } finally {
      _Graph.isHeld = false;
      _Graph.settle();
    }
  }

  /// Writes the value computed from the current one.
  void update(T Function(T current) transform) => value = transform(_value);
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

/// The place of a fact in the graph, for the inspector.
extension FactGraph on FactNode<Object?> {
  /// The facts read by the last evaluation, in order.
  List<FactNode<Object?>> get inputs => [
    for (var edge = _inputs; edge != null; edge = edge.nextInput) edge.source,
  ];

  /// Whether a rule computes this fact.
  bool get isDerived => this is _DerivedFact;

  /// The number of listeners and subscribed rules.
  int get listenerCount {
    var count = _listeners.length;
    for (var edge = _dependents; edge != null; edge = edge.next) {
      count++;
    }
    return count;
  }

  /// Whether [lastOutcome] exists.
  bool get isComputed => switch (this) {
    Fact() => true,
    final _DerivedFact<Object?> rule => rule._state.isComputed,
  };

  /// Whether the graph keeps [lastOutcome] up to date.
  bool get isCurrent => switch (this) {
    Fact() => true,
    final _DerivedFact<Object?> rule => rule._state.isSubscribed,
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
