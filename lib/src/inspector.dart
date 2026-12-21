import 'dart:collection';
import 'dart:math' as math;

import 'package:evidence/src/describable.dart';
import 'package:evidence/src/diagnostics.dart';
import 'package:evidence/src/provenance.dart';
import 'package:evidence/src/scope.dart';
import 'package:evidence/src/trace.dart';

/// A compact reference to a related fact (a dependency or consumer).
final class EvidenceFactLink implements EvidenceDescribable {
  /// Creates a fact reference.
  const EvidenceFactLink({
    required this.label,
    required this.nodeId,
    required this.isPresent,
    this.description,
  });

  /// The name of the fact or external `ValueListenable`.
  @override
  final String label;

  /// A brief description of the fact, if provided.
  @override
  final String? description;

  /// The node ID (`null` for an external `ValueListenable`).
  final int? nodeId;

  /// Whether the fact is present.
  final bool isPresent;
}

/// Links a fact to a scope that watches, proves, or publishes it.
final class EvidenceScopeLink {
  /// Creates a scope binding reference.
  const EvidenceScopeLink({
    required this.scopeId,
    required this.scopeLabel,
    required this.bindingKind,
    required this.bindingLabel,
    required this.isActive,
    required this.role,
  });

  /// The scope ID.
  final int scopeId;

  /// The scope name.
  final String scopeLabel;

  /// The binding type.
  final EvidenceScopeBindingKind bindingKind;

  /// The binding name.
  final String bindingLabel;

  /// Whether the binding is currently active.
  final bool isActive;

  /// The scope's role for this fact (`watches`, `proves`, `derives`, `binds`).
  final String role;
}

abstract class _FactValue implements EvidenceDescribable {
  const _FactValue({
    required this.nodeId,
    required this.label,
    required this.valueDescription,
    required this.isPresent,
    required this.isDerived,
    required this.isComposite,
    this.description,
    this.changeCount = 0,
    this.lastChangedAt,
  });

  /// The node ID.
  final int nodeId;

  /// The human-readable name of the fact.
  @override
  final String label;

  /// A brief description of the fact, if provided.
  @override
  final String? description;

  /// A text representation of the current value.
  final String valueDescription;

  /// Whether the fact is present.
  final bool isPresent;

  /// Whether the fact is derived.
  final bool isDerived;

  /// Whether the fact is composite.
  final bool isComposite;

  /// The number of times the fact has changed.
  final int changeCount;

  /// When the fact last changed.
  final DateTime? lastChangedAt;
}

/// An immutable snapshot of a live fact for the inspector.
final class EvidenceFactSnapshot extends _FactValue {
  /// Creates a fact snapshot.
  EvidenceFactSnapshot({
    required super.nodeId,
    required super.label,
    required super.valueDescription,
    required super.isPresent,
    required super.isDerived,
    required super.isComposite,

    required List<String> holders,
    required List<EvidenceCondition> conditions,
    required this.missingLabel,
    required List<String> dependencyLabels,

    super.description,
    this.listenerCount = 0,
    super.changeCount = 0,
    super.lastChangedAt,
    List<EvidenceFactGroundSnapshot> grounds =
        const <EvidenceFactGroundSnapshot>[],
    List<EvidenceFactLink> dependencies = const <EvidenceFactLink>[],
    List<EvidenceFactLink> dependentLinks = const <EvidenceFactLink>[],
    List<EvidenceScopeLink> boundScopes = const <EvidenceScopeLink>[],
  }) : holders = List<String>.unmodifiable(holders),
       conditions = List<EvidenceCondition>.unmodifiable(conditions),
       dependencyLabels = List<String>.unmodifiable(dependencyLabels),
       grounds = List<EvidenceFactGroundSnapshot>.unmodifiable(grounds),
       dependencies = List<EvidenceFactLink>.unmodifiable(dependencies),
       dependentLinks = List<EvidenceFactLink>.unmodifiable(dependentLinks),
       boundScopes = List<EvidenceScopeLink>.unmodifiable(boundScopes);

  /// The active grounds for a composite fact.
  final List<String> holders;

  /// The named conditions from the last evaluation.
  final List<EvidenceCondition> conditions;

  /// The missing required input (`null` if all inputs are present).
  final String? missingLabel;

  /// The names of the dependencies read during evaluation.
  final List<String> dependencyLabels;

  /// The number of active listeners on this fact.
  final int listenerCount;

