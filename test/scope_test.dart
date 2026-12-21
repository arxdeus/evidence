import 'dart:async';

import 'package:evidence/evidence.dart';

void check(bool condition, String message) {
  if (!condition) throw StateError(message);
}

void checkEmpty(Scope scope) {
  check(
    scope.children.isEmpty &&
        scope.timerCount == 0 &&
        scope.subscriptionCount == 0 &&
        scope.listenableBindingCount == 0 &&
        scope.disposeCallbackCount == 0 &&
        scope.bindings.isEmpty,
    'Unexpected resources: ${scope.label}',
  );
}

Future<void> main() async {
  for (final mode in const [
    Diagnostics.disabled(),
    Diagnostics.errors(),
    Diagnostics.full(),
  ]) {
    Evidence.configure(diagnostics: mode);
    final empty = Scope(label: 'empty');
    checkEmpty(empty);
    check(
      empty.dispose() == null && empty.isDisposed,
      'Empty disposal must be synchronous',
    );
    check(empty.child().isDisposed, 'Late child survived');
    await teardown(mode.isFull);
    await waits();
  }
}

Future<void> teardown(bool full) async {
  final log = <String>[];
  final scope = Scope(
    label: 'root',
    errorReporter: (error, stack, {meta}) => log.add('error:${meta?['phase']}'),
  );
  final first = scope.child();
  final snapshot = scope.children;
  scope.own(first);
  first.onDispose(() => log.add('first'));
  scope.child().onDispose(() => log.add('second:${first.parent == null}'));
  check(
    snapshot.length == 1 && scope.children.length == 2,
    'Child snapshot changed or duplicate ownership',
  );
  final gate = Completer<void>();
  final stream = StreamController<int>(
    onCancel: () {
      log.add('cancel');
      return gate.future;
    },
  );
  scope.listen(stream.stream, (_) {});
  final timer = scope.periodic(const Duration(days: 1), () {})!;
  final condition = MutableFact(true);
  scope.effectWhile(
    condition,
    exit: () =>
        log.add('exit:${timer.isActive}:${scope.isActive}:${scope.isDisposed}'),
  );
  scope.effectWhile(condition, exit: () => log.add('exit2'));
  scope.onDispose(() => throw StateError('cleanup'));
  scope.onDispose(() {
    checkEmpty(scope);
    log.add('callback');
    scope.onDispose(() => log.add('late'));
    check(scope.dispose() == null, 'Reentrant dispose returned work');
  });
  check(scope.bindings.length == (full ? 4 : 0), 'Binding diagnostics');
  final pending = scope.dispose();
  if (pending is! Future<void>) throw StateError('Expected async disposal');
  check(scope.isDisposed && scope.dispose() == null, 'Async disposal state');
  check(
    log.join(',') ==
        'exit:false:false:false,exit2,second:true,first,cancel,callback,late',
    'Cleanup order: $log',
  );
  var done = false;
  final completion = pending.then((_) => done = true);
  await Future<void>.delayed(Duration.zero);
  check(
    !done && log.last == 'error:dispose',
    'Cancellation or error reporting: $log',
  );
  gate.complete();
  await completion.timeout(const Duration(seconds: 5));
  await stream.close();
  checkEmpty(scope);
}

Future<void> waits() async {
  final scope = Scope(label: 'waits');
  final flag = MutableFact(false);
  final previous = scope.waitUntil(flag, (v) => v, key: 'key');
  final events = StreamController<int>(sync: true);
  final next = scope.waitForEvent(
    events.stream,
    (v) => v == 1,
    key: 'key',
    timeout: const Duration(days: 1),
  );
  check(
    scope.subscriptionCount == 1 &&
        scope.listenableBindingCount == 0 &&
        scope.timerCount == 1 &&
        scope.disposeCallbackCount == 1,
    'Wait replacement',
  );
  events.add(1);
  checkEmpty(scope);
  check(!await previous && await next, 'Wait results');
  await events.close();
  final waiting = scope.wait(const Duration(days: 1));
  await scope.dispose();
  check(!await waiting, 'Disposed wait succeeded');
  checkEmpty(scope);
}
