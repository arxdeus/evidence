// The app that the tests inspect. It does not know about DevTools.
import 'dart:async';
import 'dart:io';

import 'package:evidence/evidence.dart';

final class User {
  const User(this.name);

  final String name;

  @override
  String toString() => throw StateError('DevTools has called $name');
}

final class Session {
  final user = Fact<User?>(const User('Ann'));
}

final class Cart with Scope {
  Cart() {
    onChange(items, (_, _) {});
  }

  late final items = fact(const <String>[], label: 'items');
  late final count = derived(() => items.value.length);
  late final isEmpty = derived(() => count.value == 0);
  late final checkedOut = event<int>(label: 'checkedOut');
  late final requests = pipeline(transformer: sequential());
}

void main() => runZonedGuarded(_run, (_, _) {});

void _run() {
  final app = Scope();
  final session = Session();
  final cart = app.own(Cart());
  final broken = Fact.derived<int>(
    () => throw StateError('no price'),
    label: 'broken',
  );
  final lazy = Fact.derived(() => cart.count.value * 2, label: 'lazy');
  final sum = Fact.derived(
    () => cart.count.value + cart.items.value.length,
    label: 'sum',
  )..value;
  final many = [for (var i = 0; i < 60; i++) Fact(i, label: 'many')];
  final total = Fact.derived(
    () => many.fold(0, (sum, fact) => sum + fact.value),
    label: 'total',
  )..value;
  app
    ..on(cart.checkedOut, (_) {})
    ..when(cart.isEmpty, (empty) => empty.keepAlive(session.user))
    ..periodic(const Duration(hours: 1), () {});
  broken.addListener(() {});
  cart.items.value = ['tea', 'milk'];
  for (var i = 0; i < 3; i++) {
    unawaited(
      cart.requests.run((_) => Future<void>.delayed(const Duration(hours: 1))),
    );
  }
  stdout.writeln('ready');
  Timer.periodic(const Duration(seconds: 1), (_) {
    // Keeps everything reachable.
    [app, session, cart, broken, lazy, sum, total].hashCode;
  });
}
