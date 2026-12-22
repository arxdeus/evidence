part of 'package:evidence/src/scope/scope.dart';

/// One contribution to a [CompositeFact]: a fixed value or a private rule.
final class _Ground<T> {
  _Ground(this.reason, this.description, this.value, [this.rule]);

  final String reason;
  final String? description;
  final DerivedFact<T?>? rule;
  T value;
  bool included = true;
  bool get active => included && _present(value);

  void refresh(T empty) {
    final rule = this.rule;
    if (rule == null) return;
    final result = rule.value;
    included = result != null;
    value = result ?? empty;
  }

  String describe({required bool redacted}) =>
      describeValue(included ? value : null, redacted: redacted);

  GroundSnapshot snapshot({required bool redacted}) => GroundSnapshot(
    label: reason,
    description: description,
    value: describe(redacted: redacted),
    isActive: active,
    isRule: rule != null,
  );
}

/// A value built from independent grounds.
///
/// Scopes contribute with `prove` and `proveBy` and withdraw their grounds when
/// they are disposed. The fact fails while one of its rules does.
final class CompositeFact<T> extends _Rule<T> {
  CompositeFact._(
    this._empty,
    this._combine, {
    required super.scope,
    required super.label,
    super.description,
    super.redactFromTrace,
    super.equality,
  }) : super._() {
    _register();
    keepAlive();
  }

  final T _empty;
  final T Function(Iterable<T>) _combine;
  final _items = <_Ground<T>>[];

  @override
  String get _kind => 'composite';

  _Ground<T> _ruleGround(
    T? Function() compute,
    String reason,
    String? description,
  ) => _Ground<T>(
    reason,
    description,
    _empty,
    DerivedFact<T?>._(
      compute,
      scope: scope,
      label: '$label.$reason',
      description: description,
      redactFromTrace: _redacted,
      isPrivate: true,
    ),
  );

  void _add(_Ground<T> ground) {
    _items.add(ground);
    _invalidate();
  }

  void _remove(_Ground<T> ground) {
    if (_disposed) return;
    _checkWrite();
    if (!_items.remove(ground)) return;
    _invalidate();
    ground.rule?.dispose();
  }

  @override
  T _evaluate() {
    if (_items.isEmpty) return _empty;
    final values = <T>[];
    for (final ground in _items) {
      ground.refresh(_empty);
      if (ground.included) values.add(ground.value);
    }
    return values.isEmpty ? _empty : _combine(values);
  }

  /// The reasons of the grounds that contribute a present value.
  List<String> get activeHolders {
    _refresh();
    return [
      for (final item in _items)
        if (item.active) item.reason,
    ];
  }

  @override
  List<InputSnapshot> get _inputs => [
    for (final item in _items) ...?item.rule?._inputs,
  ];

  @override
  List<CheckSnapshot> get _checks => [
    for (final item in _items) ...?item.rule?._checks,
  ];

  @override
  List<GroundSnapshot> get _grounds => [
    for (final item in _items) item.snapshot(redacted: _redacted),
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
