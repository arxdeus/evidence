part of 'package:evidence/src/scope/scope.dart';

/// Facts share their root's graph and are released with their own scope.
/// Reading a fact from another branch does not transfer ownership.
extension ScopeFacts on Scope {
  /// Creates a fact with a value that is set directly.
  ///
  /// Listeners run in registration order, once all rules are up to date. A
  /// batch publishes only its final change.
  MutableFact<T> source<T>(
    T initial, {
    String label = 'source',
    String? description,
    bool Function(T, T)? equality,
    bool redactFromTrace = false,
  }) => MutableFact<T>._(
    initial,
    scope: this,
    label: label,
    description: description,
    equality: equality,
    redactFromTrace: redactFromTrace,
  );

  /// Creates an optional source whose initial value is `null`.
  MutableFact<T?> absent<T extends Object>({
    String label = 'absent',
    String? description,
    bool Function(T?, T?)? equality,
    bool redactFromTrace = false,
  }) => source<T?>(
    null,
    label: label,
    description: description,
    equality: equality,
    redactFromTrace: redactFromTrace,
  );

  /// Creates a rule that is evaluated on demand and tracks what it reads.
  ///
  /// Use [require] for inputs that must have a value and [check] to name a
  /// condition for the inspector:
  ///
  /// ```dart
  /// final canSync = scope.derived(
  ///   () => check('online', online.value) && require(session).isValid,
  /// );
  /// ```
  ///
  /// If [compute] throws, so does every read of this fact. While the rule has
  /// listeners, the error is also reported, and [compute] runs again only when
  /// an input changes. Listeners are called once the rule recovers.
  DerivedFact<T> derived<T>(
    T Function() compute, {
    String label = 'derived',
    String? description,
    bool Function(T, T)? equality,
    bool redactFromTrace = false,
  }) => DerivedFact<T>._(
    compute,
    scope: this,
    label: label,
    description: description,
    equality: equality,
    redactFromTrace: redactFromTrace,
  );

  /// Creates a fact that follows [source], a listenable from outside this tree.
  ///
  /// Listens to [source] only while something depends on the fact. A fact of
  /// this tree is returned as it is. Call this once and keep the result: each
  /// call creates a new fact.
  Fact<T> watch<T>(
    ValueListenable<T> source, {
    String label = 'external',
    String? description,
    bool Function(T, T)? equality,
    bool redactFromTrace = false,
  }) {
    if (source case final Fact<T> fact when identical(fact._graph, _graph)) {
      return fact;
    }
    return _ExternalFact<T>(
      source,
      scope: this,
      label: label,
      description: description,
      equality: equality,
      redactFromTrace: redactFromTrace,
    );
  }

  /// Combines active grounds or returns [empty] if none are active.
  CompositeFact<T> compose<T>({
    required T empty,
    required T Function(Iterable<T> values) combine,
    String label = 'composite',
    String? description,
    bool Function(T, T)? equality,
    bool redactFromTrace = false,
  }) => CompositeFact<T>._(
    empty,
    combine,
    scope: this,
    label: label,
    description: description,
    redactFromTrace: redactFromTrace,
    equality: equality,
  );

  /// Creates a fact that is `true` while any ground contributes `true`.
  CompositeFact<bool> any({
    String label = 'any',
    String? description,
    bool redactFromTrace = false,
  }) => compose<bool>(
    empty: false,
    combine: (values) => values.any((v) => v),
    label: label,
    description: description,
    redactFromTrace: redactFromTrace,
  );

  /// Supports [fact] with [value] until this scope is disposed.
  void prove<T>(
    CompositeFact<T> fact,
    T value, {
    String? reason,
    String? description,
  }) {
    if (!_canSupport(fact)) return;
    _support(fact, _Ground<T>(reason ?? label, description, value), 'prove');
  }

  /// Supports [fact] with the result of a rule until this scope is disposed.
  ///
  /// The rule contributes nothing while it returns `null` or a fact passed to
  /// [require] is missing.
  void proveBy<T>(
    CompositeFact<T> fact,
    T? Function() compute, {
    String? reason,
    String? description,
  }) {
    if (!_canSupport(fact)) return;
    final ground = fact._ruleGround(compute, reason ?? label, description);
    _support(fact, ground, 'proveBy');
  }

  bool _canSupport(CompositeFact<Object?> fact) {
    if (!isActive) return false;
    _checkOwner(fact.scope);
    fact._checkWrite();
    return !fact.isDisposed;
  }

  void _support<T>(CompositeFact<T> fact, _Ground<T> ground, String kind) {
    fact._add(ground);
    attach(
      () => fact._remove(ground),
      describe: () => ScopeBinding(
        kind,
        label: ground.reason,
        description: ground.description,
        target: fact,
        isActive: ground.active,
        detail: ground.describe(redacted: fact._redacted),
      ),
    );
  }
}
