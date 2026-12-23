import 'dart:async';
import 'dart:collection';

import 'package:meta/meta.dart';

/// The result of a cancellation that has nothing to wait for.
///
/// Shared, because creating a future costs more than the cancellation itself.
@internal
final Future<void> canceled = Zone.root.run(Future<void>.value);

/// Shared behavior of the subscriptions of this package.
///
/// Holds the callbacks and implements nested pauses: every [pause] must be
/// matched by one [resume]. Nothing is allocated until the first pause. The
/// streams never emit errors, so an error handler is ignored.
@internal
mixin BaseSubscription<T> implements StreamSubscription<T> {
  /// The current data callback.
  @protected
  void Function(T data)? dataHandler;

  /// The current done callback.
  @protected
  void Function()? doneHandler;

  _Pause? _innermostPause;

  /// Whether the subscription can no longer deliver events.
  @protected
  bool get isCanceled;

  /// Called after the outermost pause has been released.
  @protected
  void handleResume();

  @override
  void onData(void Function(T data)? handleData) => dataHandler = handleData;

  @override
  void onDone(void Function()? handleDone) => doneHandler = handleDone;

  @override
  void onError(Function? handleError) {}

  @override
  @pragma('vm:prefer-inline')
  bool get isPaused => _innermostPause != null;

  @override
  void pause([Future<void>? resumeSignal]) {
    if (isCanceled) return;
    _innermostPause = _Pause(_innermostPause);
    if (resumeSignal != null) unawaited(resumeSignal.whenComplete(resume));
  }

  @override
  void resume() {
    final pause = _innermostPause;
    if (pause == null || isCanceled) return;
    _innermostPause = pause.outer;
    if (!isPaused) handleResume();
  }

  @override
  Future<E> asFuture<E>([E? futureValue]) {
    if (isCanceled) return Future<E>.value(futureValue);
    final completer = Completer<E>();
    final done = doneHandler;
    doneHandler = () {
      done?.call();
      completer.complete(futureValue);
    };
    return completer.future;
  }
}

/// One unmatched pause request, linked to the request that encloses it.
final class _Pause {
  const _Pause(this.outer);

  final _Pause? outer;
}

/// A broadcast stream over [_source], a fact or an event.
///
/// Streams over the same source are equal, because a `StreamBuilder` must not
/// subscribe again on every build.
@internal
@immutable
final class SyncStream<T> extends Stream<T> {
  /// Creates a stream that listens through [_subscribe].
  const SyncStream(this._source, this._subscribe);

  final Object _source;
  final SyncSubscription<T> Function(void Function(T data)? onData) _subscribe;

  @override
  bool get isBroadcast => true;

  @override
  StreamSubscription<T> listen(
    void Function(T data)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _subscribe(onData);

  @override
  bool operator ==(Object other) =>
      other is SyncStream && identical(other._source, _source);

  @override
  int get hashCode => identityHashCode(_source);
}

/// Delivers events synchronously, in the zone of the listener.
///
/// Holds them back during a pause. The sources of these subscriptions never
/// end, so `onDone` is never called.
@internal
abstract base class SyncSubscription<T> with BaseSubscription<T> {
  /// Creates a subscription that calls [onData].
  SyncSubscription(void Function(T data)? onData) {
    dataHandler = onData;
  }

  final Zone _zone = Zone.current;

  /// The events of a pause. Stays until the last one is delivered, so that new
  /// events queue behind it.
  ListQueue<T>? _held;

  /// Leaves the source. Called once.
  @protected
  void detach();

  /// Delivers [data] now or after the pause.
  @pragma('vm:prefer-inline')
  void add(T data) {
    if (_held == null && !isPaused) return _deliver(data);
    (_held ??= ListQueue()).add(data);
  }

  void _deliver(T data) {
    final handler = dataHandler;
    if (handler == null) return;
    if (!identical(Zone.current, _zone)) {
      return _zone.runUnaryGuarded(handler, data);
    }
    try {
      handler(data);
    } on Object catch (error, stack) {
      _zone.handleUncaughtError(error, stack);
    }
  }

  @override
  void handleResume() {
    if (_held != null) _zone.scheduleMicrotask(_deliverHeld);
  }

  void _deliverHeld() {
    while (!isPaused) {
      final held = _held;
      if (held == null) return;
      final data = held.removeFirst();
      if (held.isEmpty) _held = null;
      _deliver(data);
    }
  }

  @override
  Future<void> cancel() {
    if (!isCanceled) {
      detach();
      dataHandler = null;
      doneHandler = null;
      _innermostPause = null;
      _held = null;
    }
    return canceled;
  }
}