  /// All grounds for a composite fact (`prove` or `derive`).
  final List<EvidenceFactGroundSnapshot> grounds;

  /// References to the fact's input dependencies.
  final List<EvidenceFactLink> dependencies;

  /// Backlinks to derived facts that depend on this fact.
  final List<EvidenceFactLink> dependentLinks;

  /// Scopes bound to this fact through reactions, `prove`, `derive`, or `bind`.
  final List<EvidenceScopeLink> boundScopes;

  /// Whether the fact has a missing input or an unmet condition.
  bool get hasIssue =>
      missingLabel != null || conditions.any((c) => !c.isSatisfied);
}

abstract class _ScopeState implements EvidenceDescribable {
  const _ScopeState({
    required this.id,
    required this.label,
    required this.isActive,
    required this.isDisposed,
    this.description,
  });

  /// The scope ID.
  final int id;

  /// The scope name.
  @override
  final String label;

  /// A brief description of the scope's responsibilities.
  @override
  final String? description;

  /// Whether the scope is active.
  final bool isActive;

  /// Whether the scope has been disposed of.
  final bool isDisposed;
}

/// An immutable snapshot of a live effect scope for the inspector.
final class EvidenceScopeSnapshot extends _ScopeState {
  /// Creates a scope snapshot.
  EvidenceScopeSnapshot({
    required super.id,
    required super.label,
    required super.isActive,
    required super.isDisposed,
    required this.subscriptionCount,
    required this.timerCount,
    required this.listenableBindingCount,
    required this.disposeCallbackCount,
    required List<EvidenceScopeSnapshot> children,
    super.description,
    List<EvidenceScopeBindingSnapshot> bindings =
        const <EvidenceScopeBindingSnapshot>[],
  }) : children = List<EvidenceScopeSnapshot>.unmodifiable(children),
       bindings = List<EvidenceScopeBindingSnapshot>.unmodifiable(bindings);

  /// The number of active stream subscriptions.
  final int subscriptionCount;

  /// The number of active timers.
  final int timerCount;

  /// The number of active `ValueListenable` listeners.
  final int listenableBindingCount;

  /// The number of cleanup callbacks.
  final int disposeCallbackCount;

  /// The child scopes.
  final List<EvidenceScopeSnapshot> children;

  /// Details of all bindings and reactions registered in this scope.
  final List<EvidenceScopeBindingSnapshot> bindings;

  /// The number of active conditional reactions (`*While*`).
  int get activeReactionCount =>
      bindings.where((b) => b.kind.isConditionalReaction && b.isActive).length;

  /// The total number of conditional reactions (`*While*`).
  int get totalReactionCount =>
      bindings.where((b) => b.kind.isConditionalReaction).length;
}

/// An edge in the live derivation graph (`source -> target`).
final class EvidenceDerivationEdgeSnapshot {
  /// Creates an edge snapshot.
  const EvidenceDerivationEdgeSnapshot({
    required this.sourceLabel,
    required this.sourceNodeId,
    required this.targetLabel,
    required this.targetNodeId,
    required this.isPresent,
  });

  /// The source name.
  final String sourceLabel;

  /// The source node ID (`null` for an external `ValueListenable`).
  final int? sourceNodeId;

  /// The name of the derived fact.
  final String targetLabel;

  /// The target node ID.
  final int targetNodeId;

  /// Whether the source was present during the last evaluation.
  final bool isPresent;
}

/// A complete snapshot of Evidence state for the debug inspector.
final class EvidenceWorldSnapshot {
  /// Creates a snapshot of Evidence state.
  EvidenceWorldSnapshot({
    required this.capturedAt,
    required List<EvidenceFactSnapshot> facts,
    required List<EvidenceScopeSnapshot> scopes,
    required List<EvidenceDerivationEdgeSnapshot> edges,
    required List<TraceEntry> traceEntries,
    required this.traceEnabled,
    required this.traceCapacity,
  }) : facts = List<EvidenceFactSnapshot>.unmodifiable(facts),
       scopes = List<EvidenceScopeSnapshot>.unmodifiable(scopes),
       edges = List<EvidenceDerivationEdgeSnapshot>.unmodifiable(edges),
       traceEntries = List<TraceEntry>.unmodifiable(traceEntries);

  /// When the snapshot was taken.
  final DateTime capturedAt;

  /// All live facts.
  final List<EvidenceFactSnapshot> facts;

  /// All live root scopes, including nested `children`.
  final List<EvidenceScopeSnapshot> scopes;

