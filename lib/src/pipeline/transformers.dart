import 'dart:async';

import 'package:evidence/src/pipeline/pipeline.dart';

/// Processes events one at a time in arrival order.
EventTransformer<E, R> sequential<E, R>() =>
    (source, process) => source.asyncExpand(process);

/// Processes every event immediately, regardless of the running ones.
EventTransformer<E, R> concurrent<E, R>() =>
    (source, process) => _Concurrent(source, process).results;

/// Drops new events while an earlier one is still running.
///
/// A dropped task is never called. Its caller gets null, or a
/// [PipelineCancelled] if the result cannot be null.
EventTransformer<E, R> droppable<E, R>() =>
    (source, process) => _Droppable(source, process).results;

/// Cancels the running event when a new one arrives.
EventTransformer<E, R> restartable<E, R>() =>
    (source, process) => _Restartable(source, process).results;

/// Merges the result streams of the running events into [results].
///
/// Subclasses decide which events run, keep track of them and call
/// [_closeIfDone] when one has finished.
abstract base class _Merge<E, R> {
  _Merge(this._source, this._process);

  final Stream<E> _source;
  final EventMapper<E, R> _process;

  late final StreamController<R> _controller = StreamController<R>(
    onListen: _listen,
    onPause: _pause,
    onResume: _resume,
    onCancel: _cancel,
  );
  late final StreamSubscription<E> _upstream;
  bool _isSourceDone = false;

  Stream<R> get results => _controller.stream;

  Iterable<StreamSubscription<R>> get _running;

  void _handleEvent(E event);

  void _listen() {
    _upstream = _source.listen(
      _handleEvent,
      onError: _controller.addError,
      onDone: _handleSourceDone,
    );
  }

  /// Runs [event], or reports the error and returns null if that throws.
  StreamSubscription<R>? _start(E event) {
    try {
      final results = _process(event);
      return results.listen(_controller.add, onError: _controller.addError);
    } on Object catch (error, stackTrace) {
      _controller.addError(error, stackTrace);
      return null;
    }
  }

  void _handleSourceDone() {
    _isSourceDone = true;
    _closeIfDone();
  }

  void _closeIfDone() {
    if (_isSourceDone && _running.isEmpty) unawaited(_controller.close());
  }

  void _pause() {
    _upstream.pause();
    for (final subscription in _running) {
      subscription.pause();
    }
  }

  void _resume() {
    _upstream.resume();
    for (final subscription in _running) {
      subscription.resume();
    }
  }

  Future<void> _cancel() async {
    await _upstream.cancel();
    await Future.wait([
      for (final subscription in _running) subscription.cancel(),
    ]);
  }
}

final class _Concurrent<E, R> extends _Merge<E, R> {
  _Concurrent(super._source, super._process);

  @override
  final Set<StreamSubscription<R>> _running = Set.identity();

  @override
  void _handleEvent(E event) {
    final subscription = _start(event);
    if (subscription == null) return;
    _running.add(subscription);
    subscription.onDone(() {
      _running.remove(subscription);
      _closeIfDone();
    });
  }
}

/// Runs at most one event, held in a field because a set costs more per task.
abstract base class _Exclusive<E, R> extends _Merge<E, R> {
  _Exclusive(super._source, super._process);

  StreamSubscription<R>? _current;

  @override
  Iterable<StreamSubscription<R>> get _running => [?_current];

  void _handleCurrentDone() {
    _current = null;
    _closeIfDone();
  }
}

final class _Droppable<E, R> extends _Exclusive<E, R> {
  _Droppable(super._source, super._process);

  @override
  void _handleEvent(E event) {
    if (_current == null) {
      _current = _start(event)?..onDone(_handleCurrentDone);
    } else if (event case final Discardable task) {
      task.discard();
    } else {
      // A custom transformer has wrapped the task. Only starting it lets its
      // caller get a result.
      unawaited(_start(event)?.cancel());
    }
  }
}

final class _Restartable<E, R> extends _Exclusive<E, R> {
  _Restartable(super._source, super._process);

  @override
  void _handleEvent(E event) {
    unawaited(_current?.cancel());
    // Stays empty if the new event fails to start.
    _current = null;
    _current = _start(event)?..onDone(_handleCurrentDone);
  }
}
