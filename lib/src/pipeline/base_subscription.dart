import 'dart:async';

import 'package:meta/meta.dart';

/// Shared behavior of the subscriptions inside a pipeline.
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