  /// All detected `source -> target` dependencies between facts.
  final List<EvidenceDerivationEdgeSnapshot> edges;

  /// The most recent trace entries.
  final List<TraceEntry> traceEntries;

  /// Whether tracing is enabled.
  final bool traceEnabled;

  /// The capacity of the trace ring buffer.
  final int traceCapacity;

  /// The number of facts with a missing required input or an unmet
  /// condition.
  int get issueFactCount => facts.where((fact) => fact.hasIssue).length;

  static int _foldScopes(
    List<EvidenceScopeSnapshot> list,
    int Function(EvidenceScopeSnapshot scope) read,
  ) {
    var total = 0;
    for (final scope in list) {
      total += read(scope) + _foldScopes(scope.children, read);
    }
    return total;
  }

  /// The number of derived facts.
  int get derivedFactCount => facts.where((fact) => fact.isDerived).length;

  /// The number of composite facts.
  int get compositeFactCount => facts.where((fact) => fact.isComposite).length;

  /// The number of facts currently present.
  int get presentFactCount => facts.where((fact) => fact.isPresent).length;

  /// The total number of active scopes, including nested scopes.
  int get activeScopeCount => _foldScopes(scopes, (s) => s.isActive ? 1 : 0);

  /// The total number of active stream subscriptions.
  int get totalSubscriptions => _foldScopes(scopes, (s) => s.subscriptionCount);

  /// The total number of active timers.
  int get totalTimers => _foldScopes(scopes, (s) => s.timerCount);

  /// The total number of active `ValueListenable` listeners.
  int get totalListenableBindings =>
      _foldScopes(scopes, (s) => s.listenableBindingCount);

  /// The number of active conditional reactions (`*While*`) across all scopes.
  int get activeReactionCount =>
      _foldScopes(scopes, (s) => s.activeReactionCount);

  /// The total number of conditional reactions (`*While*`) across all scopes.
  int get totalReactionCount =>
      _foldScopes(scopes, (s) => s.totalReactionCount);

  /// The total number of bindings listed in detail across all scopes.
  int get totalBindingCount => _foldScopes(scopes, (s) => s.bindings.length);

  static EvidenceScopeSnapshot? _findScope(
    List<EvidenceScopeSnapshot> list,
    int scopeId,
  ) {
    for (final scope in list) {
      if (scope.id == scopeId) return scope;
      final nested = _findScope(scope.children, scopeId);
      if (nested != null) return nested;
    }
    return null;
  }

  /// Returns the fact snapshot for [nodeId], or `null` if not found.
  EvidenceFactSnapshot? findFactById(int nodeId) {
    for (final fact in facts) {
      if (fact.nodeId == nodeId) return fact;
    }
    return null;
  }

  /// Returns the fact snapshot matching [label] exactly, or `null`.
  EvidenceFactSnapshot? findFactByLabel(String label) {
    for (final fact in facts) {
      if (fact.label == label) return fact;
    }
    return null;
  }

  /// Returns the scope snapshot for [scopeId], or `null` if not found.
  EvidenceScopeSnapshot? findScopeById(int scopeId) =>
      _findScope(scopes, scopeId);

  /// Returns recent trace entries for [label], newest first.
  List<TraceEntry> traceForLabel(String label, {int limit = 15}) {
    final matched = <TraceEntry>[];
    for (final entry in traceEntries.reversed) {
      if (entry.label != label) continue;
      matched.add(entry);
      if (matched.length >= limit) break;
    }
    return matched;
  }

  /// Builds a plain-text diagnostic report for copying.
  String toDiagnosticReport() {
    final buffer = StringBuffer();
    _writeSummary(buffer);
    _writeIssues(buffer);
    _writeActivity(buffer);
    buffer.writeln('--- Scopes ---');
    for (final scope in scopes) {
      _writeScope(buffer, scope, 0);
    }
    buffer.writeln('\n--- Facts ---');
    for (final fact in facts) {
      _writeFact(buffer, fact);
    }
    return buffer.toString();
  }

