part of 'package:evidence/src/fact.dart';

// The graph and queue are synchronous and local to the current isolate.
// Check shared ancestors only once per read, even in chains of diamonds.
// Each read starts a new traversal, including for external listenables.
int _walk = 0;
bool _walking = false;

FactReader? _reader;

/// Reads values without adding dependencies to the current rule.
R untracked<R>(R Function() read) =>
    _readUntracked(read, _currentView, _reader);

@pragma('vm:prefer-inline')
R _readUntracked<R>(
  R Function() read,
  _DependentSource<Object?>? view,
  FactReader? previous,
) {
  _currentView = null;
  _reader = null;
  try {
    return read();
  } finally {
    _reader = previous;
    _currentView = view;
  }
}

void _checkWrite() {
  if (_currentView?._usesSnapshots ?? false) {
    throw StateError('Cannot mutate a fact while computing a derived value');
  }
}

bool _present(Object? value) => value != null && value != false;

String _safeState(Object? value) => switch (value) {
  null => 'absent',
  bool flag => flag ? 'true' : 'false',
  Enum item => item.name,
  _ => 'present',
};

FactNode _createNode(_FactSource<Object?> fact, _FactDiagnostics details) =>
    FactNode(
      label: fact.label,
      description: fact.description,
      isDerived: fact.isDerived,
      isComposite: fact.isComposite,
      redactFromTrace: fact.redactFromTrace,

      readValueDescription: () {
        if (!fact._initialized) return 'uncomputed';
        return fact._value == null ? 'absent' : describeValue(fact._value);
      },
      readErrorState: () {
        if (!fact._initialized) return 'uncomputed';
        return _safeState(fact._value);
      },
      readIsPresent: () => fact._initialized && _present(fact._value),

      readIsLive: () => fact._live,
      readListenerCount: () => fact.listenerCount,
      readChangeCount: () => details.changes,
      readLastChangedAt: () => details.lastChange,

      readDependencies: () => fact._inputRefs,
      readConditions: () => fact._conditions,
      readMissingLabel: () => fact._missingLabel,
      readHolders: () => fact.activeHolders,
      readGroundMetas: () => fact._grounds,
      refreshForInspection: () => _refreshForInspection(fact),
    );

void _refreshForInspection(_FactSource<Object?> fact) {
  if (!Evidence.diagnostics.isFull || fact._disposed) return;
  try {
    untracked(fact._refresh);
  } on Object catch (error, stack) {
    // Keep an unreadable fact from breaking the inspector.
    log('Cannot inspect fact', error: error, stackTrace: stack);
  }
}

// Inspecting a fact replaces its compact label with the full metadata.
final class _FactDiagnostics extends _FactLabels {
  _FactDiagnostics(_FactSource<Object?> fact)
    : super(fact.label, fact.description, fact.debugLabel) {
    node = _createNode(fact, this);
    if (fact._disposed) {
      node.dispose();
    } else {
      FactNode.attach(fact, node, registerInInspector: fact._register);
    }
  }

  late final FactNode node;
  int changes = 0;
  DateTime? lastChange;

  void record(_FactSource<Object?> fact, Object? before, Object? after) {
    if (!Evidence.diagnostics.isEnabled || !fact._register) return;
    changes++;
    final now = lastChange = DateTime.now();
    EvidenceRegistry.instance.recordChange(
      node,
      now,
      _safeState(before),
      _safeState(after),
    );
    if (!Evidence.diagnostics.isFull || !TraceLog.global.enabled) return;
    final kind = after == null
        ? TraceEntryKind.factRetracted
        : TraceEntryKind.factChanged;
    TraceLog.global.record(
      kind: kind,
      label: fact.label,
      detail: after ?? 'absent',
      redacted: fact.redactFromTrace,
    );
  }
}
