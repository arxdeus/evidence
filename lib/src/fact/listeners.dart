import 'dart:async';

/// A callback in a list of [Listeners].
///
/// The list is a ring in one direction: the first node knows the last one as
/// its previous, but the last one has no next.
final class Listener {
  Listener._(this._callback) {
    _previous = this;
  }

  final void Function() _callback;
  late Listener _previous;
  Listener? _next;

  @pragma('vm:prefer-inline')
  void _call() {
    try {
      _callback();
    } on Object catch (error, stack) {
      Zone.current.handleUncaughtError(error, stack);
    }
  }
}

/// A list of callbacks, held by its first node. An empty one is `null`.
///
/// Every change returns the first node of the new list.
extension Listeners on Listener? {
  /// The list that [callAll] runs over. There is only one, because a write in
  /// a listener is delivered after the current delivery.
  static Listener? _delivering;

  /// The number of callbacks.
  int get length {
    var length = 0;
    for (var node = this; node != null; node = node._next) {
      length++;
    }
    return length;
  }

  /// Adds [callback] to the end.
  Listener add(void Function() callback) {
    final added = Listener._(callback);
    final first = this;
    if (first == null) return added;
    added._previous = first._previous;
    first._previous._next = added;
    first._previous = added;
    return first;
  }

  /// Removes one [callback], if there is any.
  Listener? remove(void Function() callback) {
    final removed = _find(callback);
    if (removed == null) return this;
    if (identical(this, _delivering)) return _copyWithout(removed);

    final next = removed._next;
    (next ?? this!)._previous = removed._previous;
    if (identical(removed, this)) return next;
    removed._previous._next = next;
    return this;
  }

  Listener? _find(void Function() callback) {
    // Comparing callbacks is slow, and the newest one often goes first.
    final last = this?._previous;
    if (last?._callback == callback) return last;
    var node = this;
    while (node != null && node._callback != callback) {
      node = node._next;
    }
    return node;
  }

  /// Leaves the old nodes to the delivery that runs over them.
  Listener? _copyWithout(Listener removed) {
    _delivering = null;
    Listener? copy;
    for (var node = this; node != null; node = node._next) {
      if (!identical(node, removed)) copy = copy.add(node._callback);
    }
    return copy;
  }

  /// Calls every callback that is in the list at this moment.
  void callAll() {
    final last = this?._previous;
    var node = _delivering = this;
    while (node != null) {
      node._call();
      node = identical(node, last) ? null : node._next;
    }
    _delivering = null;
  }
}