  void _writeSummary(StringBuffer buffer) {
    buffer.writeln('Evidence Snapshot @ ${capturedAt.toIso8601String()}');
    buffer.writeln(
      'Facts: ${facts.length} '
      '(present: $presentFactCount, derived: $derivedFactCount, '
      'composite: $compositeFactCount, issues: $issueFactCount)',
    );
    buffer.writeln('Derivation edges: ${edges.length}');
    buffer.writeln(
      'Active scopes: $activeScopeCount '
      '(reactions: $activeReactionCount/$totalReactionCount, '
      'subs: $totalSubscriptions, timers: $totalTimers, '
      'bindings: $totalListenableBindings)',
    );
    buffer.writeln('Trace: ${traceEntries.length} / $traceCapacity');
    buffer.writeln();
  }

  void _writeIssues(StringBuffer buffer) {
    final issues = facts.where((fact) => fact.hasIssue).toList();
    if (issues.isEmpty) return;
    buffer.writeln('--- Issues (${issues.length}) ---');
    for (final fact in issues) {
      _writeIssue(buffer, fact);
    }
    buffer.writeln();
  }

  static void _writeIssue(StringBuffer buffer, EvidenceFactSnapshot fact) {
    final failed = fact.conditions
        .where((c) => !c.isSatisfied)
        .map((c) => c.name)
        .join(', ');
    final detail = fact.missingLabel != null
        ? 'missing: ${fact.missingLabel}'
        : 'failed: $failed';
    buffer.writeln('! ${fact.label} = ${fact.valueDescription} ($detail)');
  }

  void _writeActivity(StringBuffer buffer) {
    final activeFacts = facts.where((fact) => fact.changeCount > 0).toList()
      ..sort((a, b) => b.changeCount.compareTo(a.changeCount));
    if (activeFacts.isEmpty) return;
    buffer.writeln('--- Top active facts ---');
    for (final fact in activeFacts.take(10)) {
      _writeActivityLine(buffer, fact);
    }
    buffer.writeln();
  }

  static void _writeActivityLine(
    StringBuffer buffer,
    EvidenceFactSnapshot fact,
  ) {
    buffer.writeln(
      '- ${fact.label}: Δ=${fact.changeCount} subs=${fact.listenerCount} '
      'val=${fact.valueDescription}',
    );
  }

  static void _writeFact(StringBuffer buffer, EvidenceFactSnapshot fact) {
    final tag = fact.isDerived
        ? 'derived'
        : fact.isComposite
        ? 'composite'
        : 'fact';
    buffer.writeln(
      '[$tag] ${fact.label} = ${fact.valueDescription} '
      '(subs=${fact.listenerCount}, Δ=${fact.changeCount})'
      '${fact.missingLabel == null ? '' : ' (missing: ${fact.missingLabel})'}'
      '${fact.description == null ? '' : ' — ${fact.description}'}',
    );
  }

  static void _writeScope(
    StringBuffer buffer,
    EvidenceScopeSnapshot scope,
    int depth,
  ) {
    final indent = '  ' * depth;
    buffer.writeln(
      '$indent- ${scope.label}#${scope.id} '
      '[${scope.isActive ? 'active' : 'closed'}] '
      'subs=${scope.subscriptionCount} timers=${scope.timerCount} '
      'binds=${scope.listenableBindingCount}',
    );
    for (final child in scope.children) {
      _writeScope(buffer, child, depth + 1);
    }
  }
}

/// A weak registry of live facts and scopes for the debug inspector.
///
/// The registry does not keep objects alive. Each snapshot removes any
/// `WeakReference` entries whose targets have been collected.
final class EvidenceRegistry {
  EvidenceRegistry._();

  /// The singleton registry instance.
  static final EvidenceRegistry instance = EvidenceRegistry._();

  static const int _initialPruneThreshold = 256;

  final Map<int, WeakReference<FactNode>> _nodes =
      <int, WeakReference<FactNode>>{};
  final Map<int, WeakReference<Scope>> _scopes = <int, WeakReference<Scope>>{};
  int _nodesPruneThreshold = _initialPruneThreshold;
  int _scopesPruneThreshold = _initialPruneThreshold;

  /// The global trace log.
  TraceLog get traceLog => TraceLog.global;

  /// Excludes nodes from the previous graph from snapshots
  /// and clears error history.
  void resetDiagnostics() {
    _nodes.clear();
    _scopes.clear();
    _nodesPruneThreshold = _initialPruneThreshold;
    _scopesPruneThreshold = _initialPruneThreshold;
    clearErrorHistory();
  }

  static final _stateName = RegExp(r'^[a-zA-Z_][a-zA-Z_0-9]*$');

  static String _safeState(FactNode node, String state) {
    if (node.redactFromTrace || state == '<redacted>') return '<redacted>';
    return state.length <= 120 && _stateName.hasMatch(state)
        ? state
        : 'unknown';
  }

