part of 'package:evidence/src/fact.dart';

// The graph and queue are synchronous and local to the current isolate.
int _depth = 0;
bool _flushing = false;
FactReader? _reader;
// Check shared ancestors only once per read, even in chains of diamonds.
// Each read starts a new traversal, including for external listenables.
int _walk = 0;
bool _walking = false;
final _invalid = ListQueue<_Rule<Object?>>();
final _publications = ListQueue<_Publication<Object?>>();

/// Groups synchronous writes. Reads see the latest values, but listeners
/// receive only the final change when the outermost batch ends.
/// Exceptions do not roll back writes.
R batch<R>(R Function() action) {
  _depth++;
  try {
    return action();
  } finally {
    _depth--;
    _flush();
  }
}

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

void _flush() {
  if (_depth != 0 || _flushing || (_invalid.isEmpty && _publications.isEmpty)) {
    return;
  }
  _drainQueues();
}

// Recompute both branches of a diamond before notifying listeners.
// A listener may write to another source, so restore consistency before
// sending the next notification.
void _drainQueues() {
  _flushing = true;
  (Object, StackTrace)? failure;
  try {
    while (_invalid.isNotEmpty || _publications.isNotEmpty) {
      try {
        if (_invalid.isNotEmpty) {
          final next = _invalid.removeFirst();
          next._state = next._state.without(_FactState.queued);
          if (next._live && !next._disposed) next._refresh();
        } else {
          _publications.removeFirst().deliver();
        }
      } on Object catch (error, stack) {
        failure ??= (error, stack);
      }
    }
  } finally {
    _flushing = false;
  }
  if (failure case (final error, final stack)?) {
    Error.throwWithStackTrace(error, stack);
  }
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

// Only nodes with diagnostics enabled need this extra object.
final class _FactDetails {
  _FactDetails(Fact<Object?> fact) {
    node = FactNode(
      label: fact.label,
      description: fact.description,
      isDerived: fact.isDerived,
      isComposite: fact.isComposite,
      redactFromTrace: fact.redactFromTrace,
      readValueDescription: () => !fact._initialized
          ? 'uncomputed'
          : fact._value == null
          ? 'absent'
          : describeValue(fact._value),
      readErrorState: () =>
          fact._initialized ? _safeState(fact._value) : 'uncomputed',
      readIsPresent: () => fact._initialized && _present(fact._value),
      readIsLive: () => fact._live,
      readListenerCount: () => fact.listenerCount,
      readChangeCount: () => changes,
      readLastChangedAt: () => lastChange,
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
    if (Evidence.diagnostics.isFull && TraceLog.global.enabled) {
      TraceLog.global.record(
        kind: after == null
            ? TraceEntryKind.factRetracted
            : TraceEntryKind.factChanged,
        label: fact.label,
        detail: after ?? 'absent',
        redacted: fact.redactFromTrace,
      );
    }
  }
}
