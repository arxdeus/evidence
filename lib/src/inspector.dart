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

/// An immutable snapshot of a live fact for the inspector.
final class EvidenceFactSnapshot implements EvidenceDescribable {
  /// Creates a fact snapshot.
  EvidenceFactSnapshot({
    required this.nodeId,
    required this.label,
    required this.valueDescription,
    required this.isPresent,
    required this.isDerived,
    required this.isComposite,
    required List<String> holders,
    required List<EvidenceCondition> conditions,
    required this.missingLabel,
    required List<String> dependencyLabels,
    this.description,
    this.listenerCount = 0,
    this.changeCount = 0,
    this.lastChangedAt,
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

  /// The number of times the fact has changed.
  final int changeCount;

  /// When the fact last changed.
  final DateTime? lastChangedAt;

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

/// An immutable snapshot of a live effect scope for the inspector.
final class EvidenceScopeSnapshot implements EvidenceDescribable {
  /// Creates a scope snapshot.
  EvidenceScopeSnapshot({
    required this.id,
    required this.label,
    required this.isActive,
    required this.isDisposed,
    required this.subscriptionCount,
    required this.timerCount,
    required this.listenableBindingCount,
    required this.disposeCallbackCount,
    required List<EvidenceScopeSnapshot> children,
    this.description,
    List<EvidenceScopeBindingSnapshot> bindings =
        const <EvidenceScopeBindingSnapshot>[],
  }) : children = List<EvidenceScopeSnapshot>.unmodifiable(children),
       bindings = List<EvidenceScopeBindingSnapshot>.unmodifiable(bindings);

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

  /// The number of facts with a missing required input or an unmet
  /// condition.
  int get issueFactCount => facts.where((fact) => fact.hasIssue).length;

  /// The number of active conditional reactions (`*While*`) across all scopes.
  int get activeReactionCount =>
      _foldScopes(scopes, (s) => s.activeReactionCount);

  /// The total number of conditional reactions (`*While*`) across all scopes.
  int get totalReactionCount =>
      _foldScopes(scopes, (s) => s.totalReactionCount);

  /// The total number of bindings listed in detail across all scopes.
  int get totalBindingCount => _foldScopes(scopes, (s) => s.bindings.length);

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
  EvidenceScopeSnapshot? findScopeById(int scopeId) {
    EvidenceScopeSnapshot? search(List<EvidenceScopeSnapshot> list) {
      for (final scope in list) {
        if (scope.id == scopeId) return scope;
        final nested = search(scope.children);
        if (nested != null) return nested;
      }
      return null;
    }

    return search(scopes);
  }

  /// Returns recent trace entries for [label], newest first.
  List<TraceEntry> traceForLabel(String label, {int limit = 15}) {
    final matched = <TraceEntry>[];
    for (final entry in traceEntries.reversed) {
      if (entry.label == label) {
        matched.add(entry);
        if (matched.length >= limit) break;
      }
    }
    return matched;
  }

  /// Builds a plain-text diagnostic report for copying.
  String toDiagnosticReport() {
    final buffer = StringBuffer()
      ..writeln('Evidence Snapshot @ ${capturedAt.toIso8601String()}')
      ..writeln(
        'Facts: ${facts.length} '
        '(present: $presentFactCount, derived: $derivedFactCount, '
        'composite: $compositeFactCount, issues: $issueFactCount)',
      )
      ..writeln('Derivation edges: ${edges.length}')
      ..writeln(
        'Active scopes: $activeScopeCount '
        '(reactions: $activeReactionCount/$totalReactionCount, '
        'subs: $totalSubscriptions, timers: $totalTimers, '
        'bindings: $totalListenableBindings)',
      )
      ..writeln('Trace: ${traceEntries.length} / $traceCapacity')
      ..writeln();

    final issues = facts.where((fact) => fact.hasIssue).toList();
    if (issues.isNotEmpty) {
      buffer.writeln('--- Issues (${issues.length}) ---');
      for (final fact in issues) {
        final failed = fact.conditions
            .where((c) => !c.isSatisfied)
            .map((c) => c.name)
            .join(', ');
        final detail = fact.missingLabel != null
            ? 'missing: ${fact.missingLabel}'
            : 'failed: $failed';
        buffer.writeln('! ${fact.label} = ${fact.valueDescription} ($detail)');
      }
      buffer.writeln();
    }

    final activeFacts = facts.where((fact) => fact.changeCount > 0).toList()
      ..sort((a, b) => b.changeCount.compareTo(a.changeCount));
    if (activeFacts.isNotEmpty) {
      buffer.writeln('--- Top active facts ---');
      for (final fact in activeFacts.take(10)) {
        buffer.writeln(
          '- ${fact.label}: Δ=${fact.changeCount} subs=${fact.listenerCount} '
          'val=${fact.valueDescription}',
        );
      }
      buffer.writeln();
    }

    buffer.writeln('--- Scopes ---');
    for (final scope in scopes) {
      _writeScope(buffer, scope, 0);
    }
    buffer.writeln('\n--- Facts ---');
    for (final fact in facts) {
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
    return buffer.toString();
  }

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
      if (out.length >= 128 * 1024) {
        out.writeln('[facts truncated]');
        break;
      }
      out.writeln(
        '#${node.id} ${node.errorLabel} = ${_safeState(node, node.errorState)}'
        '${node.isLive ? '' : ' [cached]'} changes=${node.changeCount}',
      );
    }
    out.writeln('Recent changes (${_changes.length}, oldest first, UTC)');
    for (final change in _changes) {
      out.writeln(
        '${change.at.toUtc().toIso8601String()} #${change.id} '
        '${change.label}: ${change.before} -> ${change.after}',
      );
    }
    return out.toString();
  }

  /// Registers a weak reference to a fact node.
  void registerNode(FactNode node) {
    if (!Evidence.diagnostics.isEnabled) return;
    _nodes[node.id] = WeakReference<FactNode>(node);
    if (_nodes.length >= _nodesPruneThreshold) {
      _pruneNodes();
      _nodesPruneThreshold = math.max(
        _initialPruneThreshold,
        _nodes.length * 2,
      );
    }
  }

  /// Removes the reference to fact node [nodeId] from the registry.
  void unregisterNode(int nodeId) {
    _nodes.remove(nodeId);
  }

  /// Registers a weak reference to effect scope [scope] under [scopeId].
  void registerScope(int scopeId, Scope scope) {
    if (!Evidence.diagnostics.isFull) return;
    _scopes[scopeId] = WeakReference<Scope>(scope);
    if (_scopes.length >= _scopesPruneThreshold) {
      _pruneScopes();
      _scopesPruneThreshold = math.max(
        _initialPruneThreshold,
        _scopes.length * 2,
      );
    }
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
    final childScopeIds = <int>{};
    for (final scope in liveScopes) {
      for (final child in scope.children) {
        childScopeIds.add(child.id);
      }
    }

    final factSnapshots = <EvidenceFactSnapshot>[];
    final edges = <EvidenceDerivationEdgeSnapshot>[];
    final dependentsByNodeId = <int, List<EvidenceFactLink>>{};
    final scopeLinksByNodeId = <int, List<EvidenceScopeLink>>{};

    for (final scope in liveScopes) {
      if (scope.isDisposed) continue;
      for (final binding in scope.bindings) {
        if (binding.sourceNodeId case final sourceId?) {
          scopeLinksByNodeId
              .putIfAbsent(sourceId, () => <EvidenceScopeLink>[])
              .add(
                EvidenceScopeLink(
                  scopeId: scope.id,
                  scopeLabel: scope.label,
                  bindingKind: binding.kind,
                  bindingLabel: binding.label,
                  isActive: binding.isActive,
                  role: 'watches',
                ),
              );
        }
        if (binding.targetNodeId case final targetId?) {
          final role = switch (binding.kind) {
            EvidenceScopeBindingKind.prove => 'proves',
            EvidenceScopeBindingKind.derive => 'derives',
            EvidenceScopeBindingKind.bind => 'binds',
            _ => 'watches',
          };
          scopeLinksByNodeId
              .putIfAbsent(targetId, () => <EvidenceScopeLink>[])
              .add(
                EvidenceScopeLink(
                  scopeId: scope.id,
                  scopeLabel: scope.label,
                  bindingKind: binding.kind,
                  bindingLabel: binding.label,
                  isActive: binding.isActive,
                  role: role,
                ),
              );
        }
      }
    }

    for (final node in liveNodes) {
      node.refresh();
      for (final dep in node.dependencies) {
        final depNodeId = dep.node?.id;
        edges.add(
          EvidenceDerivationEdgeSnapshot(
            sourceLabel: dep.label,
            sourceNodeId: depNodeId,
            targetLabel: node.label,
            targetNodeId: node.id,
            isPresent: dep.isPresent,
          ),
        );
        if (depNodeId != null) {
          dependentsByNodeId
              .putIfAbsent(depNodeId, () => <EvidenceFactLink>[])
              .add(
                EvidenceFactLink(
                  label: node.label,
                  description: node.description,
                  nodeId: node.id,
                  isPresent: node.isPresent,
                ),
              );
        }
      }
    }

    for (final node in liveNodes) {
      final deps = node.dependencies;
      final groundSnapshots = _snapshotGrounds(node, <int>{node.id});
      factSnapshots.add(
        EvidenceFactSnapshot(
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
          grounds: groundSnapshots,
          dependencies: <EvidenceFactLink>[
            for (final dep in deps)
              EvidenceFactLink(
                label: dep.label,
                description: dep.description,
                nodeId: dep.node?.id,
                isPresent: dep.isPresent,
              ),
          ],
          dependentLinks:
              dependentsByNodeId[node.id] ?? const <EvidenceFactLink>[],
          boundScopes:
              scopeLinksByNodeId[node.id] ?? const <EvidenceScopeLink>[],
        ),
      );
    }

    factSnapshots.sort((a, b) => a.label.compareTo(b.label));

    final rootScopes = <EvidenceScopeSnapshot>[
      for (final scope in liveScopes)
        if (!childScopeIds.contains(scope.id) &&
            scope.parent == null &&
            !scope.isDisposed)
          _snapshotScope(scope),
    ]..sort((a, b) => a.label.compareTo(b.label));

    return EvidenceWorldSnapshot(
      capturedAt: DateTime.now(),
      facts: factSnapshots,
      scopes: rootScopes,
      edges: edges,
      traceEntries: traceLog.entries,
      traceEnabled: traceLog.enabled,
      traceCapacity: traceLog.capacity,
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
    if (!Evidence.diagnostics.isFull) {
      throw StateError(
        'Configure Diagnostics.full() before creating the graph',
      );
    }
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
    final dependents = <EvidenceFactLink>[];
    for (final candidate in liveNodes) {
      if (candidate.id == node.id) continue;
      for (final dep in candidate.dependencies) {
        if (dep.node?.id == node.id) {
          dependents.add(
            EvidenceFactLink(
              label: candidate.label,
              description: candidate.description,
              nodeId: candidate.id,
              isPresent: candidate.isPresent,
            ),
          );
          break;
        }
      }
    }
    final boundScopes = <EvidenceScopeLink>[];
    for (final scope in liveScopes) {
      if (scope.isDisposed) continue;
      for (final binding in scope.bindings) {
        if (binding.sourceNodeId == node.id) {
          boundScopes.add(
            EvidenceScopeLink(
              scopeId: scope.id,
              scopeLabel: scope.label,
              bindingKind: binding.kind,
              bindingLabel: binding.label,
              isActive: binding.isActive,
              role: 'watches',
            ),
          );
        }
        if (binding.targetNodeId == node.id) {
          final role = switch (binding.kind) {
            EvidenceScopeBindingKind.prove => 'proves',
            EvidenceScopeBindingKind.derive => 'derives',
            EvidenceScopeBindingKind.bind => 'binds',
            _ => 'watches',
          };
          boundScopes.add(
            EvidenceScopeLink(
              scopeId: scope.id,
              scopeLabel: scope.label,
              bindingKind: binding.kind,
              bindingLabel: binding.label,
              isActive: binding.isActive,
              role: role,
            ),
          );
        }
      }
    }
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
      grounds: _snapshotGrounds(node, <int>{node.id}),
      dependencies: <EvidenceFactLink>[
        for (final dep in deps)
          EvidenceFactLink(
            label: dep.label,
            description: dep.description,
            nodeId: dep.node?.id,
            isPresent: dep.isPresent,
          ),
      ],
      dependentLinks: dependents,
      boundScopes: boundScopes,
    );
  }

  List<EvidenceFactGroundSnapshot> _snapshotGrounds(
    FactNode node,
    Set<int> visited,
  ) {
    final metas = node.groundMetas;
    if (metas.isEmpty) return const <EvidenceFactGroundSnapshot>[];
    return <EvidenceFactGroundSnapshot>[
      for (final meta in metas)
        EvidenceFactGroundSnapshot(
          reason: meta.reason,
          description: meta.description,
          isActive: meta.isActive,
          isDerivation: meta.isDerivation,
          valueDescription: meta.valueDescription,
          derivationProvenance: meta.derivationNode == null
              ? null
              : _buildProvenance(meta.derivationNode!, Set<int>.of(visited)),
        ),
    ];
  }

  ProvenanceNode _buildProvenance(FactNode node, Set<int> visited) {
    node.refresh();
    final cycle = !visited.add(node.id);
    final children = <ProvenanceNode>[];
    final groundSnapshots = cycle
        ? const <EvidenceFactGroundSnapshot>[]
        : _snapshotGrounds(node, visited);
    if (!cycle) {
      for (final dep in node.dependencies) {
        final depNode = dep.node;
        if (depNode != null) {
          children.add(_buildProvenance(depNode, visited));
        } else {
          children.add(
            ProvenanceNode(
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
            ),
          );
        }
      }
      visited.remove(node.id);
    }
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

  static EvidenceScopeSnapshot _snapshotScope(Scope scope) =>
      EvidenceScopeSnapshot(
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
        children: <EvidenceScopeSnapshot>[
          for (final child in scope.children) _snapshotScope(child),
        ],
      );
}