  final _changes =
      ListQueue<
        ({DateTime at, int id, String label, String before, String after})
      >();

  /// Clears the previous account's history.
  void clearErrorHistory() => _changes.clear();

  /// Records only safe transitions of registered facts.
  void recordChange(FactNode node, DateTime at, String before, String after) {
    final limit = Evidence.diagnostics.historyLimit;
    if (limit <= 0 || !_nodes.containsKey(node.id)) return;
    if (_changes.length >= limit) _changes.removeFirst();
    _changes.addLast((
      at: at,
      id: node.id,
      label: node.errorLabel,
      before: _safeState(node, before),
      after: _safeState(node, after),
    ));
  }

  /// Captures state synchronously without triggering evaluations on error.
  /// Only the last result is available for inactive derived facts.
  String errorReport() {
    if (!Evidence.diagnostics.isEnabled) return 'Evidence disabled';
    try {
      return _buildErrorReport();
    } on Object {
      return 'Evidence unavailable';
    }
  }

  String _buildErrorReport() {
    final now = DateTime.now().toUtc();
    final nodes = _pruneNodes();
    final out = StringBuffer()
      ..writeln('Evidence @ ${now.toIso8601String()}')
      ..writeln('Facts (${nodes.length}); cached = last observed, not live');
    for (final node in nodes) {
      if (_factsTruncated(out)) break;
      _writeNodeState(out, node);
    }
    out.writeln('Recent changes (${_changes.length}, oldest first, UTC)');
    for (final change in _changes) {
      _writeChange(out, change);
    }
    return out.toString();
  }

  static bool _factsTruncated(StringBuffer out) {
    if (out.length < 128 * 1024) return false;
    out.writeln('[facts truncated]');
    return true;
  }

  static void _writeNodeState(StringBuffer out, FactNode node) {
    out.writeln(
      '#${node.id} ${node.errorLabel} = ${_safeState(node, node.errorState)}'
      '${node.isLive ? '' : ' [cached]'} changes=${node.changeCount}',
    );
  }

  static void _writeChange(
    StringBuffer out,
    ({DateTime at, int id, String label, String before, String after}) change,
  ) {
    out.writeln(
      '${change.at.toUtc().toIso8601String()} #${change.id} '
      '${change.label}: ${change.before} -> ${change.after}',
    );
  }

  /// Registers a weak reference to a fact node.
  void registerNode(FactNode node) {
    if (!Evidence.diagnostics.isEnabled) return;
    _nodes[node.id] = WeakReference<FactNode>(node);
    if (_nodes.length < _nodesPruneThreshold) return;
    _pruneNodes();
    _nodesPruneThreshold = math.max(
      _initialPruneThreshold,
      _nodes.length * 2,
    );
  }

  /// Removes the reference to fact node [nodeId] from the registry.
  void unregisterNode(int nodeId) {
    _nodes.remove(nodeId);
  }

  /// Registers a weak reference to effect scope [scope] under [scopeId].
  void registerScope(int scopeId, Scope scope) {
    if (!Evidence.diagnostics.isFull) return;
    _scopes[scopeId] = WeakReference<Scope>(scope);
    if (_scopes.length < _scopesPruneThreshold) return;
    _pruneScopes();
    _scopesPruneThreshold = math.max(
      _initialPruneThreshold,
      _scopes.length * 2,
    );
  }

  /// Removes the reference to effect scope [scopeId] from the registry.
  void unregisterScope(int scopeId) {
    _scopes.remove(scopeId);
  }

  /// Captures a full diagnostic snapshot of live facts, the graph, and scopes.
  EvidenceWorldSnapshot snapshot() {
    final liveNodes = Evidence.diagnostics.isFull
        ? _pruneNodes()
        : const <FactNode>[];
    final liveScopes = _pruneScopes();
    return _captureWorld(liveNodes, liveScopes);
  }

  EvidenceWorldSnapshot _captureWorld(
    List<FactNode> liveNodes,
    List<Scope> liveScopes,
  ) {
    final childScopeIds = _childIds(liveScopes);
    final graph = _SnapshotGraph();
    graph.indexScopes(liveScopes);
    graph.indexNodes(liveNodes);
    return _assembleWorld(liveNodes, liveScopes, childScopeIds, graph);
  }

