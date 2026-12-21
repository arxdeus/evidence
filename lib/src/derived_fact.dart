part of 'package:evidence/src/fact.dart';

/// Signals that [Fact.optional] is missing a required input.
final class MissingFactSignal implements Exception {
  /// Creates a signal with the diagnostic label of the first missing input.
  const MissingFactSignal(this.label);

  /// The label of the missing fact.
  final String label;

  @override
  String toString() => 'MissingFactSignal($label)';
}

/// Tracks dependencies and conditions for one evaluation. Do not reuse it.
final class FactReader {
  FactReader._(bool redact)
    : _explanation = !redact && Evidence.diagnostics.isFull
          ? _Explanation()
          : null;

  final _Explanation? _explanation;

  // Most rules are unary or binary. Keep these links in read order and
  // allocate an identity map only for additional distinct sources.
  ValueListenable<Object?>? _first;
  int _firstVersion = 0;
  ValueListenable<Object?>? _second;
  int _secondVersion = 0;
  Map<ValueListenable<Object?>, int>? _more;
  String? _missing;

  bool _contains(ValueListenable<Object?> source) =>
      identical(_first, source) ||
      identical(_second, source) ||
      (_more?.containsKey(source) ?? false);

  void _remember(ValueListenable<Object?> source, int version) {
    final first = _first;
    if (first == null) {
      _first = source;
      _firstVersion = version;
    } else if (identical(first, source)) {
      return;
    } else if (_second == null || identical(_second, source)) {
      _second = source;
      _secondVersion = version;
    } else {
      (_more ??= Map.identity())[source] = version;
    }
  }

  void _track(Fact<Object?> source) {
    if (_explanation != null && !_contains(source)) {
      _describe(source._value, source.node, null);
    }
    _remember(source, source._revision);
  }

  void _describe(Object? value, FactNode? node, String? label) {
    (_explanation!.refs ??= []).add(_reference(value, node, label));
  }

  FactDependencyRef _reference(Object? value, FactNode? node, String? label) =>
      FactDependencyRef(
        label: label ?? node?.label ?? 'external',
        description: node?.description,
        node: node,
        valueDescription: _describeInput(value, node),
        isPresent: _present(value),
      );

  String _describeInput(Object? value, FactNode? node) {
    if (node?.redactFromTrace == true) return '<redacted>';
    if (value == null) return 'absent';
    return untracked(() => describeValue(value));
  }

  /// Tracks an external [ValueListenable] as a dependency.
  /// For facts, reading `.value` is enough.
  T watch<T>(ValueListenable<T> source, {String? label}) {
    if (!identical(_reader, this)) throw StateError('Inactive FactReader');
    if (source case final Fact<T> fact) {
      if (_explanation == null || label == null) return fact.value;
      fact._refresh();
      if (!_contains(source)) _describe(fact._value, fact.node, label);
      _remember(source, fact._revision);
      return fact._value;
    }
    final value = untracked(() => source.value);
    if (_explanation != null && !_contains(source)) {
      _describe(value, FactNode.of(source), label ?? '$T');
    }
    _remember(source, -1);
    return value;
  }

  /// Stops an optional rule if the input has no value.
  T require<T extends Object>(ValueListenable<T?> source, {String? label}) {
    final value = watch(source, label: label);
    if (value != null) return value;
    if (label != null) throw MissingFactSignal(label);
    final missing = switch (source) {
      Fact<Object?> fact => fact.label,
      _ => '$T',
    };
    throw MissingFactSignal(missing);
  }

  /// Returns [condition] and records the reason only for the inspector.
  bool check(String name, bool condition, {String? detail}) {
    if (_explanation == null) return condition;
    (_explanation.checks ??= []).add(
      EvidenceCondition(name: name, isSatisfied: condition, detail: detail),
    );
    return condition;
  }
}

// Only full, unredacted evaluations need explanation storage.
final class _Explanation {
  List<FactDependencyRef>? refs;
  List<EvidenceCondition>? checks;
}

/// A lazy rule with dynamic dependencies and a cached result.
/// Without listeners, it checks input versions on read instead of subscribing
/// to inputs. It reads unversioned external listenables again on each pass.
sealed class _Rule<T> extends Fact<T> implements _Target {
  _Rule._(
    super.label,
    super.description,
    super.redactFromTrace,
    super._equality,
  ) : super._() {
    _state = _state.withFlags(_FactState.dirty | _FactState.force);
  }

  FactReader? _last;
  int _checkedIn = -1;
  T _evaluate(FactReader reader);

  bool get _dirty => _state.has(_FactState.dirty);
  @override
  bool get _initialized => _revision != 0;
  @override
  bool get _live => _state.has(_FactState.keepAlive) || hasListeners;
  @override
  List<FactDependencyRef> get _dependencies =>
      _last?._explanation?.refs ?? const [];
  @override
  List<EvidenceCondition> get _conditions =>
      _last?._explanation?.checks ?? const [];
  @override
  String? get _missingLabel => _last?._missing;

  @override
  void keepAlive() {
    if (_disposed || _state.has(_FactState.keepAlive)) return;
    if (!_live) _activate();
    _state = _state.withFlags(_FactState.keepAlive);
  }

