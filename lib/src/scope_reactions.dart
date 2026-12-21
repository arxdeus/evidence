part of 'package:evidence/src/scope.dart';

// A true condition and a present value both own one active resource. Unlike
// a boolean gate, a present value may itself be false, or change in place
// without an intervening null. Always release the old resource first.
abstract base class _Reaction<T extends Object> {
  _Reaction(this.scope, this.source, this.kind, String? label)
    : label = label ?? '${scope.label}.${kind.shortName}';

  final Scope scope;
  final ValueListenable<T?> source;
  final EvidenceScopeBindingKind kind;
  final String label;
  FactNode? _node;
  T? _current;

  bool get _tracksValue => switch (kind) {
    EvidenceScopeBindingKind.effectWhilePresent ||
    EvidenceScopeBindingKind.listenWhilePresent ||
    EvidenceScopeBindingKind.delayWhilePresent => true,
    _ => false,
  };

  bool get _active => _current != null;
  bool _isCurrent(T value) => scope.isActive && _current == value;

  void start() {
    if (scope._diagnostics && _tracksValue) _node = FactNode.of(source);
    final listener = _apply;
    source.addListener(listener);
    if (scope._diagnostics) _registerBinding();
    (scope._listenableCleanups ??= []).add(() {
      source.removeListener(listener);
      _exit();
    });
    _apply();
  }

  void _registerBinding() {
    if (!_tracksValue) _node = FactNode.of(source);
    (scope._bindings ??= []).add(_binding());
  }

  EvidenceScopeBindingEntry _binding() => EvidenceScopeBindingEntry(
    kind: kind,
    label: label,
    description: _node?.description,
    sourceLabel: _node?.label,
    sourceNodeId: _node?.id,
    readActive: () => _active,
    readDetail: _detail,
  );

  String? _detail() => _node?.valueDescription;

  void _apply() {
    if (!scope.isActive) return;
    final next = source.value;
    if (next == null || (!_tracksValue && identical(next, false))) {
      return _exit();
    }
    if (_current == next) return;
    _exit();
    _current = next;
    if (scope._traceEnabled) _traceEnter(next);
    _enter(next);
  }

  void _traceEnter(T value) {
    TraceLog.global.record(
      kind: TraceEntryKind.reactionEntered,
      label: label,
      detail: _tracksValue ? value : '',
      ownerLabel: scope.label,
      redacted: _tracksValue && (_node?.redactFromTrace ?? false),
    );
  }

  void _exit() {
    final previous = _current;
    if (previous == null) return;
    _current = null;
    _cancel();
    if (scope._traceEnabled) _traceExit();
    _afterExit(previous);
  }

  void _traceExit() {
    TraceLog.global.record(
      kind: TraceEntryKind.reactionExited,
      label: label,
      ownerLabel: scope.label,
    );
  }

  void _enter(T value);

  // Resource cancellation precedes the trace, user exit callbacks follow it.
  void _cancel() {}
  void _afterExit(T previous) {}

  void _report(Object error, StackTrace stack, String phase) {
    scope.report(error, stack, meta: {'reaction': label, 'phase': phase});
  }
}

final class _Effect<T extends Object> extends _Reaction<T> {
  _Effect(
    super.scope,
    super.source,
    super.kind,
    super.label,
    this.enter,
    this.exit,
  );

  final void Function(T)? enter;
  final void Function(T)? exit;

  @override
  void _enter(T value) => _invoke(enter, value, 'enter');

  @override
  void _afterExit(T previous) => _invoke(exit, previous, 'exit');

  void _invoke(void Function(T)? callback, T value, String phase) {
    try {
      callback?.call(value);
    } on Object catch (error, stack) {
      _report(error, stack, phase);
    }
  }
}

final class _StreamReaction<T extends Object, S> extends _Reaction<T> {
  _StreamReaction(
    super.scope,
    super.source,
    super.kind,
    super.label,
    this.stream,
    this.onData,
    this.onError,
    this.onDone,
  );

  final Stream<S> Function(T) stream;
  final void Function(T, S) onData;
  final void Function(Object, StackTrace)? onError;
  final void Function()? onDone;
  StreamSubscription<S>? _subscription;

  @override
  void _cancel() {
    final current = _subscription;
    if (current == null) return;
    _subscription = null;
    scope._subscriptions?.remove(current);
    unawaited(current.cancel());
  }

