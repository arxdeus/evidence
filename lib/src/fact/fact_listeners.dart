part of 'package:evidence/src/scope/scope.dart';

/// Keeps track of the direct listeners and dependent rules of one fact.
///
/// The two kinds of subscribers live in separate intrusive linked lists.
sealed class _ReactiveSource<T> implements ValueListenable<T> {
  _ListenerList<T>? _listenerList;

  /// The first edge to a rule that is live and reads this source.
  _Dependency? _firstDependent;

  /// The edge to the rule being evaluated, while its inputs are indexed.
  _Dependency? _indexedEdge;

  /// A combination of the flags declared in fact.dart.
  int _status = 0;

  bool get _disposed => _status.hasFlag(_disposedBit);

  _ListenerNode? get _listeners => _listenerList?.newest;
  bool get _hasListeners =>
      _listenerList != null &&
      (!_status.hasFlag(_pruneBit) || _listenerList!.hasActive);

  /// Whether this source has direct listeners or dependent rules.
  @pragma('vm:prefer-inline')
  bool get hasListeners => _firstDependent != null || _hasListeners;

  /// Whether this source must stay connected to its own inputs.
  bool get _live;

  /// Called before the first subscriber is added.
  void _activate();

  /// Called after the last subscriber is removed.
  void _deactivate();

  /// Reports an error thrown by a listener.
  void _report(Object error, StackTrace stack);

  void _cancelPublication() => _listenerList?.cancelPublication();

  @override
  @pragma('vm:prefer-inline')
  void addListener(VoidCallback listener) {
    if (_disposed) return;
    _addListenerNode(_ListenerNode(listener));
  }

  @pragma('vm:prefer-inline')
  void _addListenerNode(_ListenerNode node) {
    if (_disposed) return;
    if (!_live) _activate();
    final list = _listenerList ??= _ListenerList<T>();
    node.next = list.newest;
    list.newest?.prev = node;
    list.newest = node;
    list.oldest ??= node;
  }

  @override
  void removeListener(VoidCallback listener) {
    for (var node = _listenerList?.oldest; node != null; node = node.prev) {
      if (node.removed || node.callback != listener) continue;
      _removeListenerNode(node);
      return;
    }
  }

  void _removeListenerNode(_ListenerNode node) {
    if (node.removed || _disposed) return;
    node.removed = true;
    if (_status.hasFlag(_notifyingBit)) {
      // Keep the links until delivery ends: the current change still reaches
      // every listener that was registered when it started.
      _status |= _pruneBit;
    } else {
      _unlink(node);
    }
    if (!_hasListeners) _cancelPublication();
    if (!_live) _deactivate();
  }

  void _unlink(_ListenerNode node) {
    final prev = node.prev;
    final next = node.next;

    if (prev != null) {
      prev.next = next;
    } else {
      _listenerList!.newest = next;
    }
    if (next != null) {
      next.prev = prev;
    } else {
      _listenerList!.oldest = prev;
      if (prev == null) _listenerList = null;
    }
    node.prev = null;
    node.next = null;
  }

  void _pruneListeners() {
    _status &= ~_pruneBit;
    final disposed = _disposed;
    var node = _listeners;
    while (node != null) {
      final next = node.next;
      if (disposed || node.removed) _unlink(node);
      node = next;
    }
  }

  @pragma('vm:prefer-inline')
  void _attachDependent(_Dependency node) {
    if (node.attached || _disposed) return;
    if (!_live) _activate();
    node.next = _firstDependent;
    _firstDependent?.prev = node;
    _firstDependent = node;
  }

  @pragma('vm:prefer-inline')
  void _detachDependent(_Dependency node) {
    if (!node.attached) return;
    final prev = node.prev;
    final next = node.next;

    if (prev != null) {
      prev.next = next;
    } else {
      _firstDependent = next;
    }
    next?.prev = prev;
    node.prev = null;
    node.next = null;
    if (!_live) _deactivate();
  }

  // Mark both sides of a diamond before delivering any user callbacks.
  @pragma('vm:prefer-inline')
  void _markDependents() {
    for (var node = _firstDependent; node != null; node = node.next) {
      node.target._markDirty();
    }
  }

