part of 'package:evidence/src/scope/scope.dart';

/// A fact computed from other facts.
///
/// A rule stays detached until it has a subscriber: it remembers its inputs
/// and compares what it observed on the next read, but the inputs hold no
/// reference back to it.
///
/// A failed evaluation is an outcome like any other. Reads throw the error,
/// dependents are invalidated, and the next change of an input tries again. A
/// live rule also reports the error, because nobody may be reading it.
sealed class _Rule<T> extends Fact<T> {
  _Rule._({
    required super.scope,
    required super.label,
    super.description,
    super.redactFromTrace,
    super.equality,
  }) : super._() {
    _status |= _dirtyBit | _forceBit;
  }

  /// The first input, in read order.
  _Dependency? _firstInput;

  /// What the last evaluation left behind besides a value, if anything.
  _Notes? _notes;

  /// Links the detached rules already validated during the current read.
  _Rule<Object?>? _previousVisit;

  T _evaluate();

  @override
  bool get _initialized => _status.hasFlag(_hasValueBit);
  @override
  bool get _live => _status.hasFlag(_keepAliveBit) || hasListeners;

  @override
  bool get _isCurrent => _live;
  @override
  _Failure? get _failure => _notes?.failure;
  @override
  String? get _missing => _notes?.missing;
  @override
  List<InputSnapshot> get _inputs => _notes?.inputs ?? const [];
  @override
  List<CheckSnapshot> get _checks => _notes?.checks ?? const [];

  @override
  @pragma('vm:prefer-inline')
  T get value {
    final status = _status;
    if (status.hasFlag(_unsettledBits) || !_live) return _readUnsettled();
    final rule = _activeRule;
    if (rule != null) _trackRead(rule);
    return _value;
  }

  static const _unsettledBits =
      _dirtyBit | _runningBit | _disposedBit | _failedBit;

  @pragma('vm:never-inline')
  T _readUnsettled() {
    _refresh();
    final rule = _activeRule;
    // Track a failed read too, so that the reader recovers with this rule.
    if (rule != null && !_disposed) _trackRead(rule);
    if (_failure case _Failure(:final error, :final stack)) {
      Error.throwWithStackTrace(error, stack);
    }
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
    for (var edge = _firstInput; edge != null; edge = edge.nextInput) {
      edge.source._attachDependent(edge);
    }
    _reportFailure();
  }

  @override
  void _deactivate() {
    _detachInputs();
    _notes = null;
    _status = (_status | _dirtyBit | _forceBit) & ~_failedBit;
  }

  @pragma('vm:prefer-inline')
  void _reportFailure() {
    if (_status.hasFlag(_failedBit)) _reportOwn(_failure!);
  }

  // Inputs of a live rule are live too, so they report their own failures.
  @pragma('vm:never-inline')
  void _reportOwn(_Failure failure) {
    if (failure.isReported) return;
    failure.isReported = true;
    untracked(() => _report(failure.error, failure.stack));
  }

  /// Recomputes this rule even if none of its inputs changed.
  void _invalidate() {
    _status |= _forceBit;
    _markDirty();
    _graph.batch.flushIfReady();
  }

  /// Schedules validation of this rule and everything that depends on it.
  @pragma('vm:prefer-inline')
  void _markDirty() {
    final status = _status;
    if (status.hasFlag(_disposedBit) ||
        (status & (_dirtyBit | _queuedBit)) == (_dirtyBit | _queuedBit)) {
      return;
    }
    _status = status | _dirtyBit;
    if (_live && !status.hasFlag(_queuedBit)) {
      _status |= _queuedBit;
      _graph.batch.queueRule(this);
    }
    _markDependents();
  }

  @pragma('vm:prefer-inline')
  bool _inputsChanged() {
    for (var node = _firstInput; node != null; node = node.nextInput) {
      final source = node.source;
      if (source case _Rule<Object?>()) source._refresh();
      if (!identical(source._observation, node.observed)) return true;
    }
    return false;
  }

  @override
  @pragma('vm:never-inline')
  void _refresh() {
    final status = _status;
    if (status.hasFlag(_disposedBit)) {
      if (!_initialized) throw StateError('Disposed fact: $label');
      return;
    }
    if (status.hasFlag(_runningBit)) throw CyclicDerivationError(label);

    final live = _live;
    final validated = live || _previousVisit != null;
    if (validated && !status.hasFlag(_dirtyBit)) return;
    if (live) return _evaluateIfNeeded();
    _refreshDetached();
  }

