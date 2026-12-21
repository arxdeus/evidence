part of 'package:evidence/src/fact.dart';

// The graph and queue are synchronous and local to the current isolate.
// Check shared ancestors only once per read, even in chains of diamonds.
// Each read starts a new traversal, including for external listenables.
int _walk = 0;
bool _walking = false;

int _batchDepth = 0;

/// Defers notifications until the outermost batch ends. Reads see all writes.
/// Exceptions do not roll back writes.
R batch<R>(R Function() action) {
  _batchDepth++;
  try {
    return action();
  } finally {
    _batchDepth--;
    _flush();
  }
}

FactReader? _reader;

/// Reads values without adding dependencies to the current rule.
R untracked<R>(R Function() read) {
  final previous = _reader;
  _reader = null;
  try {
    return read();
  } finally {
    _reader = previous;
  }
}

void _checkWrite() {
  if (_reader != null) {
    throw StateError('Cannot mutate a fact while computing a derived value');
  }
}

bool _flushing = false;
final _invalid = ListQueue<_Rule<Object?>>();
final _publications = ListQueue<_Publication<Object?>>();

void _flush() {
  if (_batchDepth != 0 || _flushing) return;
  if (_invalid.isEmpty && _publications.isEmpty) return;
  _drainQueues();
}

// Recompute both branches of a diamond before notifying listeners.
// A listener may write to another source, so restore consistency before
// sending the next notification.
void _drainQueues() {
  _flushing = true;
  try {
    _processPending();
  } finally {
    _flushing = false;
  }
}

void _processPending() {
  (Object, StackTrace)? failure;
  while (_invalid.isNotEmpty || _publications.isNotEmpty) {
    try {
      _processNext();
    } on Object catch (error, stack) {
      failure ??= (error, stack);
    }
  }
  if (failure case (final error, final stack)?) {
    Error.throwWithStackTrace(error, stack);
  }
}

void _processNext() {
  if (_invalid.isEmpty) return _publications.removeFirst().deliver();
  final next = _invalid.removeFirst();
  next._state = next._state.without(_FactState.queued);
  if (next._live && !next._disposed) next._refresh();
}

final class _Publication<T> {
  _Publication(this.source, this.before) : revision = source._revision;
  final Fact<T> source;
  final T before;
  final int revision;

  void deliver() {
    if (!identical(source._pending, this)) return;
    source._pending = null;
    if (source._revision == revision || !source._same(before, source._value)) {
      source._notify();
    }
  }
}

bool _present(Object? value) => value != null && value != false;

String _safeState(Object? value) => switch (value) {
  null => 'absent',
  bool flag => flag ? 'true' : 'false',
  Enum item => item.name,
  _ => 'present',
};

FactNode _createNode(Fact<Object?> fact, _FactDetails details) => FactNode(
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

  readDependencies: () => fact._dependencies,
  readConditions: () => fact._conditions,
  readMissingLabel: () => fact._missingLabel,
  readHolders: () => fact.activeHolders,
  readGroundMetas: () => fact._grounds,
  refreshForInspection: () {
    if (!Evidence.diagnostics.isFull || fact._disposed) return;
    try {
      untracked(fact._refresh);
    } on Object catch (error, stack) {
      // Expose errors on read without breaking the inspector.
      log('Cannot inspect fact', error: error, stackTrace: stack);
    }
  },
);

// Only nodes with diagnostics enabled need this extra object.
final class _FactDetails {
  _FactDetails(Fact<Object?> fact) {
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

  void record(Fact<Object?> fact, Object? before, Object? after) {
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
