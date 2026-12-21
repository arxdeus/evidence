import 'package:evidence/src/describable.dart';
import 'package:evidence/src/diagnostics.dart';
import 'package:evidence/src/inspector.dart';

import 'package:listen/listen.dart';
import 'package:meta/meta.dart';

/// A named check performed while computing a derived fact.
@immutable
final class EvidenceCondition {
  /// Creates a condition record.
  const EvidenceCondition({
    required this.name,
    required this.isSatisfied,
    this.detail,
  });

  /// A human-readable name for the condition.
  final String name;

  /// Whether the condition was met.
  final bool isSatisfied;

  /// An optional explanation.
  final String? detail;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EvidenceCondition &&
          name == other.name &&
          isSatisfied == other.isSatisfied &&
          detail == other.detail;

  @override
  int get hashCode => Object.hash(name, isSatisfied, detail);
}

/// A cyclic dependency between derived facts.
final class CyclicDerivationError extends StateError {
  /// Creates a cycle error with the description [label].
  CyclicDerivationError(String label)
    : super('Cyclic derivation detected while evaluating "$label"');
}

/// A reference to a dependency read by `Fact.derived` or `Fact.optional`.
final class FactDependencyRef implements EvidenceDescribable {
  /// Creates a dependency record.
  FactDependencyRef({
    required this.label,
    required FactNode? node,
    required this.valueDescription,
    required this.isPresent,
    this.description,
  }) : _nodeRef = node == null ? null : WeakReference<FactNode>(node);

  /// A human-readable name for the source.
  @override
  final String label;

  /// A brief description of the source, if provided.
  @override
  final String? description;

  final WeakReference<FactNode>? _nodeRef;

  /// The associated Evidence node if the source is a live `Fact`.
  FactNode? get node => _nodeRef?.target;

  /// The string representation of the value at computation time.
  final String valueDescription;

  /// Whether the dependency is present (`value != null && value != false`).
  final bool isPresent;
}

/// Metadata for one ground of a composite fact, used by [FactNode].
final class FactGroundMeta implements EvidenceDescribable {
  /// Creates metadata for a ground.
  const FactGroundMeta({
    required this.reason,
    required this.isActive,
    required this.isDerivation,
    required this.valueDescription,
    this.description,
    this.derivationNode,
  });

  /// The source or rule name (`reason` in `prove` or `derive`).
  final String reason;

  @override
  String get label => reason;

  /// A brief description of the ground, if provided.
  @override
  final String? description;

  /// Whether the ground is active and contributes a present value.
  final bool isActive;

  /// Whether a reactive `derive` rule created the ground instead of `prove`.
  final bool isDerivation;

  /// The string representation of the current contribution.
  final String valueDescription;

  /// The internal `derive` rule node if the ground is reactive.
  final FactNode? derivationNode;
}

/// A snapshot of a composite fact's ground for the causal tree and inspector.
final class EvidenceFactGroundSnapshot implements EvidenceDescribable {
  /// Creates a snapshot of a ground.
  const EvidenceFactGroundSnapshot({
    required this.reason,
    required this.isActive,
    required this.isDerivation,
    required this.valueDescription,
    this.description,
    this.derivationProvenance,
  });

  /// The source or rule name.
  final String reason;

  @override
  String get label => reason;

  /// A brief description of the ground, if provided.
  @override
  final String? description;

  /// Whether the ground is currently active.
  final bool isActive;

  /// Whether the ground is a reactive rule (`derive`).
  final bool isDerivation;

  /// The string representation of the contribution.
  final String valueDescription;

  /// The causal tree of the internal `derive` rule, if any.
  final ProvenanceNode? derivationProvenance;
}

abstract class _ExplanationValue implements EvidenceDescribable {
  const _ExplanationValue({
    required this.nodeId,
    required this.label,
    required this.valueDescription,
    required this.isPresent,
    required this.isDerived,
    required this.isComposite,
    this.description,
  });

  /// The node ID (`null` for an external `ValueListenable`).
  final int? nodeId;

  /// The fact or source name.
  @override
  final String label;

  /// A brief description of the node, if provided.
  @override
  final String? description;

  /// A textual description of the current value.
  final String valueDescription;

  /// Whether the fact is present.
  final bool isPresent;

  /// Whether the node is derived (`Fact.derived` or `Fact.optional`).
  final bool isDerived;

  /// Whether the node is composite (`Fact.any` or `Fact.compose`).
  final bool isComposite;
}

