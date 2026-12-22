part of 'package:evidence/src/scope/scope.dart';

/// Everything a scope releases on disposal, apart from its facts.
///
/// Allocated with the first resource, and each list with its first entry, so
/// an unused scope pays for a single empty field.
final class _ScopeResources {
  List<Scope>? children;
  List<_ScopeSubscription<Object?>>? subscriptions;
  List<_ScopeTimer>? timers;
  List<void Function()>? attachments;
  List<FutureOr<void> Function()>? disposeCallbacks;
  List<ScopeBinding Function()>? bindings;
  Map<Object, _ScopeWait>? waits;

  /// Disposes the controller that owns the scope, including its overrides.
  FutureOr<void> Function()? disposeController;

  void addChild(Scope child) => (children ??= []).add(child);

  void addSubscription(_ScopeSubscription<Object?> subscription) =>
      (subscriptions ??= []).add(subscription);

  void addTimer(_ScopeTimer timer) => (timers ??= []).add(timer);

  void addAttachment(void Function() release) =>
      (attachments ??= []).add(release);

  void addDisposeCallback(FutureOr<void> Function() callback) =>
      (disposeCallbacks ??= []).add(callback);

  void addBinding(ScopeBinding Function() describe) =>
      (bindings ??= []).add(describe);

  /// Makes [wait] current for [key] and returns the wait it displaces.
  _ScopeWait? replaceWait(Object key, _ScopeWait wait) {
    final waits = this.waits ??= {};
    final previous = waits[key];
    waits[key] = wait;
    return previous;
  }

  /// Releases every resource, even if some of them fail.
  ///
  /// Each phase takes its list first, so a reentrant call sees the phase as
  /// already empty. Returns `null` if nothing can be pending.
  Future<void>? release(void Function(Object, StackTrace) onError) {
    bindings = null;
    _cancelTimers();
    _releaseAttachments(onError);

    final pending = <Future<void>>[];
    _disposeChildren(pending);
    _cancelSubscriptions(pending, onError);
    _runDisposeCallbacks(pending, onError);
    return pending.isEmpty ? null : Future.wait<void>(pending);
  }

  void _cancelTimers() {
    final timers = this.timers;
    this.timers = null;
    if (timers == null) return;
    for (final timer in timers) {
      timer.cancel();
    }
  }

  void _releaseAttachments(void Function(Object, StackTrace) onError) {
    final attachments = this.attachments;
    this.attachments = null;
    if (attachments == null) return;
    for (final release in attachments) {
      _tryRelease(release, onError);
    }
  }

  // Detach all children first, so none of them can reach a sibling through
  // the parent while the tree comes down.
  void _disposeChildren(List<Future<void>> pending) {
    final children = this.children?.reversed;
    this.children = null;
    if (children == null) return;
    for (final child in children) {
      child._parent = null;
    }
    for (final child in children) {
      pending.add(Future<void>.sync(child.dispose));
    }
  }

  void _cancelSubscriptions(
    List<Future<void>> pending,
    void Function(Object, StackTrace) onError,
  ) {
    final subscriptions = this.subscriptions;
    this.subscriptions = null;
    if (subscriptions == null) return;
    for (final subscription in subscriptions) {
      pending.add(
        Future<void>.sync(subscription.cancel).catchError(onError),
      );
    }
  }

  void _runDisposeCallbacks(
    List<Future<void>> pending,
    void Function(Object, StackTrace) onError,
  ) {
    final callbacks = disposeCallbacks?.reversed;
    disposeCallbacks = null;
    if (callbacks == null) return;
    for (final callback in callbacks) {
      pending.add(Future<void>.sync(callback).catchError(onError));
    }
  }
}

void _tryRelease(
  void Function() release,
  void Function(Object, StackTrace) onError,
) {
  try {
    release();
  } on Object catch (error, stack) {
    onError(error, stack);
  }
}

/// A timer that leaves its scope as soon as it fires or is canceled.
final class _ScopeTimer implements Timer {
  _ScopeTimer.once(this._scope, Duration duration, this._callback) {
    _timer = Timer(duration, _fireOnce);
    _scope._owned.addTimer(this);
  }

