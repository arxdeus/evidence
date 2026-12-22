import 'package:evidence/src/inspector/diagnostics.dart';
import 'package:evidence/src/inspector/trace.dart';
import 'package:evidence/src/scope/scope.dart';

/// The resources a scope currently holds, including those of its reactions.
typedef ScopeUsage = ({
  int subscriptions,
  int timers,
  int attachments,
  int callbacks,
});

/// One resource or relation held by a scope, as described by the operator that
/// created it.
///
/// Kinds are open: any operator can introduce its own, see [Scope.attach].
final class ScopeBinding implements Describable {
  /// Describes a binding from [source] to [target], if it has any.
  ///
  /// Unless given, [description] and [detail] come from these objects.
  ScopeBinding(
    this.kind, {
    required this.label,
    this.isActive = true,
    this.isReaction = false,
    Describable? source,
    Describable? target,
    String? description,
    String? detail,
  }) : sourceLabel = source?.label,
       sourceId = _idOf(source),
       targetLabel = target?.label,
       targetId = _idOf(target),
       description = description ?? source?.description ?? target?.description,
       detail = detail ?? _valueOf(source ?? target);

  static FactId? _idOf(Describable? object) => switch (object) {
    final Fact<Object?> fact => fact.id,
    _ => null,
  };

  static String? _valueOf(Describable? object) => switch (object) {
    final Fact<Object?> fact => fact.describeCurrent(),
    _ => null,
  };

  /// The operator that created the binding, such as `listen` or `when.effect`.
  final String kind;

  /// The name of the reaction, subscription or proof.
  @override
  final String label;

  @override
  final String? description;

  /// Whether the binding currently has an effect.
  final bool isActive;

  /// Whether the binding is entered and exited with a condition.
  final bool isReaction;

  /// The name of the source, such as a fact or an event.
  final String? sourceLabel;

  /// The identity of the source if it is a fact.
  final FactId? sourceId;

  /// The name of the target.
  final String? targetLabel;

  /// The identity of the target if it is a fact.
  final FactId? targetId;

  /// A brief description of the current value or status.
  final String? detail;
}

/// An input of a rule, as it was when the rule last read it.
final class InputSnapshot implements Describable {
  /// Creates an input snapshot.
  const InputSnapshot({
    required this.id,
    required this.label,
    required this.value,
    required this.isPresent,
    this.description,
  });

  /// The identity of the input.
  final FactId id;

  @override
  final String label;

  @override
  final String? description;

  /// A text representation of the value.
  final String value;

  /// Whether the value was neither `null` nor `false`.
  final bool isPresent;
}

/// A named condition recorded by [check].
final class CheckSnapshot {
  /// Creates a record of one check.
  const CheckSnapshot(this.name, {required this.isSatisfied, this.detail});

  /// The name of the condition.
  final String name;

  /// Whether the condition was met.
  final bool isSatisfied;

  /// An optional explanation.
  final String? detail;
}

/// One ground of a composite fact, added by `prove` or `derive`.
final class GroundSnapshot implements Describable {
  /// Creates a ground snapshot.
  const GroundSnapshot({
    required this.label,
    required this.value,
    required this.isActive,
    required this.isRule,
    this.description,
  });

  /// The reason given for the ground.
  @override
  final String label;

  @override
  final String? description;

  /// A text representation of the contribution.
  final String value;

  /// Whether the ground contributes a present value.
  final bool isActive;

  /// Whether a `derive` rule supplies the value.
  final bool isRule;
}

/// The state of one fact.
final class FactSnapshot implements Describable {
  /// Creates a fact snapshot.
  const FactSnapshot({
    required this.id,
    required this.kind,
    required this.label,
    required this.value,
    required this.isPresent,
    this.description,
    this.listenerCount = 0,
    this.lastChangedAt,
    this.error,
    this.missing,
    this.inputs = const [],
    this.checks = const [],
    this.grounds = const [],
  });

  /// The identity of the fact, stable across snapshots.
  final FactId id;

  /// How the fact gets its value: `source`, `derived`, `composite` or
  /// `external`.
  final String kind;

  @override
  final String label;

  @override
  final String? description;

  /// A text representation of the value.
  final String value;

  /// Whether the value is neither `null` nor `false`.
  final bool isPresent;

  /// The number of direct listeners and live dependent rules.
  final int listenerCount;

  /// When the value last changed, or `null` if it never has.
  final DateTime? lastChangedAt;

  /// The error of the last evaluation, if it failed.
  final String? error;

  /// The required input that was missing, if any.
  final String? missing;

  /// The inputs read by the last evaluation.
  final List<InputSnapshot> inputs;

  /// The conditions checked by the last evaluation.
  final List<CheckSnapshot> checks;

  /// All grounds of a composite fact, active or not.
  final List<GroundSnapshot> grounds;

  /// Whether the rule failed, misses an input or has an unmet condition.
  bool get hasIssue =>
      error != null ||
      missing != null ||
      checks.any((check) => !check.isSatisfied);

  /// Why the fact has this value, in a few words.
  String get reason {
    if (missing case final missing?) return 'missing: $missing';
    if (error case final error?) return 'error: $error';
    final failed = checks.where((check) => !check.isSatisfied);
    if (failed.isNotEmpty) {
      return 'failed: ${failed.map((check) => check.name).join(', ')}';
    }
    final active = grounds.where((ground) => ground.isActive);
    if (active.isNotEmpty) {
      return 'supported by: ${active.map((ground) => ground.label).join(', ')}';
    }
    return kind;
  }

