part of 'package:evidence/src/scope/scope.dart';

bool _present(Object? value) => value != null && value != false;

/// Looks inside a scope tree.
///
/// Values, inputs and owners are read from the tree itself, so an application
/// that never inspects it pays nothing.
extension ScopeInspector on Scope {
  /// The identity used by snapshots and traces.
  ScopeId get id => _id;

  /// Diagnostics selected when the root was created.
  Diagnostics get diagnostics => _graph.diagnostics;

  /// The trace history shared by this tree.
  TraceLog get trace => _graph.trace;

  /// The active child scopes.
  List<Scope> get children =>
      List<Scope>.unmodifiable(_resources?.children ?? const <Scope>[]);

  /// The resources this scope would release on disposal.
  ScopeUsage get usage => (
    subscriptions: _resources?.subscriptions?.length ?? 0,
    timers: _resources?.timers?.length ?? 0,
    attachments: _resources?.attachments?.length ?? 0,
    callbacks: _resources?.disposeCallbacks?.length ?? 0,
  );

  /// Describes what this scope is bound to. Empty without full diagnostics.
  List<ScopeBinding> get bindings => List<ScopeBinding>.unmodifiable([
    for (final describe in [...?_resources?.bindings]) describe(),
  ]);

  /// Captures this scope and its descendants.
  ///
  /// Brings lazy rules up to date first. Only full diagnostics record inputs,
  /// checks, bindings and traces.
  GraphSnapshot inspect() {
    final root = _capture();
    final entries = trace.entries;
    if (_parent == null) {
      return GraphSnapshot(
        capturedAt: DateTime.now(),
        root: root,
        trace: entries,
      );
    }
    final ids = {for (final scope in root.branch) scope.id};
    return GraphSnapshot(
      capturedAt: DateTime.now(),
      root: root,
      trace: [
        for (final entry in entries)
          if (ids.contains(entry.scopeId)) entry,
      ],
    );
  }

  /// Describes the whole tree for an error report, without user data.
  ///
  /// Never evaluates a rule and never throws.
  String errorReport() {
    if (!diagnostics.isEnabled) return 'Evidence disabled';
    try {
      return _graph.errors.report([
        for (final scope in _root._branch)
          for (final fact in scope._facts) fact._diagnosed.safeSummary,
      ]);
    } on Object {
      return 'Evidence unavailable';
    }
  }

  /// Forgets the transitions recorded for error reports, for example when
  /// another user signs in.
  void clearErrorHistory() => _graph.errors.clear();

  ScopeSnapshot _capture() => ScopeSnapshot(
    id: id,
    label: label,
    description: description,
    isActive: isActive,
    usage: usage,
    facts: [for (final fact in _facts) fact.inspect()],
    bindings: bindings,
    children: [for (final child in children) child._capture()],
  );

  Scope get _root {
    var root = this;
    while (root._parent != null) {
      root = root._parent!;
    }
    return root;
  }

  Iterable<Scope> get _branch sync* {
    yield this;
    for (final child in children) {
      yield* child._branch;
    }
  }

  Iterable<Fact<Object?>> get _facts =>
      _storage?.facts.toList().reversed ?? const [];
}

/// Looks inside a single fact.
extension FactInspector on Fact<Object?> {
  /// The identity used by snapshots.
  FactId get id => _diagnosed.id;

  /// The number of direct listeners and live dependent rules.
  int get listenerCount {
    var count = 0;
    for (var node = _listeners; node != null; node = node.next) {
      if (!node.removed) count++;
    }
    for (var edge = _firstDependent; edge != null; edge = edge.next) {
      count++;
    }
    return count;
  }

  /// Describes the last computed value, hiding it if the fact is redacted.
  String describeCurrent() {
    if (_failure != null) return 'failed';
    if (!_initialized) return 'uncomputed';
    return describeValue(_value, redacted: _redacted);
  }

  /// Captures this fact, after bringing a lazy rule up to date.
  FactSnapshot inspect() {
    // A rule can be inspected from its own evaluation.
    if (!_status.hasFlag(_runningBit | _disposedBit)) untracked(_refresh);
    return FactSnapshot(
      id: id,
      kind: _kind,
      label: label,
      description: description,
      value: describeCurrent(),
      isPresent: _isPresent,
      listenerCount: listenerCount,
      lastChangedAt: _diagnosed.lastChangedAt,
      error: switch (_failure) {
        final failure? => describeValue(failure.error, redacted: _redacted),
        null => null,
      },
      missing: _missing,
      inputs: List<InputSnapshot>.unmodifiable(_inputs),
      checks: List<CheckSnapshot>.unmodifiable(_checks),
      grounds: List<GroundSnapshot>.unmodifiable(_grounds),
    );
  }

  /// Traces the current value back to its sources.
  ///
  /// Throws a [StateError] without full diagnostics or after disposal.
  Explanation explain() {
    if (!_graph.diagnostics.isFull) {
      throw StateError('Explanations need Diagnostics.full()');
    }
    if (_disposed) throw StateError('Disposed fact: $label');
    return scope._root.inspect().explain(id);
  }
}

/// What the inspector remembers about one fact between changes.
final class _FactDiagnostics {
  _FactDiagnostics(this._fact);

  static final _identifier = RegExp(r'^[A-Za-z_][A-Za-z_]*(?:\.[a-z_]+)*$');

  final Fact<Object?> _fact;
  final id = FactId();
  DateTime? lastChangedAt;

  /// The label, unless it could contain parameters such as a device ID.
  late final String _safeLabel = switch (_fact.label) {
    final label
        when !_fact._redacted &&
            label.length <= 120 &&
            _identifier.hasMatch(label) =>
      label,
    _ => '<private>',
  };

  /// The last observed state in a form that is safe to send in a report.
  String get safeSummary {
    final state = switch (_fact) {
      Fact(_failure: _?) => 'failed',
      Fact(_initialized: false) => 'uncomputed',
      _ => _safeState(_fact._value),
    };
    final suffix = _fact._isCurrent ? '' : ' [cached]';
    return '$_safeLabel = $state$suffix';
  }

  String _safeState(Object? value) => switch (value) {
    _ when _fact._redacted => '<redacted>',
    null => 'absent',
    final bool flag => '$flag',
    final Enum item => item.name,
    _ => 'present',
  };

  void record(Object? before, Object? after) {
    final graph = _fact._graph;
    if (!graph.diagnostics.isEnabled || _fact._private) return;
    final now = lastChangedAt = DateTime.now();
    graph.errors.record(
      _safeLabel,
      now,
      _safeState(before),
      _safeState(after),
    );
    graph.trace.record(
      scopeId: _fact.scope.id,
      kind: after == null
          ? TraceEntryKind.factRetracted
          : TraceEntryKind.factChanged,
      label: _fact.label,
      detail: after,
      redacted: _fact._redacted,
    );
  }
}
