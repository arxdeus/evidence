part of 'package:evidence/src/fact.dart';

/// Bit flags for _ReactiveSource status.
const int _disposedBit = 1 << 0;
const int _notifyingBit = 1 << 1;
const int _inBatchBit = 1 << 2;

/// Bit flags for Computed view state.
///
/// These live in the same `_status` field as the _ReactiveSource flags above
/// (single int per object, single load on the hot paths), so their bit
/// positions must not overlap.
const int _dirtyBit = 1 << 3;
const int _runningBit = 1 << 4;
const int _forceBit = 1 << 5;
const int _hasValueBit = 1 << 6;

const int _keepAliveBit = 1 << 7;
const int _redactedBit = 1 << 8;
const int _unregisteredBit = 1 << 9;
const int _queuedBit = 1 << 10;
const int _pruneBit = 1 << 11;

/// Rule currently recording reads, or null outside an evaluation.
_DependentSource<Object?>? _currentView;

/// Only the current evaluation needs a tail to append new inputs in O(1).
/// Nested rules save and restore this cursor along with [_currentView].
_DependencyNode? _inputTail;

// The batch queues are reused across flushes in this isolate.
int _batchDepth = 0;
bool _batchFlushing = false;

const int _initialBatchCapacity = 64;
List<_FactSource<Object?>?> _batchBuffer = _newBatchBuffer();
int _batchCount = 0;
final _invalid = ListQueue<_Rule<Object?>>();
final _snapshots = ListQueue<_FactSource<Object?>>();