  @override
  String toString() => '$label = $value ($reason)';
}

/// The state of one scope and everything below it.
final class ScopeSnapshot implements Describable {
  /// Creates a scope snapshot.
  const ScopeSnapshot({
    required this.id,
    required this.label,
    required this.isActive,
    required this.usage,
    this.description,
    this.bindings = const [],
    this.facts = const [],
    this.children = const [],
  });

  /// The identity of the scope, stable across snapshots.
  final ScopeId id;

  @override
  final String label;

  @override
  final String? description;

  /// Whether the scope was still active.
  final bool isActive;

  /// The resources held by this scope alone.
  final ScopeUsage usage;

  /// What the scope is bound to. Empty without full diagnostics.
  final List<ScopeBinding> bindings;

  /// The facts owned by this scope, in creation order.
  final List<FactSnapshot> facts;

  /// The child scopes.
  final List<ScopeSnapshot> children;

  /// This scope and all its descendants, parents first.
  Iterable<ScopeSnapshot> get branch sync* {
    yield this;
    for (final child in children) {
      yield* child.branch;
    }
  }
}

/// The state of a scope tree at one moment.
///
/// Its [toString] is a readable report.
final class GraphSnapshot {
  /// Creates a snapshot of the tree below [root].
  GraphSnapshot({
    required this.capturedAt,
    required this.root,
    this.trace = const [],
  });

  /// When the snapshot was taken.
  final DateTime capturedAt;

  /// The scope that was inspected.
  final ScopeSnapshot root;

  /// The recent trace entries of the inspected scopes, oldest first.
  final List<TraceEntry> trace;

  /// All scopes, parents first.
  Iterable<ScopeSnapshot> get scopes => root.branch;

  /// All facts, grouped by scope.
  Iterable<FactSnapshot> get facts => _facts.values;

  late final Map<FactId, FactSnapshot> _facts = {
    for (final scope in scopes)
      for (final fact in scope.facts) fact.id: fact,
  };

  /// The rules that read the fact [id].
  Iterable<FactSnapshot> dependentsOf(FactId id) =>
      facts.where((fact) => fact.inputs.any((input) => input.id == id));

  /// The bindings that start or end at the fact [id].
  Iterable<ScopeBinding> bindingsOf(FactId id) => scopes
      .expand((scope) => scope.bindings)
      .where((binding) => binding.sourceId == id || binding.targetId == id);

  /// Traces the value of the fact [id] back to its sources.
  ///
  /// Throws an [ArgumentError] if the snapshot does not contain the fact.
  Explanation explain(FactId id) => switch (_facts[id]) {
    final fact? => _explain(fact, {}),
    null => throw ArgumentError.value(id, 'id', 'Not in this snapshot'),
  };

  // The path holds the ancestors only: a shared input is explained under each
  // of its consumers.
  Explanation _explain(FactSnapshot fact, Set<FactId> path) {
    if (!path.add(fact.id)) {
      return Explanation(fact.label, value: fact.value, reason: 'cycle');
    }
    final causes = [
      for (final input in fact.inputs) _explainInput(input, path),
    ];
    path.remove(fact.id);
    return Explanation(
      fact.label,
      value: fact.value,
      reason: fact.reason,
      causes: causes,
    );
  }

  Explanation _explainInput(InputSnapshot input, Set<FactId> path) =>
      switch (_facts[input.id]) {
        final fact? => _explain(fact, path),
        null => Explanation(
          input.label,
          value: input.value,
          reason: 'outside this snapshot',
        ),
      };

  @override
  String toString() {
    final out = StringBuffer('Evidence @ ${capturedAt.toIso8601String()}\n');
    _writeScope(out, root, '');
    return out.toString();
  }

  static void _writeScope(StringBuffer out, ScopeSnapshot scope, String pad) {
    out.writeln('$pad${scope.label}:');
    final inner = '$pad  ';
    for (final fact in scope.facts) {
      out.writeln('$inner$fact');
    }
    for (final binding in scope.bindings) {
      final state = binding.isActive ? '' : ' (inactive)';
      out.writeln('$inner${binding.kind} ${binding.label}$state');
    }
    for (final child in scope.children) {
      _writeScope(out, child, inner);
    }
  }
}

/// Why a fact has its value: a tree that ends at the sources.
///
/// Its [toString] draws the tree.
final class Explanation {
  /// Creates one node of the tree.
  const Explanation(
    this.label, {
    required this.value,
    required this.reason,
    this.causes = const [],
  });

  /// The name of the fact or external input.
  final String label;

  /// A text representation of the value.
  final String value;

  /// Why it has this value, in a few words. See [FactSnapshot.reason].
  final String reason;

  /// The inputs that led to the value.
  final List<Explanation> causes;

  @override
  String toString() {
    final out = StringBuffer();
    _write(out, '');
    return out.toString();
  }

  void _write(StringBuffer out, String pad) {
    out.writeln('$pad$label = $value ($reason)');
    for (final cause in causes) {
      cause._write(out, '$pad  ');
    }
  }
}