/// A node in the `why` or `whyNot` explanation tree.
final class ProvenanceNode extends _ExplanationValue {
  /// Creates an explanation node.
  ProvenanceNode({
    required super.nodeId,
    required super.label,
    required super.valueDescription,
    required super.isPresent,
    required super.isDerived,
    required super.isComposite,

    required List<String> holders,
    required List<EvidenceCondition> conditions,
    required this.missingLabel,
    required List<ProvenanceNode> children,
    super.description,
    this.listenerCount = 0,
    this.changeCount = 0,
    this.lastChangedAt,
    List<EvidenceFactGroundSnapshot> grounds =
        const <EvidenceFactGroundSnapshot>[],
  }) : holders = List<String>.unmodifiable(holders),
       conditions = List<EvidenceCondition>.unmodifiable(conditions),
       children = List<ProvenanceNode>.unmodifiable(children),
       grounds = List<EvidenceFactGroundSnapshot>.unmodifiable(grounds);

  /// The active grounds of the composite fact.
  final List<String> holders;

  /// The conditions recorded by `facts.check(...)`.
  final List<EvidenceCondition> conditions;

  /// The name of the missing required input (`facts.require(...)`).
  final String? missingLabel;

  /// Child nodes representing dependencies.
  final List<ProvenanceNode> children;

  /// The number of active listeners on the fact.
  final int listenerCount;

  /// The total number of recorded changes to the fact.
  final int changeCount;

  /// The time of the last change (`null` if the fact has never changed).
  final DateTime? lastChangedAt;

  /// All grounds of the composite fact (`prove` and `derive`), active or not.
  final List<EvidenceFactGroundSnapshot> grounds;

  /// A brief, human-readable explanation of the fact's current state.
  String get summaryReason {
    if (missingLabel case final missing?) {
      return 'Missing required input: $missing';
    }
    final failed = <String>[];
    for (final condition in conditions) {
      if (!condition.isSatisfied) failed.add(condition.name);
    }
    if (failed.isNotEmpty) {
      return 'Unmet conditions: ${failed.join(', ')}';
    }
    if (isComposite) return _supportSummary;
    if (isDerived) return _derivationSummary;
    return 'Base fact (changes: $changeCount, listeners: $listenerCount)';
  }

  String get _supportSummary {
    if (holders.isEmpty) {
      return 'No active grounds (total rules: ${grounds.length})';
    }
    return 'Supported by: ${holders.join(', ')}';
  }

  String get _derivationSummary {
    if (children.isEmpty) return 'Derived fact';
    final checksSummary = conditions.isEmpty
        ? 'no checks'
        : 'all checks passed (${conditions.length})';
    return 'Derived fact (sources: ${children.length}, $checksSummary)';
  }
}

abstract class _FactIdentity implements EvidenceDescribable {
  const _FactIdentity({
    required this.label,
    required this.isDerived,
    required this.isComposite,
    required this.redactFromTrace,
    this.description,
  });

  /// A human-readable name for the fact.
  @override
  final String label;

  /// A brief description of what the fact represents.
  @override
  final String? description;

  /// Whether the fact is derived.
  final bool isDerived;

  /// Whether the fact is composite.
  final bool isComposite;

  /// Whether to hide the value in the trace and inspector.
  final bool redactFromTrace;
}

/// Diagnostic metadata attached to a `ValueListenable` via [Expando].
///
/// Holds no strong references to facts and requires neither `is` nor `as`.
final class FactNode extends _FactIdentity {
  /// Creates a fact metadata node.
  FactNode({
    required super.label,
    required super.isDerived,
    required super.isComposite,
    required super.redactFromTrace,

    required String Function() readValueDescription,
    required bool Function() readIsPresent,
    String Function()? readErrorState,
    super.description,

    List<FactDependencyRef> Function()? readDependencies,
    List<EvidenceCondition> Function()? readConditions,
    String? Function()? readMissingLabel,
    List<String> Function()? readHolders,

    int Function()? readListenerCount,
    bool Function()? readIsLive,
    int Function()? readChangeCount,
    DateTime? Function()? readLastChangedAt,
    List<FactGroundMeta> Function()? readGroundMetas,
    void Function()? refreshForInspection,
  }) : id = _nextId++,
       _readValueDescription = readValueDescription,
       _readErrorState = readErrorState,
       _readIsPresent = readIsPresent,

       _readDependencies = readDependencies,
       _readConditions = readConditions,
       _readMissingLabel = readMissingLabel,
       _readHolders = readHolders,

