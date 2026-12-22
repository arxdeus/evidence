import 'dart:async';

import 'package:evidence/src/common/bit_flags.dart';
import 'package:evidence/src/common/synchronous_future.dart';
import 'package:evidence/src/pipeline.dart' show PipelineEventContext;
import 'package:meta/meta.dart';

/// Stream implementation that allows us to detect cancellation without
/// relying on [StreamController].
@internal
class SinglePipelineEventStream extends Stream<Object?> {
  SinglePipelineEventStream(this.event, this.onStreamClosed);

  final PipelineEventContext event;
  final void Function(PipelineEventContext event) onStreamClosed;

  @override
  StreamSubscription<Object?> listen(
    void Function(Object? event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => SinglePipelineEventSubscription(
    event,
    onStreamClosed,
    onData,
    onDone,
  );
}

@internal
class SinglePipelineEventSubscription implements StreamSubscription<Object?> {
  SinglePipelineEventSubscription(
    this.event,
    this.onStreamClosed,
    this._onData,
    this._onDone,
  ) {
    _taskFuture = _run();
  }

  static const int _canceledBit = 1 << 0;
  static const int _pausedBit = 1 << 1;
  static const int _closedBit = 1 << 2;
  static const int _didCallDoneBit = 1 << 3;
  static const int _asFutureCompletedBit = 1 << 4;

  final PipelineEventContext event;
  final void Function(PipelineEventContext event) onStreamClosed;
  void Function(Object? event)? _onData;
  void Function()? _onDone;

  int _statusFlag = 0;
  Completer<void>? _resumeCompleter;
  Future<void>? _taskFuture;
  // Late asFuture calls must see the same outcome as pending calls, even
  // after the subscription has closed and left the active event set.
  Object? _lastData;
  Object? _lastError;
  StackTrace? _lastStackTrace;
  // Lazy initialization - most events don't use asFuture
  List<AsFutureRequest<Object?>>? _asFutureRequests;

  Future<Object?> _startTask() {
    try {
      return event.task(event);
    } on Object catch (error, stackTrace) {
      // Let Pipeline.run return its future before reporting a sync throw.
      return Future<Object?>.error(error, stackTrace);
    }
  }

  Future<void> _run() async {
    try {
      final result = await _startTask();
      if (!_forwardResult(result)) return;

      if (isPaused) await _waitForResume();
      if (_statusFlag.hasFlag(_canceledBit)) return;
      _onData?.call(result);
      _invokeDoneHandlerIfNeeded();
      _completeAsFutureWithSuccess();
    } on Object catch (error, stackTrace) {
      _forwardError(error, stackTrace);
    } finally {
      _closeStream();
    }
  }

  Future<void> _waitForResume() =>
      (_resumeCompleter ??= Completer<void>()).future;

  bool _forwardResult(Object? result) {
    // Snapshot before completing the synchronous caller, which can cancel.
    final emit = !_statusFlag.hasFlag(_canceledBit) && event.isActive;
    final completer = event.completer;
    if (!completer.isCompleted) completer.complete(result);
    if (emit) _lastData = result;
    return emit;
  }

  void _forwardError(Object error, StackTrace stackTrace) {
    final completer = event.completer;
    if (!completer.isCompleted) completer.completeError(error, stackTrace);
    if (_statusFlag.hasFlag(_canceledBit) || !event.isActive) {
      _invokeDoneHandlerIfNeeded();
      return;
    }
    _completeWithError(error, stackTrace);
  }

  @pragma('vm:prefer-inline')
  void _invokeDoneHandlerIfNeeded() {
    final statusFlag = _statusFlag;
    if (statusFlag.hasFlag(_didCallDoneBit)) return;
    // Don't call onDone if subscription is canceled
    if (statusFlag.hasFlag(_canceledBit)) return;
    _statusFlag = statusFlag.setFlag(_didCallDoneBit);
    _onDone?.call();
  }

  void _completeWithError(Object error, StackTrace stackTrace) {
    _lastError = error;
    _lastStackTrace = stackTrace;
    // Keep subscription errors from stopping the pipeline.
    try {
      if (isPaused) _completeResumeCompleter();
      _completeAsFutureWithError(error, stackTrace);
    } on Object catch (error, stackTrace) {
      Zone.current.handleUncaughtError(error, stackTrace);
    }
  }

  @pragma('vm:prefer-inline')
  void _closeStream() {
    var statusFlag = _statusFlag;
    if (statusFlag.hasFlag(_closedBit)) return;
    _statusFlag = statusFlag = statusFlag.setFlag(_closedBit);

    final evt = event;
    onStreamClosed(evt);

    if (!statusFlag.hasFlag(_canceledBit) &&
        !evt.completer.isCompleted &&
        evt.isActive) {
      evt.cancel();
    }
    if (_lastError == null) {
      _completeAsFutureWithSuccess();
    }
    // Always call onDone when stream closes to store completion to asyncExpand
    _invokeDoneHandlerIfNeeded();
    _completeResumeCompleter();
  }

  @override
  Future<void> cancel() {
    final statusFlag = _statusFlag;
    if (statusFlag.hasFlag(_canceledBit)) {
      return _taskFuture ?? const SynchronousFuture<void>(null);
    }
    _statusFlag = statusFlag.setFlag(_canceledBit);
    event.cancel();
    _completeResumeCompleter();
    return _taskFuture ?? const SynchronousFuture<void>(null);
  }

  @override
  void onData(void Function(Object? event)? handleData) {
    _onData = handleData;
  }

  @override
  void onError(Function? handleError) {}

  @override
  void onDone(void Function()? handleDone) {
    _onDone = handleDone;
  }

  @override
  void pause([Future<void>? resumeSignal]) {
    final statusFlag = _statusFlag;
    if (statusFlag.hasFlag(_pausedBit | _canceledBit)) return;
    _statusFlag = statusFlag.setFlag(_pausedBit);
    if (resumeSignal != null) unawaited(resumeSignal.whenComplete(resume));
  }

  @override
  void resume() {
    final statusFlag = _statusFlag;
    if (!statusFlag.hasFlag(_pausedBit)) return;
    _statusFlag = statusFlag.clearFlag(_pausedBit);
    _completeResumeCompleter();
  }

  @pragma('vm:prefer-inline')
  void _completeResumeCompleter() {
    final resumeCompleter = _resumeCompleter;
    if (resumeCompleter != null) {
      _resumeCompleter = null;
      resumeCompleter.complete();
    }
  }

  @override
  bool get isPaused => _statusFlag.hasFlag(_pausedBit);

  @override
  Future<E> asFuture<E>([E? futureValue]) {
    if (_statusFlag.hasFlag(_asFutureCompletedBit)) {
      return _completedFuture<E>(futureValue);
    }
    final request = AsFutureRequest<E>(
      futureValue: futureValue,
      completer: Completer<E>.sync(),
    );
    (_asFutureRequests ??= []).add(request);
    return request.completer.future;
  }

  Future<E> _completedFuture<E>(E? futureValue) {
    final error = _lastError;
    if (error != null) return Future<E>.error(error, _lastStackTrace);
    return switch (futureValue ?? _lastData) {
      final E value => SynchronousFuture<E>(value),
      _ => Future<E>.error(TypeError()),
    };
  }

  void _completeAsFutureWithSuccess() {
    final statusFlag = _statusFlag;
    if (statusFlag.hasFlag(_asFutureCompletedBit)) return;
    _statusFlag = statusFlag.setFlag(_asFutureCompletedBit);
    final requests = _asFutureRequests;
    if (requests == null || requests.isEmpty) return;
    final length = requests.length;
    final lastData = _lastData;
    // Use indexed loop for better performance
    for (var index = 0; index < length; index++) {
      requests[index].completeSuccess(lastData);
    }
    requests.clear();
  }

  void _completeAsFutureWithError(Object error, StackTrace stackTrace) {
    final statusFlag = _statusFlag;
    if (statusFlag.hasFlag(_asFutureCompletedBit)) return;
    _statusFlag = statusFlag.setFlag(_asFutureCompletedBit);
    final requests = _asFutureRequests;
    if (requests == null || requests.isEmpty) return;
    final length = requests.length;
    // Use indexed loop for better performance
    for (var index = 0; index < length; index++) {
      requests[index].completeError(error, stackTrace);
    }
    requests.clear();
  }
}

@internal
final class AsFutureRequest<E> {
  AsFutureRequest({required this.futureValue, required this.completer});

  final Completer<E> completer;
  final E? futureValue;

  @pragma('vm:prefer-inline')
  void completeSuccess(Object? lastData) {
    if (completer.isCompleted) return;
    if (futureValue ?? lastData case final E value) {
      completer.complete(value);
    } else {
      completer.completeError(TypeError());
    }
  }

  @pragma('vm:prefer-inline')
  void completeError(Object error, StackTrace stackTrace) {
    if (completer.isCompleted) return;
    completer.completeError(error, stackTrace);
  }
}
