part of 'package:evidence/src/scope/scope.dart';

/// Side effects that end with their scope.
///
/// They do nothing once the scope is disposed, and errors in their callbacks go
/// to the [ErrorReporter] of the tree.
extension ScopeEffects on Scope {
  /// Calls [handler] with the previous and the current value of [source] when
  /// it changes.
  ///
  /// With [fireImmediately] the first call happens at once and has no previous
  /// value.
  void onChange<T>(
    ValueListenable<T> source,
    void Function(T? previous, T current) handler, {
    bool fireImmediately = false,
    String? label,
  }) {
    if (!isActive) return;
    _checkSource(source);
    final input = _describable(source);
    String name() => label ?? '${this.label}.onChange.${input?.label ?? '$T'}';
    _ValueObserver<T>(this, source, handler, name).open(
      (release) => attach(
        release,
        describe: () => ScopeBinding('onChange', label: name(), source: input),
      ),
      fireImmediately: fireImmediately,
    );
  }

  /// Creates a synchronous event source that closes with this scope.
  Event<E> event<E>({
    String label = 'event',
    String? description,
    bool redactFromTrace = false,
  }) {
    _requireActive();
    final event = Event<E>.internal(
      scope: this,
      label: label,
      description: description,
      redactFromTrace: redactFromTrace,
    );
    onDispose(event.dispose);
    return event;
  }

  /// Calls [handler] synchronously for each [event].
  void on<E>(
    Event<E> event,
    void Function(E value) handler, {
    String? label,
  }) {
    if (!isActive) return;
    _checkOwner(event.scope);
    final name = label ?? '${this.label}.on.${event.label}';
    _ScopeSubscription<E>(
      this,
      name,
      handler,
      describe: () => ScopeBinding('on', label: name, source: event),
    ).open(event.stream);
  }

  /// Subscribes to [stream].
  void listen<S>(
    Stream<S> stream,
    void Function(S data) onData, {
    void Function(Object error, StackTrace stackTrace)? onError,
    void Function()? onDone,
    String? label,
  }) {
    if (!isActive) return;
    final name = label ?? '${this.label}.listen';
    _ScopeSubscription<S>(
      this,
      name,
      onData,
      onError: onError,
      onDone: onDone,
      describe: () => ScopeBinding('listen', label: name),
    ).open(stream);
  }

  /// Subscribes to [stream] and publishes the mapped values to [target].
  void bind<S, T>(
    Stream<S> stream,
    MutableFact<T> target,
    T Function(S data) mapper, {
    void Function(Object error, StackTrace stackTrace)? onError,
    T Function()? onDone,
    String? label,
  }) {
    if (!isActive) return;
    _checkOwner(target.scope);
    final name = label ?? '${this.label}.bind.${target.label}';
    _ScopeSubscription<S>(
      this,
      name,
      (data) => target.value = mapper(data),
      onError: onError,
      onDone: onDone == null ? null : () => target.value = onDone(),
      describe: () => ScopeBinding('bind', label: name, target: target),
    ).open(stream);
  }

  /// Creates a pipeline that is forcibly disposed with this scope.
  Pipeline pipeline({
    required EventTransformer<Object?, Object?> transformer,
  }) {
    _requireActive();
    final pipeline = Pipeline(transformer: transformer);
    onDispose(() => pipeline.dispose(force: true));
    return pipeline;
  }

  /// Calls [callback] every [duration].
  ///
  /// Returns `null` if the scope is no longer active.
  Timer? periodic(Duration duration, void Function() callback) {
    if (!isActive) return null;
    final timer = _ScopeTimer.periodic(this, duration, callback);
    return _describeTimer(timer, 'periodic', duration);
  }

  /// Calls [callback] once after [duration].
  ///
  /// Returns `null` if the scope is no longer active.
  Timer? delay(Duration duration, void Function() callback) {
    if (!isActive) return null;
    final timer = _ScopeTimer.once(this, duration, callback);
    return _describeTimer(timer, 'delay', duration);
  }

  Timer _describeTimer(_ScopeTimer timer, String kind, Duration duration) {
    if (!_diagnostics) return timer;
    _owned.addBinding(
      timer.describe = () => ScopeBinding(
        kind,
        label: '$label.$kind',
        detail: _milliseconds(duration),
      ),
    );
    return timer;
  }
}

/// Calls a handler with the value before and after each change.
final class _ValueObserver<T> {
  _ValueObserver(this.scope, this.source, this.handler, this.label);

  final Scope scope;
  final ValueListenable<T> source;
  final void Function(T? previous, T current) handler;
  final String Function() label;

  T? _previous;
  bool _closed = false;

  /// Starts listening and hands the release to [hold], which may end this
  /// observer at once.
  void open(
    void Function(void Function() release) hold, {
    required bool fireImmediately,
  }) {
    source.addListener(_update);
    hold(_close);
    if (_closed || _isBroken(source)) return;
    try {
      final current = source.value;
      if (fireImmediately) {
        _deliver(null, current);
      } else {
        _previous = current;
      }
    } on Object catch (error, stack) {
      _report(error, stack);
    }
  }

  void _close() {
    _closed = true;
    source.removeListener(_update);
  }

  void _update() {
    if (_closed || !scope.isActive) return;
    try {
      final previous = _previous;
      final current = source.value;
      if (!_isRepeated(previous, current)) _deliver(previous, current);
    } on Object catch (error, stack) {
      _report(error, stack);
    }
  }

  // A fact decides by its own equality what counts as a change.
  bool _isRepeated(T? previous, T current) => switch (source) {
    Fact<Object?>() => false,
    _ => identical(previous, current) || previous == current,
  };

  // Store the value first: the handler may change the source again.
  void _deliver(T? previous, T current) {
    _previous = current;
    handler(previous, current);
  }

  void _report(Object error, StackTrace stack) =>
      scope.report(error, stack, meta: {'reaction': label()});
}
