part of 'package:evidence/src/scope/scope.dart';

/// Reactions that run only while a condition holds.
///
/// If the rule behind a condition fails, its reactions stay as they were until
/// it recovers.
extension ScopeReactions on Scope {
  /// Runs reactions while [condition] is `true`.
  ScopeCondition when(ValueListenable<bool> condition) =>
      ScopeCondition._(this, condition);

  /// Runs reactions for each non-`null` value of [source].
  ScopePresence<T> whenPresent<T extends Object>(ValueListenable<T?> source) =>
      ScopePresence<T>._(this, source);
}

/// Decides when a reaction is entered, and with which value.
sealed class _Trigger<T extends Object> {
  const _Trigger(this._scope);

  final Scope _scope;

  /// The [Scope] method that creates this trigger.
  String get _name;

  ValueListenable<T?> get _source;

  /// The value to enter with, or `null` while the reaction should be inactive.
  T? get _value;

  /// Whether the value means more than being active and belongs in the trace.
  bool get _isTraced;
}

/// Starts reactions that run while a condition is `true`.
///
/// Each reaction starts immediately if the condition already holds. It ends
/// synchronously when the condition becomes `false` or the scope is disposed.
/// Created by [ScopeReactions.when]. Does nothing once the scope is disposed.
final class ScopeCondition extends _Trigger<bool> {
  const ScopeCondition._(super._scope, this._source);

  @override
  String get _name => 'when';

  @override
  final ValueListenable<bool> _source;

  @override
  bool? get _value => _source.value ? true : null;

  @override
  bool get _isTraced => false;

  /// Calls [enter] when the condition becomes `true` and [exit] when it no
  /// longer holds.
  void effect({
    void Function()? enter,
    void Function()? exit,
    String? label,
  }) => _EffectReaction<bool>(
    this,
    'effect',
    label,
    enter == null ? null : (_) => enter(),
    exit == null ? null : (_) => exit(),
  ).start();

  /// Subscribes to the stream returned by [stream] while the condition holds.
  void listen<S>(
    Stream<S> Function() stream,
    void Function(S data) onData, {
    void Function(Object error, StackTrace stackTrace)? onError,
    void Function()? onDone,
    String? label,
  }) => _StreamReaction<bool, S>(
    this,
    'listen',
    label,
    (_) => stream(),
    (_, data) => onData(data),
    onError,
    onDone,
  ).start();

  /// Calls [handler] when [source] changes while the condition holds.
  ///
  /// With [fireImmediately] it is also called on each start, without a previous
  /// value.
  void onChange<V>(
    ValueListenable<V> source,
    void Function(V? previous, V current) handler, {
    bool fireImmediately = false,
    String? label,
  }) => _ValueReaction<V>(
    this,
    label,
    source,
    handler,
    fireImmediately,
  ).start();

  /// Runs a periodic timer with interval [duration] while the condition holds.
  ///
  /// If [fireImmediately] is `true`, calls [callback] as soon as the timer
  /// starts.
  void periodic(
    Duration duration,
    void Function() callback, {
    bool fireImmediately = false,
    String? label,
  }) => _PeriodicReaction(
    this,
    label,
    duration,
    callback,
    fireImmediately,
  ).start();

  /// Starts a one-shot timer each time the condition becomes `true`.
  ///
  /// The timer is canceled if the condition ends before it fires.
  void delay(Duration duration, void Function() callback, {String? label}) =>
      _DelayReaction(this, label, duration, callback).start();
}

/// Starts reactions that run for each non-`null` value of a source.
///
/// Each reaction starts immediately if a value is already present. It ends
/// synchronously when the value changes or disappears, or when the scope is
/// disposed. Created by [ScopeReactions.whenPresent]. Does nothing once the
/// scope is disposed.
final class ScopePresence<T extends Object> extends _Trigger<T> {
  const ScopePresence._(super._scope, this._source);

  @override
  String get _name => 'whenPresent';

  @override
  final ValueListenable<T?> _source;

  @override
  T? get _value => _source.value;

