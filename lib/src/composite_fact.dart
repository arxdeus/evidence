part of 'package:evidence/src/fact.dart';

final class _Ground<T> {
  _Ground(this.reason, this.description, this.value, [this.rule]);
  final String reason;
  final String? description;
  final DerivedFact<T?>? rule;
  T value;
  bool included = true;
  bool get active => included && _present(value);

  void refresh(T empty) {
    final derivation = rule;
    if (derivation == null) return;
    final result = derivation.value;
    included = result != null;
    value = result ?? empty;
  }

  FactGroundMeta metadata(bool redactFromTrace) => FactGroundMeta(
    reason: reason,
    description: description,
    isActive: active,
    isDerivation: rule != null,
    valueDescription: describe(redactFromTrace),
    derivationNode: rule?.node,
  );

  String describe(bool redact) {
    if (redact) return '<redacted>';
    return included ? describeValue(value) : 'absent';
  }
}

/// A value built from independent grounds that can be withdrawn individually.
/// The composite and its rules share the same graph as [Fact.derived].
final class CompositeFact<T> extends _Rule<T> {
  CompositeFact._(
    this._empty,
    this._combine,
    super.label,
    super.description,
    super.redactFromTrace,
    super._equality,
  ) : super._() {
    _initDiagnostics();
    keepAlive();
  }

  final T _empty;
  final T Function(Iterable<T>) _combine;
  final _items = <_Ground<T>>[];

  @override
  bool get isComposite => true;

  /// Adds a contribution until the first call to the returned function.
  void Function() addProof(
    T value, {
    required String reason,
    String? description,
  }) => _add(_Ground<T>(reason, description, value));

  /// Adds a rule. A `null` result temporarily withdraws its contribution.
  void Function() addDerivation(
    T? Function(FactReader facts) compute, {
    required String reason,
    String? description,
  }) {
    if (_disposed) return () {};
    _checkWrite();
    final rule = DerivedFact<T?>._(
      compute,
      '$label.$reason',
      description,
      redactFromTrace,
      null,
      missing: () => null,
      register: false,
    );
    return _add(_Ground<T>(reason, description, _empty, rule));
  }

  void Function() _add(_Ground<T> ground) {
    if (_disposed) return () {};
    _checkWrite();
    _items.add(ground);
    try {
      _changed();
    } on Object {
      _items.remove(ground);
      ground.rule?.dispose();
      _state = _state.withFlags(_FactState.force | _FactState.dirty);
      rethrow;
    }
    return () => _remove(ground);
  }

  void _remove(_Ground<T> ground) {
    if (_disposed) return;
    _checkWrite();
    if (!_items.remove(ground)) return;
    try {
      _changed();
    } finally {
      ground.rule?.dispose();
    }
  }

  void _changed() {
    _state = _state.withFlags(_FactState.force);
    _invalidate();
    _flush();
  }

  @override
  T _evaluate(FactReader reader) {
    if (_items.isEmpty) return _empty;
    final values = <T>[];
    for (final ground in _items) {
      ground.refresh(_empty);
      if (ground.included) values.add(ground.value);
    }
    return values.isEmpty ? _empty : _combine(values);
  }

  @override
  List<String> get activeHolders {
    _refresh();
    final holders = <String>[];
    for (final item in _items) {
      if (item.active) holders.add(item.reason);
    }
    return holders;
  }

  @override
  List<FactDependencyRef> get _dependencies => [
    for (final item in _items) ...?item.rule?._dependencies,
  ];

  @override
  List<EvidenceCondition> get _conditions => [
    for (final item in _items) ...?item.rule?._conditions,
  ];

  @override
  List<FactGroundMeta> get _grounds => [
    for (final item in _items) item.metadata(redactFromTrace),
  ];

  @override
  void dispose() {
    if (_disposed) return;
    super.dispose();
    for (final ground in _items) {
      ground.rule?.dispose();
    }
    _items.clear();
  }
}
