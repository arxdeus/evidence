import 'dart:async';
import 'dart:collection';

import 'package:evidence/src/base_subscription.dart';
import 'package:evidence/src/inspector/diagnostics.dart';
import 'package:evidence/src/inspector/trace.dart';
import 'package:evidence/src/scope/scope.dart';
import 'package:meta/meta.dart';

enum _DispatchState { idle, emitting, disposed }

enum _SubscriptionState {
  /// Accepts events.
  open,

  /// The source has closed. `onDone` waits for buffered events.
  closing,

  /// Canceled or done. No callback runs again.
  canceled,
}

/// A synchronous broadcast source of one-off events of type [E].
///
/// Unlike a `Fact<T>`, an event holds no current value. New listeners
/// receive no past events, and equal events are delivered separately.
final class Event<E> implements Describable {
  /// Creates an event source owned by [scope]. Use `scope.event` instead.
  @internal
  Event.internal({
    required this.scope,
    required this.label,
    this.description,
    bool redactFromTrace = false,
  }) : _redacted = redactFromTrace;

  /// The name shown in traces.
  @override
  final String label;

  /// A brief description of what the event means.
  @override
  final String? description;

  /// The owner, which also receives traces and callback errors.
  final Scope scope;

  final bool _redacted;

  _EventSubscription<E>? _first;
  _EventSubscription<E>? _last;

  // The listeners still waiting for the current event, both ends inclusive.
  // The end is fixed when delivery starts, so later listeners are excluded.
  _EventSubscription<E>? _nextPending;
  _EventSubscription<E>? _lastPending;

  _DispatchState _state = _DispatchState.idle;
  bool get _isDisposed => _state == _DispatchState.disposed;

  /// The stream of incoming events.
  Stream<E> get stream => _stream;
  late final _stream = _EventStream<E>(this);

  void _attach(_EventSubscription<E> node) {
    if (_isDisposed) {
      scheduleMicrotask(node._close);
      return;
    }
    node._event = this;
    node._prev = _last;
    _last?._next = node;
    _first ??= node;
    _last = node;
  }

  void _detach(_EventSubscription<E> node) {
    // A callback may cancel any listener, including either end of the range.
    if (identical(node, _nextPending)) _nextPending = _pendingAfter(node);
    if (identical(node, _lastPending)) _lastPending = node._prev;
    if (identical(node, _first)) _first = node._next;
    if (identical(node, _last)) _last = node._prev;
    node._prev?._next = node._next;
    node._next?._prev = node._prev;
    node._prev = null;
    node._next = null;
    node._event = null;
  }

  @pragma('vm:prefer-inline')
  _EventSubscription<E>? _pendingAfter(_EventSubscription<E> node) =>
      identical(node, _lastPending) ? null : node._next;

  /// Synchronously sends [event] to the listeners subscribed at this moment.
  ///
  /// Listeners added by a callback miss this event, and listeners canceled by
  /// a callback are skipped. A paused listener receives it after resuming.
  /// Throws a [StateError] if called by a listener during delivery.
  /// Does nothing once disposed.
  @pragma('vm:prefer-inline')
  void emit(E event, {String? source}) {
    if (_isDisposed) return;
    if (scope.diagnostics.isFull) _trace(event, source);
    if (_first != null) _dispatch(event);
  }

  void _dispatch(E event) {
    if (_state == _DispatchState.emitting) {
      throw StateError('Cannot emit during event delivery');
    }
    _state = _DispatchState.emitting;
    _nextPending = _first;
    _lastPending = _last;
    try {
      _deliverPending(event);
    } finally {
      _finishDispatch();
    }
  }

  @pragma('vm:prefer-inline')
  void _deliverPending(E event) {
    for (var node = _nextPending; node != null; node = _nextPending) {
      // Advance first: the callback may cancel its own subscription.
      _nextPending = _pendingAfter(node);
      node._add(event);
    }
  }