  @override
  bool get _isTraced => true;

  /// Calls [enter] for each value and [exit] when that value is gone.
  void effect({
    void Function(T value)? enter,
    void Function(T value)? exit,
    String? label,
  }) => _EffectReaction<T>(
    this,
    'effect',
    label,
    enter,
    exit,
  ).start();

  /// Subscribes to the stream returned by [stream] for each value.
  void listen<S>(
    Stream<S> Function(T value) stream,
    void Function(T value, S data) onData, {
    void Function(Object error, StackTrace stackTrace)? onError,
    void Function()? onDone,
    String? label,
  }) => _StreamReaction<T, S>(
    this,
    'listen',
    label,
    stream,
    onData,
    onError,
    onDone,
  ).start();

  /// Starts a one-shot timer for the interval returned by [duration] for each
  /// value. The timer is canceled if the value is gone before it fires.
  ///
  /// If [duration] returns `null`, no timer is scheduled for that value.
  void delay(
    Duration? Function(T value) duration,
    void Function(T value) callback, {
    String? label,
  }) => _ValueDelayReaction<T>(this, label, duration, callback).start();
}

/// One uninterrupted period during which a reaction is entered.
///
/// Callbacks compare activations, not values: the same value may be entered
/// again while an older callback is still on the stack.
final class _Activation<T extends Object> with _Lease {
  _Activation(this.value);

  final T value;
}

/// Runs a resource for as long as its trigger supplies the same value.
/// The old resource is always released before the next one is acquired.
abstract base class _Reaction<T extends Object> {
  _Reaction(this.trigger, this.operator, this._label);

  final _Trigger<T> trigger;

  /// The method of [trigger] that creates this reaction.
  final String operator;
  final String? _label;
  _Activation<T>? _current;

  Scope get scope => trigger._scope;

  String get kind => '${trigger._name}.$operator';

  String get label => _label ?? '${scope.label}.$kind';

  Describable? get _source => _describable(trigger._source);

  T? get _wanted => _isBroken(trigger._source) ? null : trigger._value;

  bool _isCurrent(_Activation<T> activation) =>
      scope.isActive && identical(_current, activation);

  void start() {
    if (!scope.isActive) return;
    scope._checkSource(trigger._source);
    trigger._source.addListener(_update);
    scope.attach(_stop, describe: _describe);
    _update();
  }

  void _stop() {
    trigger._source.removeListener(_update);
    _exit();
  }

  void _update() {
    if (!scope.isActive) return;
    var next = _wanted;
    final current = _current;
    if (current?.value == next) return;
    if (current != null) {
      _exit();
      // The exit may have disposed the scope or entered a newer value. If it
      // only changed the source, the value read above is out of date.
      if (!scope.isActive || _current != null) return;
      next = _wanted;
    }
    if (next == null) return;
    final activation = _current = _Activation(next);
    if (scope._diagnostics) _traceEnter(next);
    _enter(activation);
  }

  void _exit() {
    final activation = _current;
    if (activation == null) return;
    _current = null;
    activation._end();
    if (scope._diagnostics) _traceExit();
    _exited(activation.value);
  }

  /// Acquires the resource and hands its release to [activation].
  void _enter(_Activation<T> activation);

  /// Called after the resource has been released.
  void _exited(T value) {}

  ScopeBinding _describe() => ScopeBinding(
    kind,
    label: label,
    source: _source,
    isActive: _current != null,
    isReaction: true,
    detail: _detail,
  );

  /// What to show instead of the current value of the source.
  String? get _detail => null;

  bool get _isRedacted => switch (trigger._source) {
    final Fact<Object?> fact => fact._redacted,
    _ => false,
  };

  void _traceEnter(T value) {
    final traced = trigger._isTraced;
    scope.trace.record(
      scopeId: scope.id,
      kind: TraceEntryKind.reactionEntered,
      label: label,
      detail: traced ? value : '',
      ownerLabel: scope.label,
      redacted: traced && _isRedacted,
    );
  }

  void _traceExit() {
    scope.trace.record(
      scopeId: scope.id,
      kind: TraceEntryKind.reactionExited,
      label: label,
      ownerLabel: scope.label,
    );
  }

  void _report(Object error, StackTrace stack, String phase) {
    scope.report(error, stack, meta: {'reaction': label, 'phase': phase});
  }
}

