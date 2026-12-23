import 'dart:async';

import 'package:evidence/src/observer.dart';
import 'package:evidence/src/subscription.dart';
import 'package:meta/meta.dart';

/// A trigger with a payload.
///
/// Unlike a `Fact`, an event has no current value: a new listener does not hear
/// of past payloads, and equal payloads are delivered separately.
final class Event<E> {
  /// Creates an event. The inspector shows it as [label].
  Event({this.label}) {
    Observer.current?.created(this);
  }

  /// The name shown by the inspector.
  final String? label;

  /// Copied on change while [emit] iterates over it.
  List<_EventSubscription<E>>? _subscriptions;
  bool _isEmitting = false;

  /// The payloads, delivered while [emit] runs.
  ///
  /// A paused subscription receives them after it resumes.
  Stream<E> get stream => _EventStream(this);

  /// Delivers [payload] to the listeners subscribed at this moment.
  ///
  /// The error of a listener goes to its zone and does not stop the others.
  /// Throws a [StateError] if a listener of this event calls it.
  void emit(E payload) {
    Observer.current?.emitted(this, payload);
    final subscriptions = _subscriptions;
    if (subscriptions == null) return;
    if (_isEmitting) throw StateError('Cannot emit an event from its listener');
    _isEmitting = true;
    try {
      for (var i = 0; i < subscriptions.length; i++) {
        subscriptions[i].add(payload);
      }
    } finally {
      _isEmitting = false;
    }
  }

  void _attach(_EventSubscription<E> subscription) {
    final subscriptions = _subscriptions;
    if (subscriptions == null) {
      _subscriptions = [subscription];
    } else if (_isEmitting) {
      _subscriptions = [...subscriptions, subscription];
    } else {
      subscriptions.add(subscription);
    }
  }

  void _detach(_EventSubscription<E> subscription) {
    var subscriptions = _subscriptions!;
    if (subscriptions.length == 1) {
      _subscriptions = null;
      return;
    }
    if (_isEmitting) _subscriptions = subscriptions = [...subscriptions];
    var index = subscriptions.length - 1;
    while (!identical(subscriptions[index], subscription)) {
      index--;
    }
    subscriptions.removeAt(index);
  }
}

@immutable
final class _EventStream<E> extends Stream<E> {
  const _EventStream(this._event);

  final Event<E> _event;

  @override
  bool get isBroadcast => true;

  @override
  StreamSubscription<E> listen(
    void Function(E payload)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _EventSubscription(_event, onData);

  // A StreamBuilder must not subscribe again on every build.
  @override
  bool operator ==(Object other) =>
      other is _EventStream && identical(other._event, _event);

  @override
  int get hashCode => identityHashCode(_event);
}

final class _EventSubscription<E> extends SyncSubscription<E> {
  _EventSubscription(Event<E> event, super.onData) : _event = event {
    event._attach(this);
  }

  Event<E>? _event;

  @override
  bool get isCanceled => _event == null;

  @override
  void detach() {
    _event!._detach(this);
    _event = null;
  }
}
