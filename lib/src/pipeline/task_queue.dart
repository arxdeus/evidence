part of 'pipeline.dart';

// How a task travels through a pipeline:
//
// 1. Pipeline.run adds a _Task to the _TaskQueue.
// 2. _QueuedTasks hands it to the transformer as a source event.
// 3. The transformer calls `process` and gets a _TaskRun stream.
// 4. Listening to that stream starts the task. Its outcome goes to the caller
//    of Pipeline.run, and its result also goes to the transformer.

/// Holds the tasks of one [Pipeline] and connects them to its transformer.
final class _TaskQueue {
  _TaskQueue(EventTransformer<Object?, Object?> transformer) {
    // Tasks report to their callers, so the transformed values are unused.
    _subscription = transformer(
      _QueuedTasks(this),
      _process,
    ).listen(null, onDone: _handleTransformerDone);
  }

  final ListQueue<_Task> _queued = ListQueue();

  /// The contexts of the tasks that have started and not settled yet.
  ///
  /// Not the tasks themselves: a canceled one may never end, and it must not
  /// stay in memory with everything it has captured.
  final Set<_TaskContext> _running = {};

  /// One shared tear-off instead of a new one for every task.
  late final void Function(_TaskContext context) _removeRunning =
      _running.remove;

  late final StreamSubscription<Object?> _subscription;
  Completer<void>? _change;
  bool _isActive = true;
  bool _isDisposeRequested = false;

  /// Whether tasks may still start and continue.
  ///
  /// Stays true during a graceful [dispose] until the last task has settled.
  bool get isActive => _isActive;

  /// Completes synchronously when a task is queued or the queue stops.
  ///
  /// This is a future rather than a callback so that listeners run in the zone
  /// that created the pipeline, not in the zone of the `run` caller.
  Future<void> get nextChange => (_change ??= Completer<void>.sync()).future;

  /// Queues [task], or runs it with an inactive context after disposal.
  void add(_Task task) {
    if (_isDisposeRequested || !_isActive) {
      unawaited(task.runInactive());
      return;
    }
    _queued.add(task);
    _notifyChange();
  }

  /// Removes and returns the oldest queued task, or null if there is none.
  _Task? takeNext() => _queued.isEmpty ? null : _queued.removeFirst();

  /// Stops the queue, after all accepted tasks unless [force] is true.
  ///
  /// Calls [onStopped] once no task may start or continue any more.
  Future<void> dispose({
    required bool force,
    required void Function() onStopped,
  }) async {
    if (_isDisposeRequested && (!force || !_isActive)) return;
    _isDisposeRequested = true;

    if (force) {
      _abortTasks();
    } else if (_queued.isNotEmpty || _running.isNotEmpty) {
      await _tasksSettled();
      // A forced disposal may have stopped the queue in the meantime.
      if (!_isActive) return onStopped();
    }

    _isActive = false;
    onStopped();
    _notifyChange();
    await _subscription.cancel();
  }

  /// Completes when all accepted tasks have their results.
  Future<void> _tasksSettled() => Future.wait([
    for (final task in _queued) task.context.settled,
    for (final context in _running) context.settled,
  ]);

  Stream<Object?> _process(Object? event) {
    if (event case final _Task task) {
      _running.add(task.context);
      return _TaskRun(task, _removeRunning);
    }
    return const Stream<Object?>.empty();
  }

  // A custom transformer may end before the queue is empty. Its remaining
  // tasks can never start, so settle them instead of leaving callers waiting.
  void _handleTransformerDone() {
    _abortTasks();
    _notifyChange();
  }

  /// Skips the queued tasks and makes the running ones inactive.
  void _abortTasks() {
    _isActive = false;
    while (_queued.isNotEmpty) {
      _queued.removeFirst().discard();
    }
    for (final context in _running) {
      context.cancel();
    }
    _running.clear();
  }

  void _notifyChange() {
    final change = _change;
    _change = null;
    change?.complete();
  }
}

/// What a task and its queue know about each other.
///
/// Refers to neither the task nor its caller, so the queue can keep it for as
/// long as the task runs.
final class _TaskContext implements PipelineEventContext {
  _TaskContext(this._queue);

  final _TaskQueue _queue;

  bool _isCancelled = false;
  bool _isSettled = false;

  /// Missing until somebody waits for [settled].
  Completer<void>? _settlement;

  @override
  bool get isActive => !_isCancelled && _queue.isActive;

  /// Completes when the task has its result or error.
  Future<void> get settled => _isSettled
      ? Future<void>.value()
      : (_settlement ??= Completer<void>()).future;

  /// Marks the task inactive. A running task still supplies its own result.
  void cancel() => _isCancelled = true;

  void settle() {
    _isSettled = true;
    _settlement?.complete();
  }
}

/// One submitted task.
final class _Task implements Discardable {
  _Task(
    this._body,
    this._caller,
    _TaskQueue queue, {
    required bool acceptsNull,
  }) : context = _TaskContext(queue),
       _acceptsNull = acceptsNull;

  final Future<Object?> Function(PipelineEventContext context) _body;

  /// Settles the future returned by [Pipeline.run].
  final Completer<Object?> _caller;

  /// What the task receives.
  final _TaskContext context;

  /// Whether the caller can receive null if the task is skipped.
  final bool _acceptsNull;

  /// Invokes the task, turning a synchronous throw into a failed future.
  Future<Object?> start() {
    try {
      return _body(context);
    } on Object catch (error, stackTrace) {
      return Future<Object?>.error(error, stackTrace);
    }
  }

  /// Runs a task submitted after disposal, outside the transformer.
  Future<void> runInactive() async {
    context.cancel();
    try {
      complete(await start());
    } on Object catch (error, stackTrace) {
      completeError(error, stackTrace);
    }
  }

