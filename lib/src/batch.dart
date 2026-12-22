part of 'package:evidence/src/fact.dart';

/// Defers notifications until the outermost batch ends. [Fact.derived] reads
/// see pending writes. [Computed] invalidation happens at flush time.
/// Exceptions do not roll back writes.
@pragma('vm:prefer-inline')
R batch<R>(R Function() action) {
  _batchDepth++;
  try {
    return action();
  } finally {
    if (--_batchDepth == 0) _flushIfReady();
  }
}

List<_FactSource<Object?>?> _newBatchBuffer() =>
    List.filled(_initialBatchCapacity, null, growable: true);

void _enqueueSource(_FactSource<Object?> source) {
  if (_batchCount >= _batchBuffer.length) _batchBuffer.length *= 2;
  _batchBuffer[_batchCount++] = source;
}

void _queueRule(_Rule<Object?> rule) => _invalid.addLast(rule);

void _queueSnapshot(_FactSource<Object?> fact) => _snapshots.addLast(fact);

@pragma('vm:prefer-inline')
void _flushIfReady() {
  if (_batchDepth != 0) return;
  if (_batchCount != 0 || _invalid.isNotEmpty || _snapshots.isNotEmpty) {
    _flushBatch();
  }
}

void _flushInvalidations() {
  if (_invalid.isNotEmpty) _flushBatch();
}

void _flushBatch() {
  _batchDepth++;
  _batchFlushing = true;
  try {
    _drainBatch();
  } on Object {
    _cancelPending();
    rethrow;
  } finally {
    _resetBatch();
  }
}

// Recheck priority after every callback: invalidations come before rules,
// and a snapshot can be delivered only when both queues have settled.
@pragma('vm:prefer-inline')
void _drainBatch() {
  var cursor = 0;
  (Object, StackTrace)? failure;
  while (true) {
    while (cursor < _batchCount) {
      _notifySource(cursor++);
    }
    try {
      if (!_settleNext()) break;
    } on Object catch (error, stack) {
      failure ??= (error, stack);
    }
  }
  if (failure case (final error, final stack)?) {
    Error.throwWithStackTrace(error, stack);
  }
}

void _notifySource(int index) {
  final source = _batchBuffer[index]!;
  _batchBuffer[index] = null;
  source._status &= ~_inBatchBit;
  if (!source._disposed) source._notifySubscribers();
}

@pragma('vm:prefer-inline')
bool _settleNext() {
  if (_invalid.isNotEmpty) {
    _refreshRule();
    return true;
  }
  if (_snapshots.isEmpty) return false;
  _deliverNextSnapshot();
  return true;
}

@pragma('vm:prefer-inline')
void _refreshRule() {
  final rule = _invalid.removeFirst();
  rule._status &= ~_queuedBit;
  if (rule._live && !rule._disposed) rule._refresh();
}

@pragma('vm:prefer-inline')
void _deliverNextSnapshot() {
  final source = _snapshots.removeFirst();
  source._status &= ~_inBatchBit;
  if (!source._disposed) source._deliverSnapshot();
}

void _cancelPending() {
  // Processed slots are null. Discard only the unprocessed tail so those
  // sources can be enqueued again and the count reflects actual usage.
  while (_batchCount > 0) {
    final source = _batchBuffer[_batchCount - 1];
    if (source == null) break;
    _batchBuffer[--_batchCount] = null;
    source._status &= ~_inBatchBit;
  }
  while (_invalid.isNotEmpty) {
    _invalid.removeFirst()._status &= ~_queuedBit;
  }
  while (_snapshots.isNotEmpty) {
    final source = _snapshots.removeFirst();
    source._status &= ~_inBatchBit;
    source._cancelPublication();
  }
}

@pragma('vm:prefer-inline')
void _resetBatch() {
  _batchFlushing = false;
  _batchDepth--;

  // Shortening a growable list does not release its backing array.
  final size = _batchBuffer.length;
  if (size > _initialBatchCapacity * 4 && _batchCount < size ~/ 4) {
    _batchBuffer = _newBatchBuffer();
  }
  _batchCount = 0;
}
