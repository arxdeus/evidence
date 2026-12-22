import 'dart:async';

import 'package:evidence/src/pipeline.dart';

/// Processes events one at a time in arrival order.
EventTransformer<E, R> sequential<E, R>() =>
    (Stream<E> source, EventMapper<E, R> process) =>
        source.asyncExpand(process);

/// Processes each event independently.
EventTransformer<E, R> concurrent<E, R>() => _concurrent<E, R>;

Stream<R> _concurrent<E, R>(Stream<E> source, EventMapper<E, R> process) {
  final active = <StreamSubscription<R>>{};
  var sourceDone = false;
  late StreamController<R> controller;

  void closeIfDone() {
    if (sourceDone && active.isEmpty) {
      controller.close();
    }
  }

  void finishSource() {
    sourceDone = true;
    closeIfDone();
  }

  void start(E event) {
    late StreamSubscription<R> subscription;

    void finish() {
      active.remove(subscription);
      closeIfDone();
    }

    try {
      subscription = _forward(process(event), controller, finish);
    } on Object catch (error, stackTrace) {
      controller.addError(error, stackTrace);
      return;
    }
    active.add(subscription);
  }

  late StreamSubscription<E> upstream;

  void listen() {
    upstream = source.listen(
      start,
      onError: controller.addError,
      onDone: finishSource,
    );
  }

  void pause() {
    upstream.pause();
    for (final subscription in active) {
      subscription.pause();
    }
  }

  void resume() {
    upstream.resume();
    for (final subscription in active) {
      subscription.resume();
    }
  }

  Future<void> cancel() async {
    await upstream.cancel();
    await Future.wait(active.map((subscription) => subscription.cancel()));
  }

  controller = StreamController<R>(
    onListen: listen,
    onPause: pause,
    onResume: resume,
    onCancel: cancel,
  );
  return controller.stream;
}

StreamSubscription<R> _forward<R>(
  Stream<R> results,
  StreamController<R> controller,
  void Function() onDone,
) => results.listen(
  controller.add,
  onError: controller.addError,
  onDone: onDone,
);

/// Drops new events while a previous operation is running.
EventTransformer<E, R> droppable<E, R>() =>
    (source, process) => _SingleActive(source, process).listen(restart: false);

/// Cancels the previous subscription when a new event arrives.
EventTransformer<E, R> restartable<E, R>() =>
    (source, process) => _SingleActive(source, process).listen(restart: true);

// Owns one upstream subscription and at most one active result stream.
final class _SingleActive<E, R> {
  _SingleActive(this._source, this._process);

  final Stream<E> _source;
  final EventMapper<E, R> _process;
  late final StreamController<R> _controller;
  late final StreamSubscription<E> _upstream;
  StreamSubscription<R>? _active;
  bool _sourceDone = false;

  Stream<R> listen({required bool restart}) {
    _controller = StreamController<R>(
      onListen: () => _listen(restart ? _replace : _startIfIdle),
      onPause: _pause,
      onResume: _resume,
      onCancel: _cancel,
    );
    return _controller.stream;
  }

  void _listen(void Function(E) onEvent) {
    _upstream = _source.listen(
      onEvent,
      onError: _controller.addError,
      onDone: _finishSource,
    );
  }

  void _finishSource() {
    _sourceDone = true;
    if (_active == null) unawaited(_controller.close());
  }

  void _finishActive() {
    _active = null;
    if (_sourceDone) unawaited(_controller.close());
  }

  void _startIfIdle(E event) {
    if (_active != null) return _drop(event);
    try {
      _active = _forward(_process(event), _controller, _finishActive);
    } on Object catch (error, stackTrace) {
      _controller.addError(error, stackTrace);
    }
  }

  void _drop(E event) {
    // Let the mapper observe cancellation even for a dropped event.
    final StreamSubscription<R> dropped;
    try {
      dropped = _process(event).listen(null);
    } on Object catch (error, stackTrace) {
      _controller.addError(error, stackTrace);
      return;
    }
    unawaited(dropped.cancel());
  }

  void _replace(E event) {
    unawaited(_active?.cancel());
    _active = null;
    late StreamSubscription<R> subscription;
    void finish() {
      if (identical(_active, subscription)) _finishActive();
    }

    try {
      subscription = _forward(_process(event), _controller, finish);
    } on Object catch (error, stackTrace) {
      _controller.addError(error, stackTrace);
      return;
    }
    _active = subscription;
  }

  void _pause() {
    _upstream.pause();
    _active?.pause();
  }

  void _resume() {
    _upstream.resume();
    _active?.resume();
  }

  Future<void> _cancel() async {
    await _upstream.cancel();
    await _active?.cancel();
  }
}