  /// Settles a task that has not started without invoking it.
  @override
  void discard() {
    context.cancel();
    if (_caller.isCompleted) return;
    if (_acceptsNull) return complete(null);
    // Awaiting callers still get the error. Fire-and-forget calls must not
    // report it as unhandled.
    _caller.future.ignore();
    completeError(const PipelineCancelled());
  }

  /// Delivers [value] to the caller unless it already has an outcome.
  void complete(Object? value) {
    if (_caller.isCompleted) return;
    _caller.complete(value);
    context.settle();
  }

  /// Delivers [error] to the caller unless it already has an outcome.
  void completeError(Object error, [StackTrace? stackTrace]) {
    if (_caller.isCompleted) return;
    _caller.completeError(error, stackTrace);
    context.settle();
  }
}

/// The transformer's source: emits the tasks of a [_TaskQueue].
///
/// Tasks are taken on demand, so they stay in the queue while the transformer
/// has paused its subscription.
final class _QueuedTasks extends Stream<Object?> {
  _QueuedTasks(this._queue);

  final _TaskQueue _queue;

  @override
  StreamSubscription<Object?> listen(
    void Function(Object? event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _QueuedTasksSubscription(_queue, onData, onDone);
}

/// Takes tasks from a [_TaskQueue] until it stops or this is canceled.
final class _QueuedTasksSubscription with BaseSubscription<Object?> {
  /// Starts taking tasks synchronously.
  _QueuedTasksSubscription(
    this._queue,
    void Function(Object?)? onData,
    void Function()? onDone,
  ) {
    dataHandler = onData;
    doneHandler = onDone;
    _emitQueued();
  }

  final _TaskQueue _queue;

  bool _isWaiting = false;

  /// Whether the subscription was canceled or has reported done.
  bool _isClosed = false;

  @override
  bool get isCanceled => _isClosed;

  void _emitQueued() {
    while (!_isClosed && !isPaused) {
      if (!_queue.isActive) return _close();
      final task = _queue.takeNext();
      if (task == null) return _waitForChange();
      dataHandler?.call(task);
    }
  }

  void _close() {
    _isClosed = true;
    doneHandler?.call();
  }

  void _waitForChange() {
    // A resume can get here while an earlier wait is still pending.
    if (_isWaiting) return;
    _isWaiting = true;
    unawaited(_queue.nextChange.then(_continueAfterChange));
  }

  void _continueAfterChange(void _) {
    _isWaiting = false;
    _emitQueued();
  }

  @override
  void handleResume() => _emitQueued();

  @override
  Future<void> cancel() {
    _isClosed = true;
    return canceled;
  }
}

/// Runs one task when listened to and emits its result.
///
/// Unlike an `async*` stream, canceling the subscription immediately makes the
/// task inactive, even while it is awaiting something.
final class _TaskRun extends Stream<Object?> {
  _TaskRun(this._task, this._onSettled);

  final _Task _task;
  final void Function(_TaskContext context) _onSettled;

  @override
  StreamSubscription<Object?> listen(
    void Function(Object? event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _TaskRunSubscription(_task, _onSettled, onData, onDone);
}

/// The running task behind a [_TaskRun].
///
/// Task errors go to the caller of [Pipeline.run] and to [asFuture], never to
/// an error handler, so a failed task cannot stop the pipeline.
final class _TaskRunSubscription with BaseSubscription<Object?> {
  /// Starts the task synchronously.
  _TaskRunSubscription(
    this._task,
    this._onSettled,
    void Function(Object?)? onData,
    void Function()? onDone,
  ) : _outcome = _task.start() {
    dataHandler = onData;
    doneHandler = onDone;
    _completion = _deliverOutcome();
  }

  final _Task _task;
  final void Function(_TaskContext context) _onSettled;

  /// What [asFuture] reports: the task's own future, unless the task settled
  /// while inactive or a handler threw.
  Future<Object?> _outcome;

  /// Completes after the task has settled and the handlers have run.
  late final Future<void> _completion;

  Completer<void>? _resumed;
  bool _isCanceled = false;
  bool _isDone = false;

  @override
  bool get isCanceled => _isCanceled;

  Future<void> _deliverOutcome() async {
    try {
      final result = await _outcome;
      _task.complete(result);
      if (!_task.context.isActive) {
        _outcome = Future<Object?>.value();
        return;
      }
      while (isPaused && !_isCanceled) {
        await (_resumed ??= Completer<void>()).future;
      }
      if (_isCanceled) return;
      dataHandler?.call(result);
      _notifyDone();
    } on Object catch (error, stackTrace) {
      _task.completeError(error, stackTrace);
      _outcome = _task.context.isActive
          ? (Future<Object?>.error(error, stackTrace)..ignore())
          : Future<Object?>.value();
    } finally {
      _onSettled(_task.context);
      _notifyDone();
    }
  }

  void _notifyDone() {
    if (_isDone || _isCanceled) return;
    _isDone = true;
    doneHandler?.call();
  }

  @override
  void handleResume() {
    _resumed?.complete();
    _resumed = null;
  }

  /// Marks the task inactive. The returned future waits for it to settle.
  @override
  Future<void> cancel() {
    if (!_isCanceled) {
      _isCanceled = true;
      _task.context.cancel();
      // A paused task must stop waiting for a resume that will never come.
      handleResume();
    }
    return _completion;
  }

  @override
  Future<E> asFuture<E>([E? futureValue]) async {
    await _completion;
    final result = await _outcome;
    return switch (futureValue ?? result) {
      final E value => value,
      _ => throw TypeError(),
    };
  }
}