  static Set<int> _childIds(List<Scope> scopes) {
    final ids = <int>{};
    for (final scope in scopes) {
      _addChildIds(ids, scope);
    }
    return ids;
  }

  static void _addChildIds(Set<int> ids, Scope scope) {
    for (final child in scope.children) {
      ids.add(child.id);
    }
  }

  EvidenceWorldSnapshot _assembleWorld(
    List<FactNode> nodes,
    List<Scope> scopes,
    Set<int> childIds,
    _SnapshotGraph graph,
  ) {
    final factSnapshots = <EvidenceFactSnapshot>[
      for (final node in nodes) _worldFact(node, graph),
    ];
    factSnapshots.sort((a, b) => a.label.compareTo(b.label));

    final rootScopes = _rootScopes(scopes, childIds);
    return EvidenceWorldSnapshot(
      capturedAt: DateTime.now(),
      facts: factSnapshots,
      scopes: rootScopes,
      edges: graph.edges,
      traceEntries: traceLog.entries,
      traceEnabled: traceLog.enabled,
      traceCapacity: traceLog.capacity,
    );
  }

  static List<EvidenceScopeSnapshot> _rootScopes(
    List<Scope> scopes,
    Set<int> childIds,
  ) {
    final roots = <EvidenceScopeSnapshot>[];
    for (final scope in scopes) {
      if (childIds.contains(scope.id)) continue;
      if (scope.parent != null || scope.isDisposed) continue;
      roots.add(_snapshotScope(scope));
    }
    return roots..sort((a, b) => a.label.compareTo(b.label));
  }

  EvidenceFactSnapshot _worldFact(FactNode node, _SnapshotGraph graph) {
    final deps = node.dependencies;
    final grounds = _snapshotGrounds(node, <int>{node.id});
    return _fact(
      node,
      deps,
      grounds: grounds,
      dependents: graph.dependentsFor(node.id),
      links: graph.linksFor(node.id),
    );
  }

  /// Builds a tree of grounds and conditions for the fact with ID [nodeId].
  ProvenanceNode? explainNode(int nodeId) {
    if (!Evidence.diagnostics.isFull) return null;
    final node = _findNodeById(nodeId);
    if (node == null) return null;
    return explainFactNode(node);
  }

  /// Builds a tree of grounds and conditions directly from [node].
  ProvenanceNode explainFactNode(FactNode node) {
    _requireFull();
    return _buildProvenance(node, <int>{});
  }

  static void _requireFull() {
    if (Evidence.diagnostics.isFull) return;
    throw StateError(
      'Configure Diagnostics.full() before creating the graph',
    );
  }

  /// Captures a diagnostic snapshot of [scope] and its descendants.
  EvidenceScopeSnapshot snapshotScope(Scope scope) {
    _requireFull();
    return _snapshotScope(scope);
  }

  /// Captures an enriched snapshot of fact [node], including backlinks and
  /// bound scopes.
  EvidenceFactSnapshot snapshotFact(FactNode node) {
    _requireFull();
    final liveNodes = _pruneNodes();
    final liveScopes = _pruneScopes();
    node.refresh();
    final deps = node.dependencies;
    final dependents = _dependents(node, liveNodes);
    final links = _boundScopes(node, liveScopes);
    return _fact(node, deps, dependents: dependents, links: links);
  }

  static List<EvidenceFactLink> _dependents(
    FactNode node,
    List<FactNode> liveNodes,
  ) {
    final dependents = <EvidenceFactLink>[];
    for (final candidate in liveNodes) {
      if (candidate.id == node.id) continue;
      if (_dependsOn(candidate, node)) dependents.add(_link(candidate));
    }
    return dependents;
  }

  static bool _dependsOn(FactNode candidate, FactNode node) {
    for (final dep in candidate.dependencies) {
      if (dep.node?.id == node.id) return true;
    }
    return false;
  }

  static List<EvidenceScopeLink> _boundScopes(
    FactNode node,
    List<Scope> liveScopes,
  ) {
    final boundScopes = <EvidenceScopeLink>[];
    for (final scope in liveScopes) {
      if (scope.isDisposed) continue;
      _collectBindings(node, scope, boundScopes);
    }
    return boundScopes;
  }

  static void _collectBindings(
    FactNode node,
    Scope scope,
    List<EvidenceScopeLink> links,
  ) {
    for (final binding in scope.bindings) {
      _collectBinding(node, scope, binding, links);
    }
  }

