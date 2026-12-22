import 'dart:async';
import 'dart:collection';

import 'package:evidence/src/internal/pipeline/single_event_stream.dart';
import 'package:evidence/src/internal/pipeline/source_stream.dart';
import 'package:evidence/src/pipeline.dart';
import 'package:meta/meta.dart';

/// Internal stream wrapper for processing pipeline tasks.
@internal
class TaskStream {
  TaskStream({required this.transformer}) {
    _initializeProcessing();
  }

  final EventTransformer<Object?, Object?> transformer;
  final ListQueue<PipelineEventContext> eventQueue =
      ListQueue<PipelineEventContext>();
  // Use Set for O(1) removal instead of List O(n)
  final Set<PipelineEventContext> _activeEvents = {};
  late final void Function(PipelineEventContext) _removeActiveEvent =
      _activeEvents.remove;
  Completer<void>? waitingCompleter;
  bool isActive = true;
  bool _isDisposed = false;
  late final StreamSubscription<Object?> _subscription;

  @pragma('vm:prefer-inline')
  void _initializeProcessing() {
    final sourceStream = SourceStream(this);
    final processedStream = transformer(sourceStream, _processEvent);
    _subscription = processedStream.listen(
      null, // Results are handled in SinglePipelineEventSubscription
      cancelOnError: false,
      onDone: _handleDone,
    );
  }

  @pragma('vm:prefer-inline')
  void _handleDone() {
    isActive = false;
    _cancelActiveEvents();
    _completeWaitingCompleter();
  }

  @pragma('vm:prefer-inline')
  void _completeWaitingCompleter() {
    final completer = waitingCompleter;
    if (completer != null && !completer.isCompleted) {
      waitingCompleter = null;
      completer.complete();
    }
  }

  @pragma('vm:prefer-inline')
  void _cancelActiveEvents() {
    final activeEvents = _activeEvents;
    if (activeEvents.isEmpty) return;
    // Iterate directly over Set without copying
    for (final event in activeEvents) {
      event.cancel();
    }
    activeEvents.clear();
  }

  @pragma('vm:prefer-inline')
  Stream<Object?> _processEvent(Object? event) {
    if (event case final PipelineEventContext context) {
      _activeEvents.add(context);
      return SinglePipelineEventStream(context, _removeActiveEvent);
    }
    return const Stream<Object?>.empty();
  }

  @pragma('vm:prefer-inline')
  void add(PipelineEventContext event) {
    // Optimize: check _isDisposed first (most common case)
    if (_isDisposed || !isActive) {
      // Event never enters the stream; resolve its completer so the future
      // returned by Pipeline.run does not hang.
      unawaited(event.completeCancelled());
      return;
    }

    eventQueue.add(event);
    _completeWaitingCompleter();
  }

  /// Disposes the task stream.
  ///
  /// If [force] is `true`, all events become inactive immediately.
  /// If [force] is `false`, new events are prevented and the method waits
  /// for all active events to complete.
  Future<void> dispose({bool force = false}) async {
    if (_isDisposed && (!force || !isActive)) return;
    _isDisposed = true;

    if (force) _discardEvents();
    if (force || (eventQueue.isEmpty && _activeEvents.isEmpty)) {
      await _stop();
      return;
    }

    final futures = eventQueue
        .map((e) => e.completer.future)
        .followedBy(_activeEvents.map((e) => e.completer.future));
    _completeWaitingCompleter();
    try {
      await Future.wait(futures);
    } on Object {
      // Each error is already delivered to its run caller.
      if (!isActive) return;
    }
    // A forced shutdown may already have cancelled the subscription.
    if (isActive) await _stop();
  }

  Future<void> _stop() {
    isActive = false;
    _completeWaitingCompleter();
    return _subscription.cancel();
  }

  void _discardEvents() {
    isActive = false;
    final queue = eventQueue;
    for (var remaining = queue.length; remaining > 0; remaining--) {
      queue.removeFirst().discardQueued();
    }
    _cancelActiveEvents();
  }
}
