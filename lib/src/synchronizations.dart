import 'dart:async';

import 'package:evidence/src/event.dart';
import 'package:evidence/src/fact.dart';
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
/// A scope that has ended starts nothing. Errors of handlers go to the zone.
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
    // A synchronous stream may emit, finish or end this scope before `listen`
    // returns, so the release exists before the subscription.
    StreamSubscription<T>? subscription;
    final link = own(
      Release(this, () => unawaited(subscription?.cancel())),
    );
    final opened = stream.listen(
      (data) {
        if (!isDisposed) onData(data);
      },
      onError: onError,
      onDone: () {
        link.dispose();
        if (!isDisposed) onDone?.call();
      },
    );
    if (isDisposed) {
      unawaited(opened.cancel());
    } else {
      subscription = opened;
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
  Fact<T> watch<T>(ValueListenable<T> source, {String? label}) {
    final copy = Fact(source.value);
    _observe(source, () => copy.value = source.value);
    // Derived, so that nobody can write to it.
    return Fact.derived(() => copy.value, label: label);
  }

  /// Keeps [fact] up to date without other subscribers.
  void keepAlive(Fact<Object?> fact) => _observe(fact, _ignore);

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
      final previous = current;
      current = source.value;
      // A fact decides by its own equality what counts as a change.
      if (source is Fact<T> || previous != current) handler(previous, current);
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
      link.dispose();
      callback();
    });
    link = own(Release(this, timer.cancel));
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
    final result = Completer<bool>();
    final wait = Scope()
      ..onDispose(() {
        if (!result.isCompleted) result.complete(false);
      });
    void check() {
      if (result.isCompleted || _hasFailed(source)) return;
      try {
        if (!test(source.value)) return;
        result.complete(true);
      } on Object catch (error, stack) {
        result.completeError(error, stack);
      }
      wait.dispose();
    }

    own(wait);
    wait._observe(source, check);
    if (timeout != null) wait.delay(timeout, wait.dispose);
    if (!wait.isDisposed) check();
    return result.future;
  }

  void _observe(ValueListenable<Object?> source, void Function() listener) {
    if (isDisposed) return;
    source.addListener(listener);
    onDispose(() => source.removeListener(listener));
  }

  /// Whether [source] is a failed rule, which reports its error by itself.
  static bool _hasFailed(ValueListenable<Object?> source) =>
      source is Fact<Object?> && source.outcome is FactFailure;
}