  _ScopeTimer.periodic(this._scope, Duration duration, this._callback) {
    _timer = Timer.periodic(duration, (_) => _fire());
    _scope._owned.addTimer(this);
  }

  final Scope _scope;
  final void Function() _callback;
  late final Timer _timer;
  ScopeBinding Function()? describe;

  @override
  bool get isActive => _timer.isActive;

  @override
  int get tick => _timer.tick;

  @override
  void cancel() {
    _timer.cancel();
    _leaveScope();
  }

  void _fireOnce() {
    _leaveScope();
    _fire();
  }

  void _fire() {
    if (!_scope.isActive) return;
    try {
      _callback();
    } on Object catch (error, stack) {
      _scope.report(
        error,
        stack,
        meta: {'scope': _scope.label, 'phase': 'timer'},
      );
    }
  }

  void _leaveScope() {
    final resources = _scope._resources;
    resources?.timers?.remove(this);
    if (describe != null) resources?.bindings?.remove(describe);
  }
}

/// A stream subscription that ends with the stream, its scope or [release].
///
/// A synchronous stream may emit, finish or dispose the scope before `listen`
/// returns its handle. The closed state exists from the start and covers that
/// window: [open] cancels a handle that arrives too late.
final class _ScopeSubscription<S> {
  _ScopeSubscription(
    this._scope,
    this._label,
    this._onData, {
    void Function(Object, StackTrace)? onError,
    void Function()? onDone,
    ScopeBinding Function()? describe,
  }) : _onError = onError,
       _onDone = onDone,
       _describe = _scope._diagnostics ? describe : null;

  final Scope _scope;
  final String _label;
  final void Function(S) _onData;
  final void Function(Object, StackTrace)? _onError;
  final void Function()? _onDone;
  final ScopeBinding Function()? _describe;
  StreamSubscription<S>? _source;
  bool _closed = false;

  bool get _delivers => !_closed && _scope.isActive;

  void open(Stream<S> stream) {
    final source = stream.listen(_data, onError: _error, onDone: _done);
    if (!_delivers) return _abandon(source);
    _source = source;
    final resources = _scope._owned..addSubscription(this);
    if (_describe case final describe?) resources.addBinding(describe);
  }

  /// Cancels the subscription for an owner that awaits the result.
  Future<void> cancel() {
    final source = _source;
    _close();
    return source?.cancel() ?? Future<void>.value();
  }

  /// Cancels the subscription for an owner that cannot await the result.
  void release() {
    final source = _source;
    _close();
    if (source != null) _abandon(source);
  }

  void _abandon(StreamSubscription<S> source) =>
      unawaited(source.cancel().onError<Object>(_scope.report));

  void _data(S data) {
    if (!_delivers) return;
    try {
      _onData(data);
    } on Object catch (error, stack) {
      _report(error, stack);
    }
  }

  void _error(Object error, StackTrace stack) {
    if (!_delivers) return;
    final onError = _onError;
    if (onError == null) return _report(error, stack);
    try {
      onError(error, stack);
    } on Object catch (error, stack) {
      _report(error, stack);
    }
  }

  void _done() {
    if (_closed) return;
    _close();
    if (!_scope.isActive) return;
    try {
      _onDone?.call();
    } on Object catch (error, stack) {
      _report(error, stack);
    }
  }

  void _report(Object error, StackTrace stack) =>
      _scope.report(error, stack, meta: {'subscription': _label});

  void _close() {
    _closed = true;
    _source = null;
    final resources = _scope._resources;
    resources?.subscriptions?.remove(this);
    if (_describe != null) resources?.bindings?.remove(_describe);
  }
}

/// Holds one resource until the owner ends.
///
/// Acquiring the resource can run callbacks that end the owner first. [_hold]
/// then releases it at once.
mixin _Lease {
  void Function()? _release;
  bool _ended = false;

  void _hold(void Function() release) {
    if (_ended) return release();
    _release = release;
  }

  void _end() {
    _ended = true;
    final release = _release;
    _release = null;
    release?.call();
  }
}

String _milliseconds(Duration duration) => '${duration.inMilliseconds}ms';