       _readListenerCount = readListenerCount,
       _readIsLive = readIsLive,
       _readChangeCount = readChangeCount,
       _readLastChangedAt = readLastChangedAt,
       _readGroundMetas = readGroundMetas,
       _refreshForInspection = refreshForInspection;

  static int _nextId = 1;

  static Expando<FactNode> _nodes = Expando<FactNode>('evidence.factNode');
  static final _identifier = RegExp(r'^[A-Za-z_][A-Za-z_]*(?:\.[a-z_]+)*$');

  /// Clears bindings from the previous graph when settings change.
  static void resetAttachments() {
    _nodes = Expando<FactNode>('evidence.factNode');
  }

  /// Returns the [FactNode] attached to [listenable], or `null`.
  static FactNode? of(ValueListenable<Object?> listenable) =>
      _nodes[listenable];

  /// Attaches [node] to [listenable]. If [registerInInspector] is true,
  /// registers a weak reference in [EvidenceRegistry].
  static void attach(
    ValueListenable<Object?> listenable,
    FactNode node, {
    bool registerInInspector = true,
  }) {
    if (!Evidence.diagnostics.isEnabled) return;
    if (Evidence.diagnostics.isFull) _nodes[listenable] = node;
    if (registerInInspector) {
      EvidenceRegistry.instance.registerNode(node);
    }
  }

  /// The unique node ID.
  final int id;

  /// A technical label without parameters or device IDs.
  late final String errorLabel =
      !redactFromTrace && label.length <= 120 && _identifier.hasMatch(label)
      ? label
      : '<private>';

  String Function()? _readErrorState;

  /// The last observed state without evaluating lazy dependencies.
  String get errorState =>
      redactFromTrace ? '<redacted>' : _readErrorState?.call() ?? 'unknown';

  String Function()? _readValueDescription;
  bool Function()? _readIsPresent;

  /// Releases closures that capture the owning `Fact` or `Store` on disposal.
  void dispose() {
    _readErrorState = null;
    _readValueDescription = null;
    _readIsPresent = null;

    _readDependencies = null;
    _readConditions = null;
    _readMissingLabel = null;
    _readHolders = null;

    _readListenerCount = null;
    _readIsLive = null;
    _readChangeCount = null;
    _readLastChangedAt = null;
    _readGroundMetas = null;
    _refreshForInspection = null;
  }

  void Function()? _refreshForInspection;

  /// Refreshes lazy metadata before building a snapshot or explanation.
  void refresh() {
    _refreshForInspection?.call();
  }

  /// The string representation of the current value.
  String get valueDescription {
    final read = _readValueDescription;
    if (read == null) return 'disposed';
    return redactFromTrace ? '<redacted>' : read();
  }

  /// Whether the fact is currently present.
  bool get isPresent => _readIsPresent?.call() ?? false;

  List<FactDependencyRef> Function()? _readDependencies;

  /// The current list of dependencies.
  List<FactDependencyRef> get dependencies =>
      _readDependencies?.call() ?? const <FactDependencyRef>[];

  List<EvidenceCondition> Function()? _readConditions;

  /// The current conditions from `facts.check(...)`.
  List<EvidenceCondition> get conditions =>
      _readConditions?.call() ?? const <EvidenceCondition>[];

  String? Function()? _readMissingLabel;

  /// The missing required input (`null` if all are present).
  String? get missingLabel => _readMissingLabel?.call();

  List<String> Function()? _readHolders;

  /// The active grounds of the composite fact.
  List<String> get holders => _readHolders?.call() ?? const <String>[];

  int Function()? _readListenerCount;

  /// The number of active listeners on the fact.
  int get listenerCount => _readListenerCount?.call() ?? 0;

  bool Function()? _readIsLive;

  /// Whether the value is current without recomputation, even with no
  /// UI listeners.
  bool get isLive => !isDerived || (_readIsLive?.call() ?? listenerCount > 0);

  int Function()? _readChangeCount;

  /// The number of changes to the fact since its creation.
  int get changeCount => _readChangeCount?.call() ?? 0;

  DateTime? Function()? _readLastChangedAt;

  /// The time the fact last changed.
  DateTime? get lastChangedAt => _readLastChangedAt?.call();

  List<FactGroundMeta> Function()? _readGroundMetas;

  /// Metadata for all grounds of the composite fact (`prove` and `derive`).
  List<FactGroundMeta> get groundMetas =>
      _readGroundMetas?.call() ?? const <FactGroundMeta>[];
}
