import 'package:evidence/src/next/fact.dart';
import 'package:evidence/src/next/scope.dart';

/// A conclusion that several independent grounds can support.
///
/// ```dart
/// final keepAwake = Claims.any(label: 'keepAwake');
///
/// training.prove(keepAwake, isTraining);
/// recording.prove(keepAwake, isRecording);
/// ```
final class Claims<T extends Object> {
  /// Creates a conclusion that is [empty] while it has no grounds.
  ///
  /// [combine] receives the present values, oldest ground first.
  Claims({
    required T empty,
    required T Function(Iterable<T> values) combine,
    String? label,
  }) {
    conclusion = DerivedFact(() {
      final values = [for (final ground in _grounds.value) ?ground.value];
      return values.isEmpty ? empty : combine(values);
    }, label: label);
  }

  /// Creates a conclusion that is `true` while any ground is.
  static Claims<bool> any({String? label}) => Claims(
    empty: false,
    combine: (values) => values.any((value) => value),
    label: label,
  );

  /// The combined value. Fails while one of the grounds does.
  late final Fact<T> conclusion;

  final _grounds = MutableFact<List<Fact<T?>>>(const [], label: 'grounds');
}

/// Support of conclusions for as long as the scope lives.
extension Proofs on Scope {
  /// Supports [claims] with [ground]. It contributes nothing while it is
  /// `null`.
  void prove<T extends Object>(Claims<T> claims, Fact<T?> ground) {
    if (isDisposed) return;
    // A listener of the conclusion may end this scope during the write.
    onDispose(() => claims._grounds.update((all) => [...all]..remove(ground)));
    claims._grounds.update((all) => [...all, ground]);
  }
}
