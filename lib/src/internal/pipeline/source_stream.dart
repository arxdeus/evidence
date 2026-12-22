import 'dart:async';

import 'package:evidence/src/common/bit_flags.dart';
import 'package:evidence/src/common/synchronous_future.dart';
import 'package:evidence/src/internal/pipeline/task_stream.dart';
import 'package:meta/meta.dart';

/// Custom Stream implementation to replace async* generator.
/// Pulls events from TaskStream's queue on demand.
@internal
class SourceStream extends Stream<Object?> {
  SourceStream(this.taskStream);

  final TaskStream taskStream;

  @override
  StreamSubscription<Object?> listen(
    void Function(Object? event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return SourceStreamSubscription(
      taskStream,
      onData,
      onDone,
    );
  }
}

/// Custom StreamSubscription for SourceStream.
@internal
class SourceStreamSubscription implements StreamSubscription<Object?> {
  SourceStreamSubscription(
    this.taskStream,
    this._onData,
    this._onDone,
  ) {
    _drain();
  }

  static const int _canceledBit = 1 << 0;
  static const int _pausedBit = 1 << 1;

  final TaskStream taskStream;
  void Function(Object? event)? _onData;
  void Function()? _onDone;

  int _statusFlag = 0;

  void _drain() {
    final queue = taskStream.eventQueue;
    while (!_statusFlag.hasFlag(_canceledBit | _pausedBit)) {
      if (!taskStream.isActive) return _onDone?.call();
      if (queue.isEmpty) return _waitForEvent();
      final event = queue.removeFirst();
      _onData?.call(event);
    }
  }

  void _waitForEvent() {
    final completer = taskStream.waitingCompleter ??= Completer<void>.sync();
    unawaited(completer.future.then(_onWaitingCompleted));
  }

  void _onWaitingCompleted(void _) => _drain();

  @override
  Future<void> cancel() {
    if (_statusFlag.hasFlag(_canceledBit)) {
      return const SynchronousFuture<void>(null);
    }
    _statusFlag = _statusFlag.setFlag(_canceledBit);
    return const SynchronousFuture<void>(null);
  }

  @override
  void pause([Future<void>? resumeSignal]) {
    if (_statusFlag.hasFlag(_pausedBit | _canceledBit)) return;
    _statusFlag = _statusFlag.setFlag(_pausedBit);
    if (resumeSignal != null) unawaited(resumeSignal.whenComplete(resume));
  }

  @override
  void resume() {
    if (!_statusFlag.hasFlag(_pausedBit)) return;
    _statusFlag = _statusFlag.clearFlag(_pausedBit);
    _drain();
  }

  @override
  bool get isPaused => _statusFlag.hasFlag(_pausedBit);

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
  Future<E> asFuture<E>([E? futureValue]) {
    final completer = Completer<E>();
    final oldOnDone = _onDone;
    _onDone = () {
      oldOnDone?.call();
      completer.complete(futureValue);
    };
    return completer.future;
  }
}
