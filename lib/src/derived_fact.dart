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
  FactReader._(bool redact) : _explain = !redact && Evidence.diagnostics.isFull;

  final bool _explain;
  // Avoid allocating a hash table for a single input.
  ValueListenable<Object?>? _first;
  int _version = 0;
  Map<ValueListenable<Object?>, int>? _many;
  List<FactDependencyRef>? _refs;
  List<EvidenceCondition>? _checks;
  String? _missing;

  bool _contains(ValueListenable<Object?> source) =>
      identical(_first, source) || (_many?.containsKey(source) ?? false);

  void _remember(ValueListenable<Object?> source, int version) {
    final first = _first;
    if (first == null) {
      _first = source;
      _version = version;
    } else if (!identical(first, source)) {
      (_many ??= Map<ValueListenable<Object?>, int>.identity()
            ..[first] = _version)[source] =
          version;
    }
  }

  Iterable<ValueListenable<Object?>> get _sources =>
      _many?.keys ?? [if (_first case final first?) first];

  void _track(Fact<Object?> source) {
    if (_explain && !_contains(source)) {
      _describe(source._value, source.node, null);
    }
    _remember(source, source._revision);
  }

  void _describe(Object? value, FactNode? node, String? label) {
    (_refs ??= []).add(
      FactDependencyRef(
        label: label ?? node?.label ?? 'external',
        description: node?.description,
        node: node,
        valueDescription: node?.redactFromTrace == true
            ? '<redacted>'
            : value == null
            ? 'absent'
            : untracked(() => describeValue(value)),
        isPresent: _present(value),
      ),
    );
  }

  /// Tracks an external [ValueListenable] as a dependency.
  /// For facts, reading `.value` is enough.
  T watch<T>(ValueListenable<T> source, {String? label}) {
    if (!identical(_reader, this)) throw StateError('Inactive FactReader');
    if (source case Fact<T> fact) {
      if (!_explain || label == null) return fact.value;
      fact._refresh();
      if (!_contains(source)) {
        _describe(fact._value, fact.node, label);
      }
      _remember(source, fact._revision);
      return fact._value;
    }
    final value = untracked(() => source.value);
    if (_explain && !_contains(source)) {
      _describe(value, FactNode.of(source), label ?? '$T');
    }
    _remember(source, -1);
    return value;
  }

  /// Stops an optional rule if the input has no value.
  T require<T extends Object>(ValueListenable<T?> source, {String? label}) {
    final value = watch(source, label: label);
    if (value != null) return value;
    throw MissingFactSignal(
      label ??
          switch (source) {
            Fact<Object?> fact => fact.label,
            _ => '$T',
          },
    );
  }

  /// Returns [condition] and records the reason only for the inspector.
  bool check(String name, bool condition, {String? detail}) {
    if (_explain) {
      (_checks ??= []).add(
        EvidenceCondition(name: name, isSatisfied: condition, detail: detail),
      );
    }
    return condition;
  }
}

/// A lazy rule with dynamic dependencies and a cached result.
/// Without listeners, it checks input versions on read instead of subscribing
/// to inputs. It reads unversioned external listenables again on each pass.
sealed class _Rule<T> extends Fact<T> {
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
  bool get _dirty => _state.has(_FactState.dirty);
  @override
  bool get _initialized => _revision != 0;
  @override
  bool get _live => _state.has(_FactState.keepAlive) || hasListeners;
  @override
  List<FactDependencyRef> get _dependencies => _last?._refs ?? const [];
  @override
  List<EvidenceCondition> get _conditions => _last?._checks ?? const [];
  @override
  String? get _missingLabel => _last?._missing;

  T _evaluate(FactReader reader);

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

  void _invalidate() {
    if (_disposed || _state.has(_FactState.dirty | _FactState.queued)) return;
    _state = _state.withFlags(_FactState.dirty);
    if (_live && !_state.has(_FactState.queued)) {
      _state = _state.withFlags(_FactState.queued);
      _invalid.addLast(this);
    }
    final targets = _dependents;
    if (targets != null) {
      for (final other in targets) {
        other._invalidate();
      }
    }
  }

  bool _inputsChanged() {
    final last = _last;
    if (_state.has(_FactState.force) || last == null) return true;
    final inputs = last._many;
    if (inputs == null) {
      if (last._first case Fact<Object?> fact) {
        fact._refresh();
        return fact._revision != last._version;
      }
      return last._first != null && !_live;
    }
    for (final source in inputs.keys) {
      if (source case Fact<Object?> fact) {
        fact._refresh();
        if (fact._revision != inputs[source]) return true;
      } else if (!_live) {
        return true;
      }
    }
    return false;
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
      if (_inputsChanged()) {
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
      _state = _state.without(_FactState.dirty | _FactState.force);
      if (_walking) _checkedIn = _walk;
    } finally {
      if (startWalk) _walking = false;
      _reader = previous;
      _state = _state.without(_FactState.evaluating);
    }
  }

  void _sync(FactReader? before, FactReader? after) {
    if (before?._many == null &&
        after?._many == null &&
        identical(before?._first, after?._first))
      return;
    if (before != null) {
      for (final source in before._sources) {
        if (after?._contains(source) ?? false) continue;
        if (source case Fact<Object?> fact) {
          fact._detach(this);
        } else {
          source.removeListener(_externalChanged);
        }
      }
    }
    if (after != null) {
      for (final source in after._sources) {
        if (before?._contains(source) ?? false) continue;
        if (source case Fact<Object?> fact) {
          fact._attach(this);
        } else {
          source.addListener(_externalChanged);
        }
      }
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
  DerivedFact._(
    this._compute,
    super.label,
    super.description,
    super.redactFromTrace,
    super._equality, {
    T Function()? missing,
    bool register = true,
  }) : _missing = missing,
       super._() {
    if (!register) _state = _state.withFlags(_FactState.unregistered);
    _initDiagnostics();
  }

  final T Function(FactReader) _compute;
  final T Function()? _missing;
  @override
  bool get isDerived => true;

  @override
  T _evaluate(FactReader reader) {
    try {
      return _compute(reader);
    } on MissingFactSignal catch (signal) {
      final fallback = _missing;
      if (fallback == null) rethrow;
      reader._missing = signal.label;
      return fallback();
    }
  }
}
