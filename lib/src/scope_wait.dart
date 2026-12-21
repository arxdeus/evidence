part of 'package:evidence/src/scope.dart';

// One cancellation handle is shared by the scope, the key and the timeout.
// A synchronous source may complete the wait before it returns its cleanup.
final class _ScopeWait {
  _ScopeWait(this.scope, this.key, this.onError);

  final Scope scope;
  final Object? key;
  final void Function(Object, StackTrace)? onError;
  final _result = Completer<bool>();
  Timer? _timer;
  void Function()? _unsubscribe;

  void cancel() => _finish(false);

  Future<bool> start(
    Duration? timeout, {
    required bool elapsed,
    void Function() Function(_ScopeWait)? subscribe,
  }) {
    (scope._disposeCallbacks ??= []).add(cancel);
    if (key case final waitKey?) _replaceKey(waitKey);
    if (_result.isCompleted) return _result.future;
    try {
      _unsubscribe = subscribe?.call(this);
      _arm(timeout, elapsed);
    } on Object catch (error, stack) {
      _fail(error, stack);
    }
    return _result.future;
  }

  void _replaceKey(Object key) {
    final previous = scope._waits?[key];
    (scope._waits ??= {})[key] = this;
    previous?.cancel();
  }

  void _arm(Duration? timeout, bool elapsed) {
    if (_result.isCompleted) {
      _unsubscribe?.call();
      return;
    }
    if (timeout == null) return;
    if (timeout <= Duration.zero) return _finish(elapsed);
    _timer = scope._delay(timeout, () => _finish(elapsed), trackBinding: false);
  }

  void _finish(bool matched) {
    if (_result.isCompleted) return;
    _result.complete(matched && scope.isActive);
    scope._disposeCallbacks?.remove(cancel);
    if (key != null && identical(scope._waits?[key], this)) {
      scope._waits?.remove(key);
    }
    final timer = _timer;
    if (timer != null) {
      timer.cancel();
      scope._timers?.remove(timer);
    }
    _unsubscribe?.call();
  }

  void _fail(Object error, StackTrace stack) {
    if (_result.isCompleted) return;
    _finish(false);
    onError?.call(error, stack);
  }

  void Function() listenValue<T>(
    ValueListenable<T> source,
    bool Function(T) matches,
  ) {
    void check() => _checkValue(source, matches);
    void remove() => source.removeListener(check);
    source.addListener(check);
    (scope._listenableCleanups ??= []).add(remove);
    check();
    return () {
      if (scope._listenableCleanups?.remove(remove) == true) remove();
    };
  }

  void _checkValue<T>(ValueListenable<T> source, bool Function(T) matches) {
    try {
      if (matches(source.value)) _finish(true);
    } on Object catch (error, stack) {
      _fail(error, stack);
    }
  }

  void Function() listenStream<T>(Stream<T> stream, bool Function(T) matches) {
    final subscription = stream.listen(
      (event) => _checkEvent(event, matches),
      onError: _fail,
      onDone: cancel,
    );
    (scope._subscriptions ??= []).add(subscription);
    return () {
      if (scope._subscriptions?.remove(subscription) != true) return;
      unawaited(subscription.cancel().onError<Object>(scope.report));
    };
  }

  void _checkEvent<T>(T event, bool Function(T) matches) {
    try {
      if (matches(event)) _finish(true);
    } on Object catch (error, stack) {
      _fail(error, stack);
    }
  }
}