  @override
  void _activate() {
    _refresh();
    _sync(null, _last);
  }

  @override
  void _deactivate() {
    _sync(_last, null);
    _last = null;
    _state = _state.withFlags(_FactState.dirty | _FactState.force);
  }

  void _externalChanged() {
    _state = _state.withFlags(_FactState.force);
    _invalidate();
    _flush();
  }

  @override
  void _invalidate() {
    if (_disposed || _state.has(_FactState.dirty | _FactState.queued)) return;
    _state = _state.withFlags(_FactState.dirty);
    if (_live && !_state.has(_FactState.queued)) {
      _state = _state.withFlags(_FactState.queued);
      _invalid.addLast(this);
    }
    _dependents?._invalidate();
  }

  bool _inputsChanged() {
    final last = _last;
    if (_state.has(_FactState.force) || last == null) return true;
    if (_inputChanged(last._first, last._firstVersion) ||
        _inputChanged(last._second, last._secondVersion)) {
      return true;
    }
    final more = last._more;
    if (more == null) return false;
    for (final source in more.keys) {
      if (_inputChanged(source, more[source]!)) return true;
    }
    return false;
  }

  bool _inputChanged(ValueListenable<Object?>? source, int version) {
    if (source is Fact<Object?>) {
      source._refresh();
      return source._revision != version;
    }
    return source != null && !_live;
  }

  @override
  void _refresh() {
    if (_disposed) {
      if (!_initialized) throw StateError('Disposed fact: $label');
      return;
    }
    if (!_dirty && _live) return;
    if (_state.has(_FactState.evaluating)) throw CyclicDerivationError(label);
    final startWalk = !_walking && !_live;
    if (startWalk) {
      _walking = true;
      _walk++;
    } else if (_walking && !_dirty && _checkedIn == _walk) {
      return;
    }
    _state = _state.withFlags(_FactState.evaluating);
    final previous = _reader;
    try {
      if (_inputsChanged()) _recompute(previous);
      _state = _state.without(_FactState.dirty | _FactState.force);
      if (_walking) _checkedIn = _walk;
    } finally {
      if (startWalk) _walking = false;
      _reader = previous;
      _state = _state.without(_FactState.evaluating);
    }
  }

  void _recompute(FactReader? previous) {
    final next = _reader = FactReader._(redactFromTrace);
    final result = _evaluate(next);
    _reader = previous;
    if (_live) _sync(_last, next);
    _last = next;
    if (!_initialized) {
      _value = result;
      _revision = 1;
    } else {
      _accept(result);
    }
  }

  void _sync(FactReader? before, FactReader? after) {
    if (before?._more == null &&
        after?._more == null &&
        identical(before?._first, after?._first) &&
        identical(before?._second, after?._second)) {
      return;
    }
    if (before != null) _syncInputs(before, after, attach: false);
    if (after != null) _syncInputs(after, before, attach: true);
  }

  void _syncInputs(
    FactReader inputs,
    FactReader? other, {
    required bool attach,
  }) {
    final first = inputs._first;
    if (first == null) return;
    if (other == null || !other._contains(first)) _link(first, attach);
    final second = inputs._second;
    if (second == null) return;
    if (other == null || !other._contains(second)) _link(second, attach);
    final more = inputs._more;
    if (more == null) return;
    for (final source in more.keys) {
      if (other == null || !other._contains(source)) _link(source, attach);
    }
  }

  void _link(ValueListenable<Object?> source, bool attach) {
    if (source is Fact<Object?>) {
      if (attach) return source._attach(this);
      return source._detach(this);
    }
    if (attach) {
      source.addListener(_externalChanged);
    } else {
      source.removeListener(_externalChanged);
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    if (_live) _deactivate();
    _last = null;
    _state = _state.without(_FactState.keepAlive);
    super.dispose();
  }
}

/// A computed fact that cannot be assigned directly.
final class DerivedFact<T> extends _Rule<T> {
  // Keep the original callback rather than a closure adapting it to a reader.
  DerivedFact._plain(
    T Function() compute,
    super.label,
    super.description,
    super.redactFromTrace,
    super._equality,
  ) : _plain = compute,
      _compute = null,
      _missing = null,
      super._() {
    _initDiagnostics();
  }

  DerivedFact._(
    T Function(FactReader) compute,
    super.label,
    super.description,
    super.redactFromTrace,
    super._equality, {
    T Function()? missing,
    bool register = true,
  }) : _plain = null,
       _compute = compute,
       _missing = missing,
       super._() {
    if (!register) _state = _state.withFlags(_FactState.unregistered);
    _initDiagnostics();
  }

  final T Function()? _plain;
  final T Function(FactReader)? _compute;
  final T Function()? _missing;
  @override
  bool get isDerived => true;

  @override
  T _evaluate(FactReader reader) {
    if (_plain != null) return _plain();
    try {
      return _compute!(reader);
    } on MissingFactSignal catch (signal) {
      final fallback = _missing;
      if (fallback == null) rethrow;
      reader._missing = signal.label;
      return fallback();
    }
  }
}