  static void _collectBinding(
    FactNode node,
    Scope scope,
    EvidenceScopeBindingSnapshot binding,
    List<EvidenceScopeLink> links,
  ) {
    if (binding.sourceNodeId == node.id) {
      links.add(_scopeLink(scope, binding, 'watches'));
    }
    if (binding.targetNodeId == node.id) {
      links.add(_scopeLink(scope, binding, _role(binding.kind)));
    }
  }

  EvidenceFactSnapshot _fact(
    FactNode node,
    List<FactDependencyRef> deps, {
    required List<EvidenceFactLink> dependents,
    required List<EvidenceScopeLink> links,
    List<EvidenceFactGroundSnapshot>? grounds,
  }) {
    return EvidenceFactSnapshot(
      nodeId: node.id,
      label: node.label,
      description: node.description,
      valueDescription: node.valueDescription,
      isPresent: node.isPresent,
      isDerived: node.isDerived,
      isComposite: node.isComposite,

      holders: node.holders,
      conditions: node.conditions,
      missingLabel: node.missingLabel,
      dependencyLabels: <String>[for (final dep in deps) dep.label],

      listenerCount: node.listenerCount,
      changeCount: node.changeCount,
      lastChangedAt: node.lastChangedAt,
      grounds: grounds ?? _snapshotGrounds(node, <int>{node.id}),
      dependencies: [for (final dep in deps) _dependency(dep)],
      dependentLinks: dependents,
      boundScopes: links,
    );
  }

  static EvidenceFactLink _dependency(FactDependencyRef dep) =>
      EvidenceFactLink(
        label: dep.label,
        description: dep.description,
        nodeId: dep.node?.id,
        isPresent: dep.isPresent,
      );

  List<EvidenceFactGroundSnapshot> _snapshotGrounds(
    FactNode node,
    Set<int> visited,
  ) {
    final metas = node.groundMetas;
    if (metas.isEmpty) return const <EvidenceFactGroundSnapshot>[];
    return <EvidenceFactGroundSnapshot>[
      for (final meta in metas) _ground(meta, visited),
    ];
  }

  EvidenceFactGroundSnapshot _ground(FactGroundMeta meta, Set<int> visited) {
    return EvidenceFactGroundSnapshot(
      reason: meta.reason,
      description: meta.description,
      isActive: meta.isActive,
      isDerivation: meta.isDerivation,
      valueDescription: meta.valueDescription,
      derivationProvenance: _derivation(meta, visited),
    );
  }

  ProvenanceNode? _derivation(FactGroundMeta meta, Set<int> visited) {
    if (meta.derivationNode == null) return null;
    return _buildProvenance(meta.derivationNode!, Set<int>.of(visited));
  }

  ProvenanceNode _buildProvenance(FactNode node, Set<int> visited) {
    node.refresh();
    if (!visited.add(node.id)) {
      return _explanation(node, true, [], const []);
    }
    final grounds = _snapshotGrounds(node, visited);
    final children = <ProvenanceNode>[
      for (final dep in node.dependencies) _child(dep, visited),
    ];
    visited.remove(node.id);
    return _explanation(node, false, children, grounds);
  }

  ProvenanceNode _child(FactDependencyRef dep, Set<int> visited) {
    final source = dep.node;
    if (source != null) return _buildProvenance(source, visited);
    return ProvenanceNode(
      nodeId: null,
      label: dep.label,
      description: dep.description,
      valueDescription: dep.valueDescription,
      isPresent: dep.isPresent,
      isDerived: false,
      isComposite: false,
      holders: const <String>[],
      conditions: const <EvidenceCondition>[],
      missingLabel: null,
      children: const <ProvenanceNode>[],
    );
  }

  static ProvenanceNode _explanation(
    FactNode node,
    bool cycle,
    List<ProvenanceNode> children,
    List<EvidenceFactGroundSnapshot> groundSnapshots,
  ) {
    return ProvenanceNode(
      nodeId: node.id,
      label: node.label,
      description: node.description,
      valueDescription: node.valueDescription,
      isPresent: node.isPresent,
      isDerived: node.isDerived,
      isComposite: node.isComposite,

      holders: node.holders,
      conditions: node.conditions,
      missingLabel: cycle ? 'cycle' : node.missingLabel,
      children: children,
      listenerCount: node.listenerCount,
      changeCount: node.changeCount,
      lastChangedAt: node.lastChangedAt,
      grounds: groundSnapshots,
    );
  }

