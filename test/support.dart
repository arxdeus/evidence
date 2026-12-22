import 'dart:async';

import 'package:evidence/evidence.dart';
import 'package:evidence/inspector.dart';
import 'package:test/test.dart';

/// A listenable from outside the graph.
///
/// It notifies on every write, also from inside a notification.
base class ExternalValue<T> implements ValueListenable<T> {
  ExternalValue(this._value, {this.failsOnRemove = false});

  final bool failsOnRemove;
  final listeners = <void Function()>[];
  T _value;

  @override
  T get value => _value;

  set value(T next) {
    _value = next;
    for (final listener in [...listeners]) {
      listener();
    }
  }

  @override
  void addListener(void Function() listener) => listeners.add(listener);

  @override
  void removeListener(void Function() listener) {
    if (failsOnRemove) throw StateError('remove');
    listeners.remove(listener);
  }
}

/// Lets pending microtasks and zero-length timers run.
Future<void> turn() => Future<void>.delayed(Duration.zero);

/// Fails if [scope] still holds anything that disposal would release.
void expectNoResources(Scope scope) {
  expect(scope.children, isEmpty, reason: 'children');
  expect(scope.usage, (
    subscriptions: 0,
    timers: 0,
    attachments: 0,
    callbacks: 0,
  ));
  expect(scope.bindings, isEmpty, reason: 'bindings');
}