  @pragma('vm:prefer-inline')
  void _finishDispatch() {
    _nextPending = null;
    _lastPending = null;
    if (_isDisposed) return _closeListeners();
    _state = _DispatchState.idle;
  }

  void _trace(E event, String? source) {
    scope.trace.record(
      scopeId: scope.id,
      kind: TraceEntryKind.eventEmitted,
      label: label,
      detail: event,
      ownerLabel: source,
      redacted: _redacted,
    );
  }

  /// Closes the stream. Calling this again is safe.
  ///
  /// If called during delivery, listeners close after the current event.
  void dispose() {
    if (_isDisposed) return;
    final wasIdle = _state == _DispatchState.idle;
    _state = _DispatchState.disposed;
    if (wasIdle) _closeListeners();
  }

  void _closeListeners() {
    for (var node = _first; node != null; node = _first) {
      _detach(node);
      node._close();
    }
  }
}

final class _EventStream<E> extends Stream<E> {
  const _EventStream(this._event);

  final Event<E> _event;

  @override
  bool get isBroadcast => true;

  @override
  StreamSubscription<E> listen(
    void Function(E)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    final node = _EventSubscription<E>(_event.scope, onData, onDone);
    _event._attach(node);
    return node;
  }
}

// The subscription is its own list node, so delivery allocates nothing.
final class _EventSubscription<E> with BaseSubscription<E> {
  _EventSubscription(
    this._scope,
    void Function(E)? onData,
    void Function()? onDone,
  ) {
    dataHandler = onData;
    doneHandler = onDone;
  }

  Event<E>? _event;
  _EventSubscription<E>? _prev;
  _EventSubscription<E>? _next;
  final Scope _scope;

  _SubscriptionState _state = _SubscriptionState.open;

  // Events held back by a pause. Stays set until the last one is delivered,
  // so new events queue behind it.
  ListQueue<E>? _buffer;
  bool _isDrainScheduled = false;

  @override
  bool get isCanceled => _state == _SubscriptionState.canceled;

  @pragma('vm:prefer-inline')
  void _add(E event) {
    if (isPaused || _buffer != null) {
      (_buffer ??= ListQueue<E>()).addLast(event);
    } else {
      _deliver(event);
    }
  }

  @pragma('vm:prefer-inline')
  void _deliver(E event) {
    try {
      dataHandler?.call(event);
    } on Object catch (error, stackTrace) {
      _report(error, stackTrace);
    }
  }

  void _close() {
    if (isCanceled) return;
    _state = _SubscriptionState.closing;
    if (isPaused || _buffer != null) return;
    final done = doneHandler;
    _clear();
    try {
      done?.call();
    } on Object catch (error, stackTrace) {
      _report(error, stackTrace);
    }
  }

  void _report(Object error, StackTrace stackTrace) {
    _scope.report(error, stackTrace);
  }

  void _clear() {
    _state = _SubscriptionState.canceled;
    _buffer = null;
    dataHandler = null;
    doneHandler = null;
  }

  @override
  Future<void> cancel() {
    _event?._detach(this);
    _clear();
    return Future<void>.value();
  }

  @override
  void handleResume() {
    if (_state == _SubscriptionState.closing || _buffer != null) {
      _scheduleDrain();
    }
  }

  void _scheduleDrain() {
    if (_isDrainScheduled) return;
    _isDrainScheduled = true;
    scheduleMicrotask(_drain);
  }

  // Delivers one event per microtask, so a callback can pause or cancel
  // before the next one.
  void _drain() {
    if (_buffer case final buffer? when !isPaused) {
      _deliver(buffer.removeFirst());
      if (buffer.isEmpty) _buffer = null;
    }
    _isDrainScheduled = false;
    if (isCanceled || isPaused) return;
    if (_buffer != null) {
      _scheduleDrain();
    } else if (_state == _SubscriptionState.closing) {
      _close();
    }
  }
}
