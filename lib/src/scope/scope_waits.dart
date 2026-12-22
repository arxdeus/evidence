part of 'package:evidence/src/scope/scope.dart';

/// How a wait has ended.
enum WaitOutcome {
  /// The awaited value or event arrived.
  matched,

  /// The timeout elapsed first.
  timedOut,

  /// The stream ended, or the fact was disposed, without a match.
  closed,

  /// The stream or the condition threw. The error has been reported.
  failed,

  /// The wait was replaced, canceled by its key or ended with its scope.
  canceled;

  /// Whether this is [matched].
  bool get isMatched => this == matched;
}

/// Waits that end with their scope.
///
/// A new wait with the same `key` cancels the previous one.
extension ScopeWaits on Scope {
  /// Waits for [duration]. Returns `false` if the wait was canceled.
  Future<bool> wait(Duration duration, {Object? key}) async =>
      (await _wait(_DelayWait(this, key), duration)).isMatched;

  /// Waits until [source] has a value that satisfies [matches], starting with
  /// the current one.
  Future<WaitOutcome> waitUntil<T>(
    ValueListenable<T> source,
    bool Function(T) matches, {
    Duration? timeout,
    Object? key,
  }) {
    _checkSource(source);
    return _wait(_ValueWait<T>(this, key, source, matches), timeout);
  }

  /// Waits for an event of [source] that satisfies [matches].
  ///
  /// Subscribes before returning. Errors go to [onError] or, without it, to the
  /// [ErrorReporter] of the tree.
  Future<WaitOutcome> waitForEvent<T>(
    Stream<T> source,
    bool Function(T) matches, {
    Duration? timeout,
    Object? key,
    void Function(Object, StackTrace)? onError,
  }) => _wait(_EventWait<T>(this, key, source, matches, onError), timeout);

  /// Cancels the wait that was started with [key].
  void cancelWait(Object key) => _resources?.waits?.remove(key)?.cancel();

  Future<WaitOutcome> _wait(_ScopeWait wait, Duration? timeout) => isActive
      ? wait.start(timeout)
      : Future<WaitOutcome>.value(WaitOutcome.canceled);
}

/// A pending result that a match, a timeout, its key or its scope can settle.
abstract base class _ScopeWait with _Lease {
  _ScopeWait(this.scope, this.key);

  final Scope scope;
  final Object? key;
  final _result = Completer<WaitOutcome>();
  _ScopeTimer? _timer;

  /// Subscribes to the source. A synchronous source may settle the wait here.
  void _observe();

  void _expire() => _settle(WaitOutcome.timedOut);

  void cancel() => _settle(WaitOutcome.canceled);

  Future<WaitOutcome> start(Duration? timeout) {
    final resources = scope._owned..addDisposeCallback(cancel);
    if (key case final key?) resources.replaceWait(key, this)?.cancel();
    // Canceling the displaced wait can dispose the scope or reuse the key.
    if (_ended) return _result.future;
    try {
      _observe();
      if (timeout != null) _arm(timeout);
    } on Object catch (error, stack) {
      _fail(error, stack);
    }
    return _result.future;
  }

  void _arm(Duration timeout) {
    if (_ended) return;
    if (timeout <= Duration.zero) return _expire();
    _timer = _ScopeTimer.once(scope, timeout, _expire);
  }

  void _settle(WaitOutcome outcome) {
    if (_ended) return;
    _result.complete(scope.isActive ? outcome : WaitOutcome.canceled);
    _timer?.cancel();
    final resources = scope._resources;
    resources?.disposeCallbacks?.remove(cancel);
    if (key != null && identical(resources?.waits?[key], this)) {
      resources?.waits?.remove(key);
    }
    _end();
  }

  void _fail(Object error, StackTrace stack) {
    if (_ended) return;
    _settle(WaitOutcome.failed);
    _reportError(error, stack);
  }

  void _reportError(Object error, StackTrace stack) => scope.report(
    error,
    stack,
    meta: {'scope': scope.label, 'phase': 'wait'},
  );
}

/// Succeeds when the time has elapsed.
final class _DelayWait extends _ScopeWait {
  _DelayWait(super.scope, super.key);

  @override
  void _observe() {}

  @override
  void _expire() => _settle(WaitOutcome.matched);
}

/// Succeeds once a listenable holds a matching value.
final class _ValueWait<T> extends _ScopeWait {
  _ValueWait(super.scope, super.key, this.source, this.matches);

  final ValueListenable<T> source;
  final bool Function(T) matches;
  late final _node = _WaitNode(_check, () => _settle(WaitOutcome.closed));

  @override
  void _observe() {
    switch (source) {
      case final Fact<T> fact:
        fact._addListenerNode(_node);
      case final source:
        source.addListener(_check);
    }
    scope.attach(_detach);
    _hold(_detach);
    _check();
    if (source case Fact<T>(isDisposed: true)) _settle(WaitOutcome.closed);
  }

  void _detach() {
    scope._resources?.attachments?.remove(_detach);
    switch (source) {
      case final Fact<T> fact:
        fact._removeListenerNode(_node);
      case final source:
        source.removeListener(_check);
    }
  }

  // A failed rule may still recover, so keep waiting for it.
  void _check() {
    if (_ended || _isBroken(source)) return;
    try {
      if (matches(source.value)) _settle(WaitOutcome.matched);
    } on Object catch (error, stack) {
      _fail(error, stack);
    }
  }
}

/// Tells a wait that its fact can no longer change.
final class _WaitNode extends _ListenerNode {
  _WaitNode(super.callback, this._onDisposed);

  final void Function() _onDisposed;

  @override
  void onSourceDisposed() => _onDisposed();
}

/// Succeeds on the first matching stream event.
final class _EventWait<T> extends _ScopeWait {
  _EventWait(super.scope, super.key, this.source, this.matches, this.onError);

  final Stream<T> source;
  final bool Function(T) matches;
  final void Function(Object, StackTrace)? onError;

  @override
  void _observe() {
    final subscription = _ScopeSubscription<T>(
      scope,
      '${scope.label}.waitForEvent',
      _check,
      onError: _fail,
      onDone: () => _settle(WaitOutcome.closed),
    );
    _hold(subscription.release);
    subscription.open(source);
  }

  void _check(T event) {
    try {
      if (matches(event)) _settle(WaitOutcome.matched);
    } on Object catch (error, stack) {
      _fail(error, stack);
    }
  }

  @override
  void _reportError(Object error, StackTrace stack) {
    final onError = this.onError;
    if (onError == null) return super._reportError(error, stack);
    try {
      onError(error, stack);
    } on Object catch (error, stack) {
      super._reportError(error, stack);
    }
  }
}
