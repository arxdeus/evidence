part of 'fact.dart';

/// A fact passed to [require] has no value.
final class MissingFactException implements Exception {
  /// Creates an exception for the fact named [label].
  const MissingFactException(this.label);

  /// The label of the missing fact.
  final String? label;

  @override
  String toString() => 'Missing required fact ${label ?? 'without a label'}';
}

/// The error of a rule, which takes the place of its value.
final class FactFailure {
  FactFailure._(this.error, this.stack);

  /// What the rule has thrown.
  final Object error;

  /// Where it was thrown.
  final StackTrace stack;

  bool _isReported = false;

  void _report() {
    if (_isReported) return;
    _isReported = true;
    untracked(() => Zone.current.handleUncaughtError(error, stack));
  }

  @override
  String toString() => 'failed: $error';
}

/// A rule depends on its own result.
final class CyclicDerivationError extends StateError {
  /// Creates an error for the fact named [label].
  CyclicDerivationError(String? label)
    : super('Cyclic derivation of ${label ?? 'a fact'}');
}