  FactNode? _findNodeById(int nodeId) {
    final ref = _nodes[nodeId];
    if (ref == null) return null;
    final target = ref.target;
    if (target == null) {
      _nodes.remove(nodeId);
      return null;
    }
    return target;
  }

  List<FactNode> _pruneNodes() {
    final alive = <FactNode>[];
    _nodes.removeWhere((_, ref) {
      final target = ref.target;
      if (target == null) return true;
      alive.add(target);
      return false;
    });
    return alive;
  }

  List<Scope> _pruneScopes() {
    final alive = <Scope>[];
    _scopes.removeWhere((_, ref) {
      final target = ref.target;
      if (target == null) return true;
      alive.add(target);
      return false;
    });
    return alive;
  }

  static EvidenceScopeSnapshot _snapshotScope(Scope scope) {
    return EvidenceScopeSnapshot(
      id: scope.id,
      label: scope.label,
      description: scope.description,
      isActive: scope.isActive,
      isDisposed: scope.isDisposed,
      subscriptionCount: scope.subscriptionCount,
      timerCount: scope.timerCount,
      listenableBindingCount: scope.listenableBindingCount,
      disposeCallbackCount: scope.disposeCallbackCount,
      bindings: scope.bindings,
      children: _children(scope),
    );
  }

  static List<EvidenceScopeSnapshot> _children(Scope scope) => [
    for (final child in scope.children) _snapshotScope(child),
  ];
}

EvidenceFactLink _link(FactNode node) => EvidenceFactLink(
  label: node.label,
  description: node.description,
  nodeId: node.id,
  isPresent: node.isPresent,
);

String _role(EvidenceScopeBindingKind kind) => switch (kind) {
  EvidenceScopeBindingKind.prove => 'proves',
  EvidenceScopeBindingKind.derive => 'derives',
  EvidenceScopeBindingKind.bind => 'binds',
  _ => 'watches',
};

EvidenceScopeLink _scopeLink(
  Scope scope,
  EvidenceScopeBindingSnapshot binding,
  String role,
) => EvidenceScopeLink(
  scopeId: scope.id,
  scopeLabel: scope.label,
  bindingKind: binding.kind,
  bindingLabel: binding.label,
  isActive: binding.isActive,
  role: role,
);

final class _SnapshotGraph {
  final edges = <EvidenceDerivationEdgeSnapshot>[];
  final dependents = <int, List<EvidenceFactLink>>{};
  final links = <int, List<EvidenceScopeLink>>{};

  List<EvidenceFactLink> dependentsFor(int id) =>
      dependents[id] ?? const <EvidenceFactLink>[];

  List<EvidenceScopeLink> linksFor(int id) =>
      links[id] ?? const <EvidenceScopeLink>[];

  void indexScopes(List<Scope> scopes) {
    for (final scope in scopes) {
      if (scope.isDisposed) continue;
      _indexBindings(scope);
    }
  }

  void _indexBindings(Scope scope) {
    for (final binding in scope.bindings) {
      _indexBinding(scope, binding);
    }
  }

  void _indexBinding(Scope scope, EvidenceScopeBindingSnapshot binding) {
    if (binding.sourceNodeId case final id?) {
      final list = links.putIfAbsent(id, () => <EvidenceScopeLink>[]);
      list.add(_scopeLink(scope, binding, 'watches'));
    }
    if (binding.targetNodeId case final id?) {
      final role = _role(binding.kind);
      final list = links.putIfAbsent(id, () => <EvidenceScopeLink>[]);
      list.add(_scopeLink(scope, binding, role));
    }
  }

  void indexNodes(List<FactNode> nodes) {
    for (final node in nodes) {
      node.refresh();
      _indexDependencies(node);
    }
  }

  void _indexDependencies(FactNode node) {
    for (final dep in node.dependencies) {
      final id = dep.node?.id;
      edges.add(_edge(node, dep, id));
      if (id == null) continue;
      final list = dependents.putIfAbsent(id, () => <EvidenceFactLink>[]);
      list.add(_link(node));
    }
  }

  static EvidenceDerivationEdgeSnapshot _edge(
    FactNode node,
    FactDependencyRef dep,
    int? depNodeId,
  ) => EvidenceDerivationEdgeSnapshot(
    sourceLabel: dep.label,
    sourceNodeId: depNodeId,
    targetLabel: node.label,
    targetNodeId: node.id,
    isPresent: dep.isPresent,
  );
}
