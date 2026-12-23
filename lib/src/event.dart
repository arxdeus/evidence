import 'dart:async';

import 'package:evidence/src/observer.dart';
import 'package:evidence/src/subscription.dart';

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
  Stream<E> get stream =>
      SyncStream(this, (onData) => _EventSubscription(this, onData));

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
      _deliver(payload, subscriptions);
    } finally {
      _isEmitting = false;
    }
  }

  static void _deliver<E>(
    E payload,
    List<_EventSubscription<E>> subscriptions,
  ) {
    for (var i = 0; i < subscriptions.length; i++) {
      subscriptions[i].add(payload);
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
