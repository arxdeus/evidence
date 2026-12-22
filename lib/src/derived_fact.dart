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

  Set<ValueListenable<Object?>>? _external;
  String? _missing;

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
    if (source case final _FactSource<T> fact) {
      if (_explanation == null || label == null) return fact.value;
      fact._refresh();
      fact._trackRead(_currentView!, label);
      return fact._value;
    }
    final value = untracked(() => source.value);
    if ((_external ??= Set.identity()).add(source) && _explanation != null) {
      _describe(value, FactNode.of(source), label ?? '$T');
    }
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

/// A lazy pureflow computation. Dependencies stay connected from the first
/// read until [dispose]. Listeners signal invalidation, not just value changes.
/// Use [Fact.derived] for automatic detachment and change-only notifications.
abstract interface class Computed<T> implements Stream<T>, ValueListenable<T> {
  /// Computes a value and tracks reactive reads dynamically.
  factory Computed(
    T Function() compute, {
    bool Function(T, T)? equality,
    String? debugLabel,
  }) = _Computed<T>;

  /// The optional label supplied to the flow observer.
  String? get debugLabel;

  /// Detaches all input dependencies and subscribers.
  void dispose();
}

/// A computed fact that cannot be assigned directly.
final class DerivedFact<T> extends _Rule<T> implements Computed<T> {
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
    if (!register) _status |= _unregisteredBit;
    _initDiagnostics();
  }

  final T Function()? _plain;
  final T Function(FactReader)? _compute;
  final T Function()? _missing;
  @override
  bool get isDerived => true;

  @override
  bool get _needsReader => _plain == null;

  @override
  T _evaluate(FactReader? reader) {
    if (_plain != null) return _plain();
    try {
      return _compute!(reader!);
    } on MissingFactSignal catch (signal) {
      final fallback = _missing;
      if (fallback == null) rethrow;
      reader!._missing = signal.label;
      return fallback();
    }
  }
}