final class _EffectReaction<T extends Object> extends _Reaction<T> {
  _EffectReaction(
    super.trigger,
    super.operator,
    super.label,
    this.enter,
    this.exit,
  );

  final void Function(T)? enter;
  final void Function(T)? exit;

  @override
  void _enter(_Activation<T> activation) =>
      _invoke(enter, activation.value, 'enter');

  @override
  void _exited(T value) => _invoke(exit, value, 'exit');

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
    super.trigger,
    super.operator,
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

  @override
  void _enter(_Activation<T> activation) {
    final value = activation.value;
    final Stream<S> events;
    try {
      events = stream(value);
    } on Object catch (error, stack) {
      return _report(error, stack, 'stream');
    }
    if (!_isCurrent(activation)) return;
    final subscription = _ScopeSubscription<S>(
      scope,
      label,
      (data) => onData(value, data),
      onError: onError,
      onDone: onDone,
    );
    // Held before it opens: the first event may already end the activation.
    activation._hold(subscription.release);
    subscription.open(events);
  }
}

final class _ValueReaction<V> extends _Reaction<bool> {
  _ValueReaction(
    ScopeCondition condition,
    String? label,
    this.values,
    this.handler,
    this.fireImmediately,
  ) : super(condition, 'onChange', label);

  final ValueListenable<V> values;
  final void Function(V?, V) handler;
  final bool fireImmediately;

  @override
  void start() {
    if (scope.isActive) scope._checkSource(values);
    super.start();
  }

  @override
  void _enter(_Activation<bool> activation) {
    _ValueObserver<V>(
      scope,
      values,
      handler,
      () => label,
    ).open(activation._hold, fireImmediately: fireImmediately);
  }

  @override
  ScopeBinding _describe() {
    return ScopeBinding(
      kind,
      label: label,
      source: _describable(values) ?? _source,
      target: _source,
      isActive: _current != null,
      isReaction: true,
    );
  }
}

final class _PeriodicReaction extends _Reaction<bool> {
  _PeriodicReaction(
    ScopeCondition condition,
    String? label,
    this.interval,
    this.callback,
    this.fireImmediately,
  ) : super(condition, 'periodic', label);

  final Duration interval;
  final void Function() callback;
  final bool fireImmediately;

  @override
  void _enter(_Activation<bool> activation) {
    final timer = _ScopeTimer.periodic(scope, interval, callback);
    activation._hold(timer.cancel);
    if (fireImmediately) timer._fire();
  }

  @override
  String get _detail => _milliseconds(interval);
}

final class _DelayReaction extends _Reaction<bool> {
  _DelayReaction(
    ScopeCondition condition,
    String? label,
    this.duration,
    this.callback,
  ) : super(condition, 'delay', label);

  final Duration duration;
  final void Function() callback;

  @override
  void _enter(_Activation<bool> activation) =>
      activation._hold(_ScopeTimer.once(scope, duration, callback).cancel);

  @override
  String get _detail => _milliseconds(duration);
}

final class _ValueDelayReaction<T extends Object> extends _Reaction<T> {
  _ValueDelayReaction(
    ScopePresence<T> presence,
    String? label,
    this.duration,
    this.callback,
  ) : super(presence, 'delay', label);

  final Duration? Function(T) duration;
  final void Function(T) callback;

  @override
  void _enter(_Activation<T> activation) {
    final value = activation.value;
    final Duration? delay;
    try {
      delay = duration(value);
    } on Object catch (error, stack) {
      return _report(error, stack, 'duration');
    }
    if (delay == null || !_isCurrent(activation)) return;
    final timer = _ScopeTimer.once(scope, delay, () => callback(value));
    activation._hold(timer.cancel);
  }
}
