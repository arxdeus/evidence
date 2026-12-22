part of 'package:evidence/src/fact.dart';

/// A lazy pureflow computation. Detached reads validate the forward links
/// by revision, without giving upstream sources a strong reference back.
sealed class _Rule<T> extends _DependentSource<T> {
  _Rule._(
    super.label,
    super.description,
    super.redactFromTrace,
    super._equality,
  ) : super._() {
    _status |= _dirtyBit | _forceBit;
  }

  FactReader? _last;
  int _checkedIn = -1;
  bool get _needsReader => false;
  T _evaluate(FactReader? reader);

  @override
  FlowKind get _kind => FlowKind.computed;
  @override
  bool get _usesSnapshots => true;
  @override
  bool get _initialized => _status.hasFlag(_hasValueBit);
  @override
  bool get _live => _status.hasFlag(_keepAliveBit) || hasListeners;

  @override
  List<FactDependencyRef> get _inputRefs =>
      _last?._explanation?.refs ?? const [];
  @override
  List<EvidenceCondition> get _conditions =>
      _last?._explanation?.checks ?? const [];
  @override
  String? get _missingLabel => _last?._missing;

  @override
  @pragma('vm:prefer-inline')
  T get value {
    final s = _status;
    if ((s & (_dirtyBit | _runningBit | _disposedBit)) != 0 || !_live) {
      _refresh();
    }
    final targetView = _currentView;
    if (targetView != null && !_disposed) _trackRead(targetView);
    return _value;
  }

  @override
  void keepAlive() {
    if (_status.hasFlag(_disposedBit | _keepAliveBit)) return;
    if (!_live) _activate();
    _status |= _keepAliveBit;
  }

  @override
  void _activate() {
    _refresh();
    for (var edge = _sourceDeps; edge != null; edge = edge.nextSource) {
      edge.source._addDependencyNode(edge);
    }
    _syncExternal(null, _last?._external);
  }

  @override
  void _deactivate() {
    _syncExternal(_last?._external, null);
    _detachInputs();
    _last = null;
    _status |= _dirtyBit | _forceBit;
  }

  void _externalChanged() {
    _status |= _forceBit;
    _markDirty();
    _flushIfReady();
  }

  void _syncExternal(
    Set<ValueListenable<Object?>>? before,
    Set<ValueListenable<Object?>>? after,
  ) {
    if (identical(before, after)) return;
    if (before != null) _removeStaleInputs(before, after);
    if (after == null) return;
    for (final input in after) {
      if (before?.contains(input) == true) continue;
      input.addListener(_externalChanged);
    }
  }

  void _removeStaleInputs(
    Set<ValueListenable<Object?>> before,
    Set<ValueListenable<Object?>>? after,
  ) {
    for (final input in before) {
      if (after?.contains(input) == true) continue;
      input.removeListener(_externalChanged);
    }
  }

  @override
  @pragma('vm:prefer-inline')
  void _markDirty() {
    final s = _status;
    if (s.hasFlag(_disposedBit) ||
        (s & (_dirtyBit | _queuedBit)) == (_dirtyBit | _queuedBit)) {
      return;
    }
    _status = s.setFlag(_dirtyBit);
    if (_live && !s.hasFlag(_queuedBit)) {
      _status |= _queuedBit;
      _queueRule(this);
    }
    _markDependents();
  }

  @pragma('vm:prefer-inline')
  bool _inputsChanged() {
    if (_status.hasFlag(_forceBit)) return true;
    if (_last?._external != null && !_live) return true;
    for (var node = _sourceDeps; node != null; node = node.nextSource) {
      final source = node.source;
      source._refresh();
      if (source._revision != node.revision) return true;
    }
    return false;
  }

  @override
  @pragma('vm:never-inline')
  void _refresh() {
    final s = _status;
    if (s.hasFlag(_disposedBit)) {
      if (!_initialized) throw StateError('Disposed fact: $label');
      return;
    }
    if (s.hasFlag(_runningBit)) throw CyclicDerivationError(label);

    final dirty = s.hasFlag(_dirtyBit);
    final live = _live;
    if (!dirty && live) return;
    final startWalk = !_walking && !live;
    if (startWalk) {
      _walking = true;
      _walk++;
    } else if (_walking && !dirty && _checkedIn == _walk) {
      return;
    }
    _status = s.setFlag(_runningBit);
    try {
      if (_inputsChanged()) _recompute();
      _status &= ~(_dirtyBit | _forceBit);
      if (_walking) _checkedIn = _walk;
    } on Object {
      // Retry the computation even if all inputs still have the same version.
      _status |= _dirtyBit | _forceBit;
      rethrow;
    } finally {
      if (startWalk) _walking = false;
      _status &= ~_runningBit;
    }
  }

  // Both computed values and Evidence rules reuse the same input links.
  @pragma('vm:prefer-inline')
  T _computeValue() {
    final reader = _needsReader || Evidence.diagnostics.isFull
        ? FactReader._(redactFromTrace)
        : null;
    final newValue = _evaluateTracked(
      reader,
      parent: _currentView,
      parentReader: _reader,
      parentTail: _inputTail,
    );
    if (_last == null && reader == null) return newValue;
    if (_live) _syncExternal(_last?._external, reader?._external);
    _last = reader;
    return newValue;
  }

