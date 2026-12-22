part of 'package:evidence/src/fact.dart';

/// A mutable source with inline equality and direct dependency tracking.
final class MutableFact<T> extends _FactSource<T> {
  /// Creates a pureflow source. Newer listeners run first, followed by
  /// dependent computations. A batch postpones both until it ends.
  MutableFact(
    T initial, {
    String? debugLabel,
    String? label,
    String? description,
    bool redactFromTrace = false,
    bool Function(T, T)? equality,
  }) : super._(
         label,
         description,
         redactFromTrace,
         equality,
         debugLabel: debugLabel,
       ) {
    _value = initial;
    _initDiagnostics();
  }

  @override
  @pragma('vm:prefer-inline')
  T get value {
    final targetView = _currentView;
    if (targetView != null) {
      _trackRead(targetView);
    }
    return _value;
  }

  /// Publishes a change immediately or when the outermost batch completes.
  @pragma('vm:prefer-inline')
  set value(T newValue) {
    if (_status.hasFlag(_disposedBit)) return;

    _checkWrite();
    if (_same(_value, newValue)) return;

    final previous = _value;
    _value = newValue;
    _revision++;
    if (_metadata.diagnostics != null || Pureflow.observer != null) {
      _record(previous, newValue);
    }
    _publish(previous);
  }

  @pragma('vm:prefer-inline')
  void _publish(T previous) {
    if (_batchDepth > 0) {
      _enqueue();
      return;
    }
    if (_listeners == null && _dependencies == null) return;
    _notifySubscribers();
    // Let every computed branch propagate before publishing Evidence rules.
    _flushInvalidations();
  }

  /// Updates the source based on its current value.
  @pragma('vm:prefer-inline')
  void update(T Function(T current) transform) {
    if (!_disposed) value = transform(_value);
  }

  @override
  String toString() {
    final tag = debugLabel == null ? '' : '[$debugLabel]';
    final display = redactFromTrace ? '<redacted>' : _value;
    return 'MutableFact<$T>$tag($display)';
  }
}

// Only the publication policy differs from MutableFact. The value, graph,
// listener nodes, stream subscriptions and batch buffer are shared.
final class _SourceFact<T> extends MutableFact<T> {
  _SourceFact(
    super.initial, {
    super.label,
    super.description,
    super.redactFromTrace,
    super.equality,
  });

  @override
  bool get _usesSnapshots => true;

  @override
  @pragma('vm:prefer-inline')
  void _publish(T previous) {
    if (_listeners == null && _dependencies == null) return;
    if (_dependencies == null && _batchDepth == 0) {
      _notifyImmediately();
      return;
    }
    if (_listenerCount != 0) _deferToBatch(previous);
    _markDependents();
    _flushIfReady();
  }

  void _notifyImmediately() {
    _batchDepth++;
    try {
      _notifySubscribers();
    } finally {
      _batchDepth--;
      _flushIfReady();
    }
  }
}
