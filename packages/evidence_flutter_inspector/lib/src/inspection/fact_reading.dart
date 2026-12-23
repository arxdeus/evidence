import 'package:evidence/evidence.dart';
import 'package:evidence/inspector.dart';
// The packages are released together, and exporting the graph only for this one
// would widen the interface of evidence.
// ignore: implementation_imports
import 'package:evidence/src/fact/fact.dart'
    show FactFailure, FactGraph, FactNode;

/// What stands in the place of the value of a fact.
enum FactStatus {
  /// There is a value.
  present,

  /// The value is `null`.
  absent,

  /// The rule has thrown an error.
  failed,
}

/// The state of a fact at one moment, as text.
final class FactReading {
  /// Reads [fact] and computes it if necessary.
  factory FactReading(Inspector inspector, FactNode<Object?> fact) {
    final outcome = fact.outcome;
    return FactReading._(
      inspector,
      fact,
      value: describeWith(inspector, fact, () => outcome),
      status: switch (outcome) {
        null => FactStatus.absent,
        FactFailure() => FactStatus.failed,
        _ => FactStatus.present,
      },
      reason: _reasonOf(fact, outcome),
      listenerCount: fact.listenerCount,
    );
  }

  FactReading._(
    this._inspector,
    this.fact, {
    required this.value,
    required this.status,
    required this.reason,
    required this.listenerCount,
  });

  static const _maxHistory = 5;

  final Inspector _inspector;

  /// The fact itself.
  final FactNode<Object?> fact;

  /// The value, as [Inspector.describe] shows it.
  final String value;

  /// Whether there is a value.
  final FactStatus status;

  /// One sentence about where the value comes from.
  final String reason;

  /// The number of listeners and subscribed rules.
  final int listenerCount;

  /// The name of the fact.
  String get label => labelOf(fact);

  /// Whether a rule computes the fact.
  bool get isDerived => fact.isDerived;

  /// The facts read by the rule.
  ///
  /// Read on the first use, because the whole tree may be huge. They stay the
  /// same afterwards, but may be newer than this reading.
  late final List<FactReading> inputs = [
    for (final input in fact.inputs) FactReading(_inspector, input),
  ];

  /// The rules that have read the fact.
  late final List<FactNode<Object?>> dependents = [
    ..._inspector.dependentsOf(fact).whereType<FactNode<Object?>>(),
  ];

  /// The last changes, newest first.
  ///
  /// The trace knows only labels, so a fact without one has no history.
  late final List<TraceEntry> history = switch (fact.label) {
    null => const [],
    final label => [
      ..._inspector.trace.reversed
          .where((it) => it.kind == TraceKind.changed && it.label == label)
          .take(_maxHistory),
    ],
  };

  /// The name of [fact], also if it has no label.
  static String labelOf(FactNode<Object?> fact) =>
      fact.label ?? (fact.isDerived ? 'Unlabeled rule' : 'Unlabeled fact');

  static String _reasonOf(FactNode<Object?> fact, Object? outcome) {
    if (!fact.isDerived) return 'Written by the app';
    if (outcome is FactFailure) return _reasonOfFailure(fact, outcome);
    final inputs = fact.inputs;
    if (inputs.isEmpty) return 'Computed without reading facts';
    if (outcome == null) {
      // The rule does not tell which of them has stopped it.
      final absent = inputs.where((input) => input.outcome == null);
      final names = absent.map(labelOf).join(', ');
      if (absent.length == 1) return 'Absent, and so is $names';
      if (absent.isNotEmpty) return 'Absent, and so are $names';
    }
    return 'Computed from ${inputs.map(labelOf).join(', ')}';
  }

  static String _reasonOfFailure(FactNode<Object?> fact, FactFailure failure) {
    for (final input in fact.inputs) {
      if (identical(input.lastOutcome, failure)) {
        return 'Failed together with ${labelOf(input)}';
      }
    }
    return switch (failure.error) {
      MissingFactException(:final label) =>
        'Missing required fact: ${label ?? 'one without a label'}',
      CyclicDerivationError() => 'Depends on itself',
      _ => 'The rule has thrown an error',
    };
  }
}

/// Describes the value of [source] like [inspector] does in its trace.
///
/// Neither a failing [read] nor a failing [Inspector.describe] may break the
/// inspected app.
String describeWith(
  Inspector inspector,
  Object source,
  Object? Function() read,
) {
  try {
    return untracked(() => inspector.describe(source, read()));
  } on Object {
    return '<unavailable>';
  }
}
