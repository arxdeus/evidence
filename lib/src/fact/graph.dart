part of 'fact.dart';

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

  /// The rule whose reads are recorded.
  static _DerivedFact<Object?>? reader;

  /// The input that [reader] has read last.
  static _Edge? cursor;

  /// The inputs up to [cursor], if there are many.
  static Set<FactNode<Object?>>? recorded;

  /// Starts a read, during which rules without subscribers are checked once.
  ///
  /// Returns whether the caller has to end it, because no other read is open.
  @pragma('vm:prefer-inline')
  static bool beginRead() {
    if (isReading) return false;
    return isReading = true;
  }

  /// Ends the outermost read.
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
      _settleAll();
    } finally {
      isHeld = false;
    }
  }

  static void _settleAll() {
    while (stale.isNotEmpty || changed.isNotEmpty) {
      _settleNext();
    }
  }

  /// Checks a rule or, if all are up to date, calls the listeners of a fact.
  static void _settleNext() {
    try {
      if (stale.isNotEmpty) return stale.removeFirst()._settle();
      changed.removeFirst()._notify();
    } on Object catch (error, stack) {
      Zone.current.handleUncaughtError(error, stack);
    }
  }
}

/// A first-in, first-out queue that reuses its storage.
final class _Queue {
  static const _minLength = 16;
  static const _maxIdleLength = 1024;

  List<FactNode<Object?>?> _nodes = List.filled(_minLength, null);
  int _first = 0;
  int _end = 0;

  bool get isNotEmpty => _first != _end;

  void add(FactNode<Object?> node) {
    if (_end == _nodes.length) _makeRoom();
    _nodes[_end++] = node;
  }

  FactNode<Object?> removeFirst() {
    final node = _nodes[_first]!;
    _nodes[_first++] = null;
    if (_first == _end) _reset();
    return node;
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

  void _reset() {
    _first = _end = 0;
    // A rare burst must not occupy its storage forever.
    if (_nodes.length > _maxIdleLength) _nodes = List.filled(_minLength, null);
  }
}

/// Stands for no value at all, where `null` may be one.
const _nothing = _Nothing();

final class _Nothing {
  const _Nothing();
}