  /// Runs the direct listeners in registration order.
  @pragma('vm:prefer-inline')
  void _notifyListeners() {
    _status |= _notifyingBit;
    _runCallbacks();
    _status &= ~_notifyingBit;
    if (_status.hasFlag(_pruneBit)) _pruneListeners();
  }

  // A listener registered by a callback first hears of the next change. One
  // that throws does not stop the others.
  @pragma('vm:prefer-inline')
  void _runCallbacks() {
    final list = _listenerList;
    final last = list?.newest;
    var node = list?.oldest;
    while (node != null) {
      final next = node.prev;
      try {
        node.callback();
      } on Object catch (error, stack) {
        _report(error, stack);
      }
      if (identical(node, last) || _disposed) break;
      node = next;
    }
  }

  @mustCallSuper
  void dispose() {
    if (_disposed) return;
    _status |= _disposedBit;
    _closeListeners();
    var edge = _firstDependent;
    while (edge != null) {
      final next = edge.next;
      edge.prev = null;
      edge.next = null;
      edge = next;
    }
    _firstDependent = null;
    _indexedEdge = null;
  }

  void _closeListeners() {
    // Delivery stops at once and then releases the links itself.
    final notifying = _status.hasFlag(_notifyingBit);
    var node = _listeners;
    while (node != null) {
      final next = node.next;
      if (!notifying) _unlink(node);
      node.onSourceDisposed();
      node = next;
    }
    if (notifying) _status |= _pruneBit;
  }
}

/// Direct listeners of one source and the change waiting to reach them.
final class _ListenerList<T> {
  _ListenerNode? newest;
  _ListenerNode? oldest;

  _Publication publication = _Publication.none;

  /// The value before the pending publication.
  T? before;

  bool get hasActive {
    var node = newest;
    while (node != null && node.removed) {
      node = node.next;
    }
    return node != null;
  }

  void cancelPublication() {
    before = null;
    publication = _Publication.none;
  }
}

enum _Publication {
  none,

  /// One change is waiting.
  pending,

  /// Several changes are waiting and may have restored the original value.
  coalesced,

  /// A failed rule has a value again, which is news whatever the value is.
  recovered,
}

/// A callback listener. Stream subscriptions extend it to avoid a second
/// allocation.
class _ListenerNode {
  _ListenerNode(this.callback);

  VoidCallback callback;
  _ListenerNode? prev;
  _ListenerNode? next;
  bool removed = false;

  void onSourceDisposed() {}
}

/// A stream view of a fact, created on demand.
@immutable
final class _FactStream<T> extends Stream<T> {
  const _FactStream(this._fact);

  final Fact<T> _fact;

  @override
  bool get isBroadcast => true;

  @override
  StreamSubscription<T> listen(
    void Function(T event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _FactSubscription<T>(_fact, onData, onDone);

  @override
  bool operator ==(Object other) =>
      other is _FactStream<T> && identical(other._fact, _fact);

  @override
  int get hashCode => identityHashCode(_fact);
}

/// A stream subscription that is its own listener node.
///
/// Changes that arrive during a pause are skipped, not buffered. The current
/// value is always available from the fact.
final class _FactSubscription<T> extends _ListenerNode
    with BaseSubscription<T> {
  _FactSubscription(
    this._source,
    void Function(T)? onData,
    void Function()? onDone,
  ) : super(_ignore) {
    dataHandler = onData;
    doneHandler = onDone;
    if (_source._disposed) {
      onSourceDisposed();
      return;
    }
    callback = _deliver;
    _source._addListenerNode(this);
  }

  final Fact<T> _source;

  @override
  bool isCanceled = false;

  static void _ignore() {}

  void _deliver() {
    if (isCanceled || isPaused) return;
    dataHandler?.call(_source.value);
  }

  @override
  void handleResume() {}

  @override
  void onSourceDisposed() {
    if (!isCanceled) _finish();
  }

  @override
  Future<void> cancel() {
    if (!isCanceled) {
      _source._removeListenerNode(this);
      _finish();
    }
    return Future<void>.value();
  }

  void _finish() {
    isCanceled = true;
    final done = doneHandler;
    dataHandler = null;
    doneHandler = null;
    try {
      done?.call();
    } on Object catch (error, stack) {
      _source._report(error, stack);
    }
  }
}