  // Several paths can lead to the same detached rule. The outermost read
  // starts a walk, so that each rule is validated once.
  void _refreshDetached() {
    final graph = _graph;
    if (graph.walking) {
      _evaluateIfNeeded();
      graph.visit(this);
      return;
    }
    graph.walking = true;
    try {
      _evaluateIfNeeded();
    } finally {
      graph.endWalk();
    }
  }

  @pragma('vm:prefer-inline')
  void _evaluateIfNeeded() {
    _status |= _runningBit;
    try {
      if (_status.hasFlag(_forceBit) || _inputsChanged()) _recompute();
      _markValid();
    } on Object catch (error, stack) {
      _fail(error, stack);
    }
  }

  @pragma('vm:prefer-inline')
  void _markValid() =>
      _status &= ~(_dirtyBit | _forceBit | _runningBit | _failedBit);

  // The rule stays forced: an evaluation that failed has no value to keep.
  void _fail(Object error, StackTrace stack) {
    (_notes ??= _Notes()).failure = _Failure(
      error,
      stack,
      isReported: _comesFromInput(error),
    );
    _status = (_status | _failedBit | _forceBit) & ~(_dirtyBit | _runningBit);
  }

  bool _comesFromInput(Object error) {
    for (var edge = _firstInput; edge != null; edge = edge.nextInput) {
      if (identical(edge.source._failure?.error, error)) return true;
    }
    return false;
  }

  @pragma('vm:prefer-inline')
  T _computeValue() => _evaluateTracked(
    _graph.diagnostics.isFull && !_redacted ? _Notes() : null,
    parent: _activeRule,
    parentNotes: _activeNotes,
    parentInput: _lastInput,
  );

  // The caller's cursor lives on the call stack, not in a heap object.
  @pragma('vm:prefer-inline')
  T _evaluateTracked(
    _Notes? notes, {
    required _Rule<Object?>? parent,
    required _Notes? parentNotes,
    required _Dependency? parentInput,
  }) {
    _lastInput = null;
    // Explanations use the index to list each input once.
    if (notes != null) _indexInputs(null);
    _activeRule = this;
    _activeNotes = notes;
    try {
      return _evaluate();
    } finally {
      final written = _activeNotes;
      if (written != null || _notes != null) _notes = written;
      _activeNotes = parentNotes;
      _activeRule = parent;
      final last = _lastInput;
      _lastInput = parentInput;
      _finishTracking(last);
    }
  }

  void _recompute() => _commit(_computeValue());

  void _commit(T newValue) {
    if (_status.hasFlag(_failedBit)) return _commitRecovery(newValue);
    if (_initialized) {
      final previous = _value;
      if (_same(previous, newValue)) return;
      if (_hasListeners) _deferToBatch(previous);
      if (_live) _record(previous, newValue);
    }
    _status |= _hasValueBit;
    _storeValue(newValue);
  }

  // Listeners may have seen the error, so they hear even of an equal value.
  @pragma('vm:never-inline')
  void _commitRecovery(T newValue) {
    if (_hasListeners) _deferRecovery();
    if (_live && _initialized && !_same(_value, newValue)) {
      _record(_value, newValue);
    }
    _status |= _hasValueBit;
    _storeValue(newValue);
  }

  void _deferRecovery() {
    final list = _listenerList!;
    final isFirst = list.publication == _Publication.none;
    _deferToBatch(null);
    if (isFirst) list.publication = _Publication.recovered;
  }

  @override
  void dispose() {
    if (_disposed) return;
    _detachInputs();
    _notes = null;
    _status &= ~(_keepAliveBit | _failedBit);
    super.dispose();
  }
}

/// What an evaluation left behind besides a value.
///
/// Allocated for a failure, a missing input or full diagnostics.
final class _Notes {
  final inputs = <InputSnapshot>[];
  final checks = <CheckSnapshot>[];
  String? missing;
  _Failure? failure;
}

/// Why an evaluation has no value.
final class _Failure {
  _Failure(this.error, this.stack, {required this.isReported});

  final Object error;
  final StackTrace stack;

  /// Whether the error needs no report, here or because an input caused it.
  bool isReported;
}

/// A cyclic dependency between derived facts.
final class CyclicDerivationError extends StateError {
  /// Creates an error for the rule named [label].
  CyclicDerivationError(String label)
    : super('Cyclic derivation detected while evaluating "$label"');
}
