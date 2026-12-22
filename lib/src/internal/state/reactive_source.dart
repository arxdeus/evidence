part of 'package:evidence/src/fact.dart';

/// Base class for reactive sources with optimized subscription system.
///
/// Uses separate linked lists for callback listeners and reactive dependencies.
sealed class _ReactiveSource<T> extends Stream<T>
    implements ValueListenable<T> {
  _ListenerList<T>? _listenerList;

  /// Head of linked list of dependency nodes.
  _DependencyNode? _dependencies;

  /// Current node during dependency tracking.
  _DependencyNode? _trackingNode;

  /// Lifecycle and dispatch flags.
  int _status = 0;
  bool get _disposed => _status.hasFlag(_disposedBit);

  _ListenerNode? get _listeners => _listenerList?.newest;
  int get _listenerCount => _listenerList?.count ?? 0;

  /// Whether any listeners are currently registered.
  @pragma('vm:prefer-inline')
  bool get hasListeners => _dependencies != null || _listenerCount != 0;

  /// Whether to publish a snapshot after the dependencies have settled.
  bool get _usesSnapshots => false;
  bool get _live;
  void _activate();
  void _deactivate();

  void _cancelPublication() => _listenerList?.cancelPublication();

  @override
  @pragma('vm:prefer-inline')
  void addListener(VoidCallback listener) {
    if (_disposed) return;
    _addListenerNode(_ListenerNode(listener));
  }

  /// Links a pre-built [node] at the head of the listener list.
  ///
  /// Used by [_ReactiveSubscription], which is itself a [_ListenerNode].
  @pragma('vm:prefer-inline')
  void _addListenerNode(_ListenerNode node) {
    if (_disposed) return;
    if (!_live) _activate();
    final list = _listenerList ??= _ListenerList<T>();
    node.next = list.newest;
    list.newest?.prev = node;
    list.newest = node;
    list.oldest ??= node;
    list.count++;
  }

  @override
  void removeListener(VoidCallback listener) {
    final snapshot = _usesSnapshots;
    for (
      var node = snapshot ? _listenerList?.oldest : _listeners;
      node != null;
      node = snapshot ? node.prev : node.next
    ) {
      if (node.removed || node.callback != listener) continue;
      _removeListenerNode(node);
      return;
    }
  }

  void _removeListenerNode(_ListenerNode node) {
    if (node.removed || _disposed) return;
    node.removed = true;
    _listenerList!.count--;
    if (_status.hasFlag(_notifyingBit)) {
      // Keep the walk intact until dispatch ends. Only snapshots still
      // invoke removed callbacks.
      _status |= _pruneBit;
    } else {
      _unlink(node);
    }
    if (_listenerCount == 0) _cancelPublication();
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
  void _addDependencyNode(_DependencyNode node) {
    if (node.attached || _disposed) return;
    if (!_live) _activate();
    node.next = _dependencies;
    if (_dependencies != null) {
      _dependencies!.prev = node;
    }
    _dependencies = node;
  }

  @pragma('vm:prefer-inline')
  void _removeDependencyNode(_DependencyNode node) {
    if (!node.attached) return;
    final prev = node.prev;
    final next = node.next;

    if (prev != null) {
      prev.next = next;
    } else {
      _dependencies = next;
    }
    if (next != null) {
      next.prev = prev;
    }
    node.prev = null;
    node.next = null;
    if (!_live) _deactivate();
  }

  // Mark both sides of a diamond before delivering any user callbacks.
  @pragma('vm:prefer-inline')
  void _markDependents() {
    for (var node = _dependencies; node != null; node = node.next) {
      node.target._markDirty();
    }
  }

  /// Synchronous dispatch with a reentrancy guard.
  void _notifySubscribers() {
    final s = _status;
    if (s.hasFlag(_notifyingBit)) return;
    _status = s.setFlag(_notifyingBit);

    try {
      if (_usesSnapshots) return _notifySnapshot();
      _notifyNewestFirst();
      _markDependents();
    } finally {
      _status &= ~_notifyingBit;
      if (_status.hasFlag(_pruneBit)) _pruneListeners();
    }
  }

  // A listener registered by a callback belongs to the next snapshot.
  @pragma('vm:prefer-inline')
  void _notifySnapshot() {
    final list = _listenerList;
    final last = list?.newest;
    for (var node = list?.oldest; node != null; node = node.prev) {
      node.callback();
      if (identical(node, last) || _disposed) break;
    }
  }

  @pragma('vm:prefer-inline')
  void _notifyNewestFirst() {
    for (var node = _listeners; node != null; node = node.next) {
      if (!node.removed) node.callback();
    }
  }

  @override
  StreamSubscription<T> listen(
    void Function(T event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _ReactiveSubscription<T>(this, onData, onDone);

  @override
  bool get isBroadcast => true;

  @mustCallSuper
  void dispose() {
    if (_disposed) return;
    _status = _status.setFlag(_disposedBit);
    _closeListeners();
    var edge = _dependencies;
    while (edge != null) {
      final next = edge.next;
      edge.prev = null;
      edge.next = null;
      edge = next;
    }
    _dependencies = null;
    _trackingNode = null;
  }

  void _closeListeners() {
    // Pureflow finishes an active walk even after dispose. Snapshot dispatch
    // stops immediately. Both release the links in the dispatcher's finally.
    final notifying = _status.hasFlag(_notifyingBit);
    _listenerList?.count = 0;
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

/// A [_ReactiveSource] that itself depends on other sources (i.e. Computed).
///
/// Keeping [_sourceDeps] and [_markDirty] off the plain [_ReactiveSource] makes
/// mutable facts one field smaller.
sealed class _DependentSource<T> extends _FactSource<T> {
  _DependentSource._(
    super.label,
    super.description,
    super.redactFromTrace,
    super._equality,
  ) : super._();

  /// First input in this rule's singly linked dependency list.
  _DependencyNode? _sourceDeps;

  void _appendInput(_DependencyNode input) {
    final tail = _inputTail;
    if (tail == null) {
      _sourceDeps = input;
    } else {
      tail.nextSource = input;
    }
    _inputTail = input;
  }

  /// Marks this source as needing recomputation.
  void _markDirty();
}
