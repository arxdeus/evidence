part of 'package:evidence/src/fact.dart';

/// Only sources with direct listeners need a list or a pending batch value.
final class _ListenerList<T> {
  _ListenerNode? newest;
  _ListenerNode? oldest;
  int count = 0;

  T? before;
  int? pendingRevision;

  void cancelPublication() {
    before = null;
    pendingRevision = null;
  }
}

/// Simple node for callback listeners.
class _ListenerNode {
  _ListenerNode(this.callback);

  VoidCallback callback;
  _ListenerNode? prev;
  _ListenerNode? next;
  bool removed = false;

  // Only stream subscriptions need a completion signal.
  void onSourceDisposed() {}
}
