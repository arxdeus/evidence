import 'dart:async';

import 'package:evidence/src/next/observer.dart';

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

  final _controller = StreamController<E>.broadcast(sync: true);

  /// The payloads, delivered while [emit] runs.
  ///
  /// A paused subscription receives them after it resumes.
  Stream<E> get stream => _controller.stream;

  /// Delivers [payload] to the listeners subscribed at this moment.
  ///
  /// The error of a listener goes to its zone and does not stop the others.
  /// Throws a [StateError] if a listener of this event calls it.
  void emit(E payload) {
    Observer.current?.emitted(this, payload);
    _controller.add(payload);
  }
}
