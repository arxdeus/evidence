import 'dart:async';

import 'package:evidence/evidence.dart';
import 'package:test/test.dart' as t;

export 'package:test/test.dart' hide test;

/// The errors that have reached the zone of the running [test].
final errors = <Object>[];

/// Runs [body] in a zone that collects uncaught [errors].
void test(String name, FutureOr<void> Function() body) => t.test(name, () {
  errors.clear();
  final done = Completer<void>();
  runZonedGuarded(() async {
    try {
      await body();
      done.complete();
    } on Object catch (error, stack) {
      done.completeError(error, stack);
    }
  }, (error, _) => errors.add(error));
  return done.future;
});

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

/// Subscribes a listener that does nothing, to keep a rule up to date.
extension Subscribed<F extends ValueListenable<Object?>> on F {
  F subscribed() => this..addListener(_ignore);
  void unsubscribe() => removeListener(_ignore);
}

void _ignore() {}

/// Lets pending microtasks and zero-length timers run.
Future<void> turn() => Future<void>.delayed(Duration.zero);
