/// Sees what happens to facts and events.
///
/// The core works without one and only checks [current] for `null`.
abstract base class Observer {
  /// Creates an observer that ignores everything.
  const Observer();

  /// The observer of this isolate, if any.
  static Observer? current;

  /// A fact or an event has been created.
  void created(Object source) {}

  /// The outcome of [fact] has changed. A failed rule has a `FactFailure`.
  void changed(Object fact, Object? before, Object? after) {}

  /// [event] is about to deliver [payload].
  void emitted(Object event, Object? payload) {}
}
