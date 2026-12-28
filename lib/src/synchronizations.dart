import 'dart:async';

import 'package:evidence/src/event.dart';
import 'package:evidence/src/fact/fact.dart';
import 'package:evidence/src/scope.dart';
import 'package:listen/listen.dart';

/// Rules that connect independent concepts while the scope lives.
///
/// A rule reads as *when*, *where*, *then*:
///
/// ```dart
/// app.on(cart.checkedOut, (items) {         // when
///   if (session.user.value == null) return; // where
///   payments.request(items);                // then
/// });
/// ```
///
/// A scope that has ended starts nothing and calls no handlers. Errors of
/// handlers go to the zone.
extension Synchronizations on Scope {
  /// Calls [handler] for each payload of [event].
  void on<E>(Event<E> event, void Function(E payload) handler) =>
      listen(event.stream, handler);

  /// Calls [onData] for each element of [stream].
  ///
  /// Without [onError] the errors of the stream go to the zone.
  void listen<T>(
    Stream<T> stream,
    void Function(T data) onData, {
    void Function(Object error, StackTrace stack)? onError,
    void Function()? onDone,
  }) {
    if (isDisposed) return;
    final link = _Subscribed(onData, onDone)..join(this);
    final subscription = stream.listen(
      link.handleData,
      onError: onError,
      onDone: link.handleDone,
    );
    // A synchronous stream may have ended this scope before `listen` returned.
    if (isDisposed) {
      unawaited(subscription.cancel());
    } else {
      link.subscription = subscription;
    }
  }

  /// Writes each element of [stream] to [target].
  ///
  /// The last value stays after the stream or the scope has ended, unless
  /// [onDone] supplies another one for the end of the stream.
  void bind<S, T>(
    Stream<S> stream,
    Fact<T> target,
    T Function(S data) mapper, {
    void Function(Object error, StackTrace stack)? onError,
    T Function()? onDone,
  }) => listen(
    stream,
    (data) => target.value = mapper(data),
    onError: onError,
    onDone: onDone == null ? null : () => target.value = onDone(),
  );

  /// Creates a fact that follows [source], a listenable from outside the graph.
  ///
  /// This scope disposes it, so the last value stays.
  ValueListenable<T> watch<T>(ValueListenable<T> source, {String? label}) {
    final fact = own(Fact(source.value, label: label));
    _observe(source, () {
      if (!isDisposed) fact.value = source.value;
    });
    return fact;
  }

  /// Keeps [fact] up to date without other subscribers.
  void keepAlive(ValueListenable<Object?> fact) => _observe(fact, _ignore);

  static void _ignore() {}

  /// Calls [handler] with the previous and the current value of [source].
  ///
  /// The error of a rule that fails at first goes to the caller.
  void onChange<T>(
    ValueListenable<T> source,
    void Function(T previous, T current) handler,
  ) {
    if (isDisposed) return;
    var current = source.value;
    _observe(source, () {
      // A change that was on its way when the scope ended still arrives.
      if (isDisposed) return;
      final previous = current;
      current = source.value;
      // A fact decides by its own equality what counts as a change.
      if (source is! FactNode<T> && previous == current) return;
      handler(previous, current);
    });
  }

  /// Runs [body] whenever [condition] becomes `true`, and at once if it is.
  ///
  /// Whatever [body] ties to `active` ends when the condition does. If the rule
  /// behind the condition fails, everything stays as it is until it recovers.
  void when(
    ValueListenable<bool> condition,
    void Function(Scope active) body,
  ) => _whilePresent(
    condition,
    () => condition.value ? true : null,
    (active, _) => body(active),
  );

  /// Runs [body] for each value of [source] other than `null`.
  ///
  /// Works like [when]. A new value ends the scope of the previous one first.
  void whenPresent<T extends Object>(
    ValueListenable<T?> source,
    void Function(Scope active, T value) body,
  ) => _whilePresent(source, () => source.value, body);

  void _whilePresent<T extends Object>(
    ValueListenable<Object?> source,
    T? Function() read,
    void Function(Scope active, T value) body,
  ) {
    if (isDisposed) return;
    T? current;
    Scope? active;
    void update() {
      if (_hasFailed(source)) return;
      final next = read();
      if (next == current) return;
      current = next;
      final ended = active;
      active = null;
      ended?.dispose();
      // The end may have closed this scope or started a newer value.
      if (isDisposed || active != null || current != next) return;
      if (next != null) body(active = own(Scope()), next);
    }

    _observe(source, update);
    update();
  }

  /// Calls [callback] every [interval].
  void periodic(Duration interval, void Function() callback) {
    if (isDisposed) return;
    onDispose(Timer.periodic(interval, (_) => callback()).cancel);
  }

  /// Calls [callback] once, after [duration].
  void delay(Duration duration, void Function() callback) {
    if (isDisposed) return;
    late final Release link;
    final timer = Timer(duration, () {
      link.leave();
      callback();
    });
    link = Release(timer.cancel)..join(this);
  }

  /// Waits until the value of [source] satisfies [test], starting with the
  /// current one.
  ///
  /// Completes with `false` if the scope ends or [timeout] elapses first, and
  /// with an error if [test] throws. Outlasts a failure of the awaited rule.
  Future<bool> waitUntil<T>(
    ValueListenable<T> source,
    bool Function(T value) test, {
    Duration? timeout,
  }) {
    final wait = own(_Wait(source, test))..start(timeout);
    return wait.result;
  }

  void _observe(ValueListenable<Object?> source, void Function() listener) {
    if (isDisposed) return;
    source.addListener(listener);
    _Observed(source, listener).join(this);
  }

  /// Whether [source] is a failed rule, which reports its error by itself.
  static bool _hasFailed(ValueListenable<Object?> source) =>
      source is FactNode<Object?> && source.outcome is FactFailure;
}

final class _Observed extends Link {
  _Observed(this._source, this._listener);

  final ValueListenable<Object?> _source;
  final void Function() _listener;

  @override
  void end() => _source.removeListener(_listener);
}

final class _Subscribed<T> extends Link {
  _Subscribed(this._onData, this._onDone);

  final void Function(T data) _onData;
  final void Function()? _onDone;

  /// Missing until `listen` returns.
  StreamSubscription<T>? subscription;

  void handleData(T data) {
    if (isActive) _onData(data);
  }

  void handleDone() {
    if (!isActive) return;
    leave();
    _onDone?.call();
  }

  @override
  void end() => unawaited(subscription?.cancel());
}

/// A pending [Synchronizations.waitUntil], which ends with its result.
final class _Wait<T> with Scope {
  _Wait(this._source, this._test);

  final ValueListenable<T> _source;
  final bool Function(T value) _test;
  final _result = Completer<bool>();

  Future<bool> get result => _result.future;

  void start(Duration? timeout) {
    onDispose(() => _finish(false));
    _observe(_source, _check);
    if (timeout != null) delay(timeout, dispose);
    _check();
  }

  void _check() {
    if (isDisposed || Synchronizations._hasFailed(_source)) return;
    try {
      if (_test(_source.value)) _finish(true);
    } on Object catch (error, stack) {
      _finish(Future.error(error, stack));
    }
  }

  void _finish(FutureOr<bool> outcome) {
    // The condition itself may have ended the scope.
    if (!_result.isCompleted) _result.complete(outcome);
    dispose();
  }
}
