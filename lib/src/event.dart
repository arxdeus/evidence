import 'dart:async';
import 'dart:collection';

import 'package:evidence/src/common/synchronous_future.dart';
import 'package:evidence/src/describable.dart';
import 'package:evidence/src/diagnostics.dart';
import 'package:evidence/src/trace.dart';

/// A synchronous broadcast channel for one-off events of type [E].
///
/// Unlike a `Fact<T>`, the channel holds no current value. New listeners
/// receive no past events, and equal events are delivered separately.
final class EventChannel<E> implements EvidenceDescribable {
  /// Creates a channel with the diagnostic name [label].
  EventChannel({
    required this.label,
    this.description,
    this.redactFromTrace = false,
  });

  /// The channel name shown in traces.
  @override
  final String label;

  /// A brief description of the channel's purpose.
  @override
  final String? description;

  /// Whether to hide event payloads in the trace log.
  final bool redactFromTrace;

  _EventSubscription<E>? _first;
  _EventSubscription<E>? _last;
  _EventSubscription<E>? _nextPending;
  _EventSubscription<E>? _lastPending;
  bool _isEmitting = false;
  bool _isDisposed = false;

  /// The stream of incoming events.
  Stream<E> get stream => _stream;
  late final _stream = _EventStream<E>(this);

  void _attach(_EventSubscription<E> node) {
    if (_isDisposed) {
      scheduleMicrotask(node._close);
      return;
    }
    node._channel = this;
    node._prev = _last;
    _last?._next = node;
    _first ??= node;
    _last = node;
  }

  void _detach(_EventSubscription<E> node) {
    // Keep the remaining dispatch range valid even if a callback cancels
    // several neighbors and subscribes new listeners in the same turn.
    if (identical(_nextPending, node)) {
      _nextPending = identical(_lastPending, node) ? null : node._next;
    }
    if (identical(_lastPending, node)) _lastPending = node._prev;
    if (identical(_first, node)) _first = node._next;
    if (identical(_last, node)) _last = node._prev;
    node._prev?._next = node._next;
    node._next?._prev = node._prev;
    node._prev = null;
    node._next = null;
    node._channel = null;
  }

  /// Sends [event] to all active listeners.
  @pragma('vm:prefer-inline')
  void emit(E event, {String? source}) {
    if (_isDisposed) return;
    if (Evidence.diagnostics.isFull && TraceLog.global.enabled) {
      _trace(event, source);
    }
    if (_first != null) _dispatch(event);
  }

  void _dispatch(E event) {
    if (_isEmitting) throw StateError('Cannot emit during event delivery');
    _isEmitting = true;
    _nextPending = _first;
    _lastPending = _last;
    try {
      _deliverPending(event);
    } finally {
      _nextPending = null;
      _lastPending = null;
      _isEmitting = false;
      if (_isDisposed) _closeListeners();
    }
  }

  @pragma('vm:prefer-inline')
  void _deliverPending(E event) {
    while (_nextPending != null) {
      final node = _nextPending!;
      _nextPending = identical(node, _lastPending) ? null : node._next;
      node._add(event);
    }
  }

  void _trace(E event, String? source) {
    TraceLog.global.record(
      kind: TraceEntryKind.eventEmitted,
      label: label,
      detail: event,
      ownerLabel: source,
      redacted: redactFromTrace,
    );
  }

  /// Closes the channel. Calling this again is safe.
  void dispose() {
    if (_isDisposed) return;
    _isDisposed = true;
    if (!_isEmitting) _closeListeners();
  }

  void _closeListeners() {
    while (_first != null) {
      final node = _first!;
      _detach(node);
      node._close();
    }
  }
}

final class _EventStream<E> extends Stream<E> {
  const _EventStream(this._channel);

  final EventChannel<E> _channel;

  @override
  bool get isBroadcast => true;

  @override
  StreamSubscription<E> listen(
    void Function(E)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    final node = _EventSubscription<E>(onData, onDone);
    _channel._attach(node);
    return node;
  }
}

// Like pureflow's ReactiveSubscription, the subscription is the list node.
// Typed links let us pass each event directly without storing a current value.
final class _EventSubscription<E> implements StreamSubscription<E> {
  _EventSubscription(void Function(E)? data, void Function()? done) {
    onData(data);
    onDone(done);
  }

  EventChannel<E>? _channel;
  _EventSubscription<E>? _prev;
  _EventSubscription<E>? _next;
  final Zone _zone = Zone.current;
  void Function(E)? _onData;
  void Function()? _onDone;
  ListQueue<E>? _buffer;
  int _pauses = 0;
  bool _closing = false;
  bool _canceled = false;

  void _add(E event) {
    if (isPaused || _buffer != null) {
      (_buffer ??= ListQueue<E>()).addLast(event);
    } else {
      _deliver(event);
    }
  }

  void _deliver(E event) {
    if (_onData case final handler?) {
      _zone.runUnaryGuarded(handler, event);
    }
  }

  void _close() {
    _closing = true;
    if (_canceled || isPaused || _buffer != null) return;
    final done = _onDone;
    _clear();
    if (done != null) _zone.runGuarded(done);
  }

  void _clear() {
    _canceled = true;
    _buffer = null;
    _onData = null;
    _onDone = null;
  }

  @override
  Future<void> cancel() {
    _channel?._detach(this);
    _clear();
    return const SynchronousFuture<void>(null);
  }

  @override
  void onData(void Function(E)? handleData) {
    _onData = handleData == null
        ? null
        : _zone.registerUnaryCallback(handleData);
  }

  @override
  void onDone(void Function()? handleDone) {
    _onDone = handleDone == null ? null : _zone.registerCallback(handleDone);
  }

  @override
  void onError(Function? handleError) {
    // The channel never emits error events. Callback failures go to the zone.
  }

  @override
  bool get isPaused => _pauses > 0;

  @override
  void pause([Future<void>? resumeSignal]) {
    if (_canceled) return;
    _pauses++;
    if (resumeSignal != null) unawaited(resumeSignal.whenComplete(resume));
  }

  @override
  void resume() {
    if (!isPaused || _canceled) return;
    _pauses--;
    if (!isPaused && (_closing || _buffer != null)) _scheduleDrain();
  }

  bool _scheduled = false;

  void _scheduleDrain() {
    if (_scheduled) return;
    _scheduled = true;
    scheduleMicrotask(_drain);
  }

  void _drain() {
    if (_buffer case final queue? when !_canceled && !isPaused) {
      _deliver(queue.removeFirst());
      if (queue.isEmpty) _buffer = null;
    }
    _scheduled = false;
    if (_canceled || isPaused) return;
    if (_buffer != null) {
      _scheduleDrain();
    } else if (_closing) {
      _close();
    }
  }

  @override
  Future<T> asFuture<T>([T? futureValue]) {
    final value = switch (futureValue) {
      final T result => result,
      _ => throw ArgumentError.notNull('futureValue'),
    };
    final completer = Completer<T>();
    onDone(() => completer.complete(value));
    return completer.future;
  }
}