  @override
  void _enter(T value) {
    final Stream<S> events;
    try {
      events = stream(value);
    } on Object catch (error, stack) {
      scope._reportSubscription(label, error, stack);
      return;
    }
    if (_isCurrent(value)) _subscribe(events, value);
  }

  void _subscribe(Stream<S> events, T value) {
    // listen can deliver callbacks before it returns the subscription.
    StreamSubscription<S>? created;
    bool current() =>
        scope.isActive &&
        _active &&
        identical(_subscription, created) &&
        _current == value;

    var done = false;
    void finish() {
      done = true;
      if (created != null) scope._subscriptions?.remove(created);
      if (identical(_subscription, created)) _subscription = null;
      if (_isCurrent(value)) onDone?.call();
    }

    void data(S event) {
      if (current()) onData(value, event);
    }

    void fail(Object error, StackTrace stack) {
      if (current()) scope._reportSubscription(label, error, stack, onError);
    }

    created = events.listen(data, onError: fail, onDone: finish);
    if (!_isCurrent(value)) return unawaited(created.cancel());
    if (done) return;
    _subscription = created;
    (scope._subscriptions ??= []).add(created);
  }
}

final class _ValueReaction<V> extends _Reaction<bool> {
  _ValueReaction(
    Scope scope,
    ValueListenable<bool> condition,
    String? label,
    this.values,
    this.onChanged,
    this.fireImmediately,
  ) : super(scope, condition, EvidenceScopeBindingKind.listenValueWhile, label);

  final ValueListenable<V> values;
  final void Function(V) onChanged;
  final bool fireImmediately;
  void Function()? _listener;

  @override
  EvidenceScopeBindingEntry _binding() {
    final node = FactNode.of(values);
    return EvidenceScopeBindingEntry(
      kind: kind,
      label: label,
      description: node?.description ?? _node?.description,
      sourceLabel: node?.label ?? _node?.label,
      sourceNodeId: node?.id ?? _node?.id,
      targetLabel: _node?.label,
      targetNodeId: _node?.id,
      readActive: () => _active,
      readDetail: () => node?.valueDescription,
    );
  }

  @override
  void _enter(bool value) {
    void listener() {
      if (scope.isActive && _active) onChanged(values.value);
    }

    _listener = listener;
    values.addListener(listener);
    if (fireImmediately) listener();
  }

  @override
  void _cancel() {
    final listener = _listener;
    _listener = null;
    if (listener != null) values.removeListener(listener);
  }
}

final class _TimerReaction<T extends Object> extends _Reaction<T> {
  _TimerReaction(
    super.scope,
    super.source,
    super.kind,
    super.label,
    this.callback, {
    this.interval,
    this.duration,
    this.fireImmediately = false,
  });

  final void Function(T) callback;
  final Duration? interval;
  final Duration? Function(T)? duration;
  final bool fireImmediately;
  Timer? _timer;

  @override
  String? _detail() {
    final fixed = interval;
    if (fixed == null) return super._detail();
    return '${fixed.inMilliseconds}ms';
  }

  @override
  void _cancel() {
    final timer = _timer;
    if (timer == null) return;
    _timer = null;
    timer.cancel();
    scope._timers?.remove(timer);
  }

  @override
  void _enter(T value) {
    final Duration? delay;
    try {
      delay = interval ?? duration!(value);
    } on Object catch (error, stack) {
      _report(error, stack, 'duration');
      return;
    }
    if (_tracksValue && !_isCurrent(value)) return;
    if (delay == null) return;
    scope._timers?.removeWhere((item) => !item.isActive);
    final periodic = kind == EvidenceScopeBindingKind.periodicWhile;
    final timer = periodic ? _periodic(delay, value) : _once(delay, value);
    _timer = timer;
    (scope._timers ??= []).add(timer);
    if (fireImmediately && _isCurrent(value)) callback(value);
  }

  Timer _periodic(Duration delay, T value) => Timer.periodic(delay, (_) {
    if (_isCurrent(value)) callback(value);
  });

  Timer _once(Duration delay, T value) {
    late final Timer timer;
    return timer = Timer(delay, () {
      scope._timers?.remove(timer);
      if (identical(_timer, timer)) _timer = null;
      if (_isCurrent(value)) callback(value);
    });
  }
}
