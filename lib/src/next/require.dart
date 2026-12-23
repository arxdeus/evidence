import 'package:evidence/src/next/fact.dart';

/// Returns the value of [fact], or ends the current rule if it is `null`.
///
/// The rule then fails with a [MissingFactException], or has no value either if
/// it is [optional].
T require<T extends Object>(Fact<T?> fact) =>
    fact.value ?? (throw MissingFactException(fact.label));

/// Makes the result of [rule] `null` while a fact passed to [require] is.
///
/// ```dart
/// final profile = DerivedFact(optional(() => profiles[require(userId)]));
/// ```
T? Function() optional<T extends Object>(T? Function() rule) => () {
  try {
    return rule();
  } on MissingFactException {
    return null;
  }
};

/// A fact passed to [require] has no value.
final class MissingFactException implements Exception {
  /// Creates an exception for the fact named [label].
  const MissingFactException(this.label);

  /// The label of the missing fact.
  final String? label;

  @override
  String toString() => 'Missing required fact ${label ?? 'without a label'}';
}