  // Keep the parent on the call stack, not in a heap object per evaluation.
  @pragma('vm:prefer-inline')
  T _evaluateTracked(
    FactReader? reader, {
    required _DependentSource<Object?>? parent,
    required FactReader? parentReader,
    required _DependencyNode? parentTail,
  }) {
    _inputTail = _prepareInputs();
    _currentView = this;
    _reader = reader;
    try {
      return _evaluate(reader);
    } finally {
      _reader = parentReader;
      _currentView = parent;
      _inputTail = parentTail;
      _pruneUnreadInputs();
    }
  }

  void _recompute() {
    final newValue = _computeValue();
    _commit(newValue);
  }

  bool _commit(T newValue) {
    final first = !_initialized;
    if (!first && _same(_value, newValue)) return false;
    _revision++;
    if (_usesSnapshots && !first && _listenerCount != 0) _deferToBatch(_value);
    final previous = first ? null : _value;
    _status |= _hasValueBit;
    _value = newValue;
    if (Pureflow.observer != null || _metadata.diagnostics != null) {
      _record(previous, newValue, first: first);
    }
    return true;
  }

  /// Index existing edges by source and return the last one for appends.
  _DependencyNode? _prepareInputs() {
    _DependencyNode? tail;
    for (var node = _sourceDeps; node != null; node = node.nextSource) {
      final source = node.source;
      node.rollback = source._trackingNode;
      source._trackingNode = node;
      node.markUnread();
      tail = node;
    }
    return tail;
  }

  /// Restore the outer rule's lookup and unlink inputs skipped this time.
  void _pruneUnreadInputs() {
    _DependencyNode? previous;
    for (var node = _sourceDeps; node != null; node = node.nextSource) {
      previous = _finishInput(node, previous);
    }
  }

  // Return the last retained input so the next removal can splice after it.
  @pragma('vm:prefer-inline')
  _DependencyNode? _finishInput(
    _DependencyNode node,
    _DependencyNode? previous,
  ) {
    final source = node.source;
    source._trackingNode = node.rollback;
    node.rollback = null;
    if (node.wasRead) return node;

    source._removeDependencyNode(node);
    if (previous == null) {
      _sourceDeps = node.nextSource;
    } else {
      previous.nextSource = node.nextSource;
    }
    return previous;
  }

  void _detachInputs() {
    for (var node = _sourceDeps; node != null; node = node.nextSource) {
      node.source._removeDependencyNode(node);
    }
    _sourceDeps = null;
  }

  @override
  void dispose() {
    if (_disposed) return;
    if (_live) _syncExternal(_last?._external, null);
    _detachInputs();
    _last = null;
    _status &= ~_keepAliveBit;
    super.dispose();
  }
}

// The original lazy pureflow contract: propagate a dirty signal immediately,
// but run the computation only when a consumer asks for its value.
final class _Computed<T> extends _Rule<T> implements Computed<T> {
  _Computed(this._compute, {bool Function(T, T)? equality, this.debugLabel})
    : super._(debugLabel ?? 'computed', null, false, equality) {
    _status = _dirtyBit;
    _initDiagnostics();
  }

  final T Function() _compute;
  @override
  final String? debugLabel;
  @override
  bool get isDerived => true;
  @override
  bool get _usesSnapshots => false;
  @override
  bool get _live => !_disposed;
  @override
  T _evaluate(FactReader? reader) => _compute();

  @override
  @pragma('vm:prefer-inline')
  void _markDirty() {
    final s = _status;
    if (s.hasFlag(_dirtyBit | _disposedBit)) return;
    _status = s.setFlag(_dirtyBit);
    if (_batchDepth > 0) {
      if (!s.hasFlag(_notifyingBit)) _enqueue();
      return;
    }
    if (hasListeners) _notifySubscribers();
  }

  @override
  @pragma('vm:never-inline')
  void _refresh() {
    final s = _status;
    if (s.hasFlag(_runningBit)) {
      throw StateError('Cycle detected in Computed computation');
    }
    if (!s.hasFlag(_dirtyBit)) return;
    if (s.hasFlag(_disposedBit)) {
      _value = untracked(_compute);
      _status = s.clearFlag(_dirtyBit).setFlag(_hasValueBit);
      return;
    }

    _status = s.setFlag(_runningBit);
    final T result;
    try {
      result = _computeValue();
    } finally {
      // On failure leave the dirty bit set so the next read retries.
      _status &= ~_runningBit;
    }
    _status &= ~_dirtyBit;
    final first = !_initialized;
    if (_commit(result)) _publishComputed(first: first);
  }

  void _publishComputed({required bool first}) {
    if (_batchDepth == 0) {
      if (hasListeners) _notifySubscribers();
      return;
    }
    // A flush has already published the invalidation, except on first read.
    if (_batchFlushing && !first) return;
    if (!_status.hasFlag(_notifyingBit)) _enqueue();
  }

  @override
  StreamSubscription<T> listen(
    void Function(T event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    if (_status.hasFlag(_dirtyBit)) _refresh();
    return _ReactiveSubscription<T>(this, onData, onDone);
  }

  @override
  String toString() {
    final tag = debugLabel == null ? '' : '[$debugLabel]';
    final state = switch (_status) {
      _ when _disposed => 'disposed',
      _ when _status.hasFlag(_dirtyBit) => 'dirty',
      _ => '$_value',
    };
    return 'Computed<$T>$tag($state)';
  }
}
