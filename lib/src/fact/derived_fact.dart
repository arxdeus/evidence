part of 'package:evidence/src/scope/scope.dart';

/// Returns the value of [fact], or ends the current rule if it is `null`.
///
/// A rule with a nullable type then becomes `null` itself. Any other rule
/// fails with a [MissingFactException].
T require<T extends Object>(Fact<T?> fact) =>
    fact.value ?? (throw MissingFactException(fact.label));

/// Returns [condition] and records it under [name] for the inspector.
bool check(String name, bool condition, {String? detail}) {
  _activeNotes?.checks.add(
    CheckSnapshot(name, isSatisfied: condition, detail: detail),
  );
  return condition;
}

/// A fact passed to [require] has no value.
final class MissingFactException implements Exception {
  /// Creates an exception for the fact named [label].
  const MissingFactException(this.label);

  /// The label of the missing fact.
  final String label;

  @override
  String toString() => 'Missing required fact "$label"';
}

/// A computed fact that cannot be assigned directly.
final class DerivedFact<T> extends _Rule<T> {
  DerivedFact._(
    this._compute, {
    required super.scope,
    required super.label,
    super.description,
    super.redactFromTrace,
    super.equality,
    bool isPrivate = false,
  }) : super._() {
    if (isPrivate) _status |= _privateBit;
    _register();
  }

  final T Function() _compute;

  @override
  String get _kind => 'derived';

  @override
  T _evaluate() => _compute();

  @override
  void _fail(Object error, StackTrace stack) {
    if (error case MissingFactException(:final label)) {
      (_notes ??= _Notes()).missing = label;
      if (_becomeAbsent()) return;
    }
    super._fail(error, stack);
  }

  /// Settles on `null`, if [T] allows it, because a required input is missing.
  bool _becomeAbsent() {
    const Object? absent = null;
    if (absent case final T value) {
      try {
        _commit(value);
        _markValid();
        return true;
      } on Object catch (error, stack) {
        // A custom comparator failed.
        _report(error, stack);
      }
    }
    return false;
  }
}

/// Follows a [ValueListenable] from outside the graph.
///
/// Subscribes only while something depends on it. Until then every read asks
/// the source, because nobody reports its changes.
final class _ExternalFact<T> extends _Rule<T> {
  _ExternalFact(
    this._source, {
    required super.scope,
    required super.label,
    super.description,
    super.redactFromTrace,
    super.equality,
  }) : super._() {
    _register();
  }

  final ValueListenable<T> _source;

  @override
  String get _kind => 'external';

  // The source may be a fact of another tree, which a rule cannot track.
  @override
  T _evaluate() => untracked(() => _source.value);

  @override
  void _refresh() {
    if (!_live) _status |= _forceBit;
    super._refresh();
  }

  @override
  void _activate() {
    super._activate();
    _source.addListener(_invalidate);
  }

  @override
  void _deactivate() {
    super._deactivate();
    _source.removeListener(_invalidate);
  }

  @override
  void dispose() {
    if (_disposed) return;
    final wasLive = _live;
    super.dispose();
    if (wasLive) _source.removeListener(_invalidate);
  }
}
