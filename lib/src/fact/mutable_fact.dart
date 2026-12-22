part of 'package:evidence/src/scope/scope.dart';

/// A fact whose value is set directly.
final class MutableFact<T> extends Fact<T> {
  MutableFact._(
    T initial, {
    required super.scope,
    required super.label,
    super.description,
    super.redactFromTrace,
    super.equality,
  }) : super._() {
    _value = initial;
    _register();
  }

  @override
  @pragma('vm:prefer-inline')
  T get value {
    final rule = _activeRule;
    if (rule != null) _trackRead(rule);
    return _value;
  }

  /// Publishes a change immediately or when the outermost batch completes.
  ///
  /// Does nothing after disposal. Throws a [StateError] inside a rule of the
  /// same scope tree.
  @pragma('vm:prefer-inline')
  set value(T newValue) {
    if (_status.hasFlag(_disposedBit)) return;

    _checkWrite();
    if (_same(_value, newValue)) return;

    final previous = _value;
    _storeValue(newValue);
    _record(previous, newValue);
    _publish(previous);
  }

  @pragma('vm:prefer-inline')
  void _publish(T previous) {
    if (_listeners == null && _firstDependent == null) return;
    if (_firstDependent == null && !_graph.batch.active) {
      return _notifyImmediately();
    }
    if (_hasListeners) _deferToBatch(previous);
    // Unlike a dirty rule, a source has already committed a change. Direct
    // consumers can recompute without comparing every input first.
    for (var edge = _firstDependent; edge != null; edge = edge.next) {
      edge.target._status |= _forceBit;
      edge.target._markDirty();
    }
    _graph.batch.flushIfReady();
  }

  @pragma('vm:prefer-inline')
  void _notifyImmediately() {
    final batch = _graph.batch;
    batch.active = true;
    _notifyListeners();
    batch.active = false;
    batch.flushIfReady();
  }

  /// Sets the value computed from the current one.
  @pragma('vm:prefer-inline')
  void update(T Function(T current) transform) {
    if (!_disposed) value = transform(_value);
  }
}
