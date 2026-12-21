import 'dart:async';

/// Maps one event to a stream of results.
typedef EventMapper<E, R> = Stream<R> Function(E event);

/// Controls when the pipeline subscribes to operations and cancels them.
typedef EventTransformer<E, R> =
    Stream<R> Function(Stream<E> source, EventMapper<E, R> process);

/// Processes events one at a time in arrival order.
EventTransformer<E, R> sequential<E, R>() =>
    (source, process) => source.asyncExpand(process);

/// Runs operations independently of one another.
EventTransformer<E, R> concurrent<E, R>() => _merge(_Mode.concurrent);

/// Ignores new events while an operation is running.
EventTransformer<E, R> droppable<E, R>() => _merge(_Mode.droppable);

/// Cancels the previous subscription when a new event arrives.
EventTransformer<E, R> restartable<E, R>() => _merge(_Mode.restartable);

enum _Mode { concurrent, droppable, restartable }

EventTransformer<E, R> _merge<E, R>(_Mode mode) => (source, process) {
  final running = <StreamSubscription<R>>{};
  final output = StreamController<R>();
  var done = false;

  void finish() {
    if (done && running.isEmpty && !output.isClosed) unawaited(output.close());
  }

  void subscribe(E event) {
    late StreamSubscription<R> sub;
    void remove() {
      running.remove(sub);
      finish();
    }

    sub = process(
      event,
    ).listen(output.add, onError: output.addError, onDone: remove);
    running.add(sub);
  }

  void start(E event) {
    if (running.isNotEmpty && mode == _Mode.droppable) return;
    if (running.isNotEmpty && mode == _Mode.restartable) {
      unawaited(running.single.cancel().catchError(output.addError));
      running.clear();
    }
    try {
      subscribe(event);
    } on Object catch (error, stack) {
      output.addError(error, stack);
    }
  }

  void sourceDone() {
    done = true;
    finish();
  }

  late StreamSubscription<E> input;
  output.onListen = () {
    input = source.listen(start, onError: output.addError, onDone: sourceDone);
  };
  output.onCancel = () async {
    await Future.wait([
      input.cancel(),
      for (final sub in running) sub.cancel(),
    ]);
  };
  return output.stream;
};

/// A cancelled or dropped operation could not supply a non-null result.
final class PipelineCancelled implements Exception {
  /// Creates a cancellation signal.
  const PipelineCancelled();
}

/// State of one operation. Cancellation does not interrupt I/O in progress.
final class PipelineEventContext {
  PipelineEventContext._(this._start, this._finish);

  final void Function() _start;
  final void Function(Object?, StackTrace?) _finish;
  bool _started = false;
  bool _active = true;

  /// Check this after an `await` before publishing a result.
  bool get isActive => _active;

  /// Stops waiting for the result and releases the queue immediately.
  void cancel() => _finish(null, null);

  Stream<Object?> _process() {
    _started = true;
    return _stream.stream;
  }

  void _close() {
    _active = false;
    if (_started) unawaited(_stream.close());
  }

  late final _stream = StreamController<Object?>(
    onListen: _start,
    onCancel: cancel,
  );
}

/// Runs typed operations under a shared concurrency policy.
final class Pipeline {
  /// The [transformer] calls the mapper on delivery or pauses the source
  /// to queue events. Events it does not accept are dropped.
  Pipeline({
    required EventTransformer<Object?, Object?> transformer,
    this.debugLabel,
  }) {
    final source = _input.stream.map(_checkDelivery);
    _subscription = transformer(source, _processEvent).listen(
      (_) {},
      onError: _stop,
      onDone: _stop,
    );
  }

  static PipelineEventContext _checkDelivery(PipelineEventContext context) {
    scheduleMicrotask(() {
      if (!context._started) context.cancel();
    });
    return context;
  }

  static Stream<Object?> _processEvent(Object? event) => switch (event) {
    PipelineEventContext operation => operation._process(),
    _ => throw StateError('Expected a pipeline operation'),
  };

  /// The pipeline name used for diagnostics.
  final String? debugLabel;
  final _input = StreamController<PipelineEventContext>();
  final _pending = <PipelineEventContext>{};
  final _closed = Completer<void>();
  late final StreamSubscription<Object?> _subscription;

  /// Completes with the result or original error of [task]. Cancelled or
  /// dropped tasks return `null` for `void` and nullable result types, or
  /// fail with [PipelineCancelled] otherwise. A closed pipeline returns
  /// a future that fails with [StateError].
  Future<R> run<R>(
    Future<R> Function(PipelineEventContext context) task, {
    String? debugLabel,
  }) {
    if (_input.isClosed) return Future.error(StateError('Pipeline disposed'));
    late final PipelineEventContext context;
    final result = Completer<R>();
    void finish(Object? error, StackTrace? stack, [R? value]) {
      if (!_pending.remove(context)) return;
      context._close();
      _complete(result, error, stack, value);
    }

    context = PipelineEventContext._(
      () => _execute(context, task, finish),
      finish,
    );
    _pending.add(context);
    _input.add(context);
    return result.future;
  }

  static void _complete<R>(
    Completer<R> result,
    Object? error,
    StackTrace? stack,
    R? value,
  ) {
    if (error != null) {
      result.completeError(error, stack);
    } else if (value case final R typed) {
      result.complete(typed);
    } else {
      result.completeError(const PipelineCancelled());
    }
  }

  static Future<void> _execute<R>(
    PipelineEventContext context,
    Future<R> Function(PipelineEventContext) task,
    void Function(Object?, StackTrace?, [R?]) finish,
  ) async {
    if (!context.isActive) return;
    try {
      finish(null, null, await task(context));
    } on Object catch (error, stack) {
      finish(error, stack);
    }
  }

  void _stop([Object? error, StackTrace? stack]) {
    if (_closed.isCompleted) return;
    unawaited(_input.close());
    for (final context in _pending.toList()) {
      context._finish(error, stack);
    }
    _closed.complete();
  }

  /// Stops accepting tasks and drains the queue. With [force], cancels all
  /// tasks immediately, even if a graceful shutdown is already in progress.
  Future<void> dispose({bool force = false}) {
    unawaited(_input.close());
    if (force && !_closed.isCompleted) {
      _stop();
      unawaited(_subscription.cancel());
    }
    return _closed.future;
  }
}
