import 'dart:async';

import 'package:evidence/evidence.dart';
import 'package:evidence/inspector.dart';
import 'package:test/test.dart';

import 'support.dart';

const _day = Duration(days: 1);

void main() {
  for (final (name, mode) in const [
    ('no', Diagnostics.disabled()),
    ('error', Diagnostics.errors()),
    ('full', Diagnostics.full()),
  ]) {
    group('with $name diagnostics', () {
      test('an empty scope is disposed synchronously', () {
        final scope = Scope(diagnostics: mode);
        expectNoResources(scope);
        expect(scope.dispose(), isNull);
        expect(scope.isDisposed, isTrue);
        expect(scope.child().isDisposed, isTrue, reason: 'late child');
      });

      test('disposal releases resources in a fixed order', () async {
        final log = <String>[];
        final scope = Scope(
          diagnostics: mode,
          errorReporter: (error, stack, {meta}) =>
              log.add('error:${meta?['phase']}'),
        );
        final first = scope.child();
        final snapshot = scope.children;
        first.onDispose(() => log.add('first'));
        scope.child().onDispose(() => log.add('second:${first.parent}'));
        expect((snapshot.length, scope.children.length), (1, 2));

        final gate = Completer<void>();
        final stream = StreamController<int>(sync: true)
          ..onCancel = () {
            log.add('cancel');
            return gate.future;
          };
        scope.listen(stream.stream, (_) {});
        final timer = scope.periodic(_day, () {})!;
        final condition = scope.source(true);
        scope.when(condition)
          ..effect(
            exit: () => log.add(
              'exit:${timer.isActive}:${scope.isActive}:${scope.isDisposed}',
            ),
          )
          ..effect(exit: () => log.add('exit2'));
        scope
          ..onDispose(() => throw StateError('cleanup'))
          ..onDispose(() {
            expectNoResources(scope);
            log.add('callback');
            scope.onDispose(() => log.add('late'));
            expect(scope.dispose(), isNull, reason: 'reentrant disposal');
          });
        expect(scope.bindings, hasLength(mode.isFull ? 4 : 0));

        final pending = scope.dispose();
        expect(pending, isA<Future<void>>());
        expect((scope.isDisposed, scope.dispose()), (true, null));
        expect(log, [
          'exit:false:false:false',
          'exit2',
          'second:null',
          'first',
          'cancel',
          'callback',
          'late',
        ]);

        var done = false;
        final completion = Future.value(pending).then((_) => done = true);
        await turn();
        expect((done, log.last), (false, 'error:dispose'));
        gate.complete();
        await completion;
        expectNoResources(scope);
        await stream.close();
      });

      test('a wait replaced by its key leaves nothing behind', () async {
        final scope = Scope(diagnostics: mode);
        final flag = scope.source(false);
        final previous = scope.waitUntil(flag, (v) => v, key: 'key');
        final events = StreamController<int>(sync: true);
        final next = scope.waitForEvent(
          events.stream,
          (v) => v == 1,
          key: 'key',
          timeout: _day,
        );
        expect((scope.usage.subscriptions, scope.usage.timers), (1, 1));
        expect(scope.usage.attachments, 0);

        events.add(1);
        expectNoResources(scope);
        expect(
          (await previous, await next),
          (
            WaitOutcome.canceled,
            WaitOutcome.matched,
          ),
        );
        await events.close();
      });
    });
  }

  group('disposal', () {
    test('called from an exit still returns the pending cancellation', () {
      final scope = Scope();
      final gate = Completer<void>();
      final stream = StreamController<int>(sync: true)
        ..onCancel = () => gate.future;
      scope.listen(stream.stream, (_) {});
      scope.when(scope.source(true)).effect(exit: scope.dispose);

      final pending = scope.dispose();
      gate.complete();
      expect(pending, isA<Future<void>>());
      unawaited(stream.close());
    });

    test('called from an exit runs the other exits before children', () {
      final scope = Scope();
      final log = <String>[];
      scope.child().onDispose(() => log.add('child'));
      scope.when(scope.source(true))
        ..effect(exit: scope.dispose)
        ..effect(exit: () => log.add('exit'));

      scope.dispose();
      expect(log, ['exit', 'child']);
    });

    test('continues after a listener cannot be removed', () {
      final errors = <Object>[];
      final scope = Scope(errorReporter: (e, _, {meta}) => errors.add(e));
      final bad = ExternalValue(1, failsOnRemove: true);
      final good = ExternalValue(1);
      final child = scope.child();
      scope
        ..onChange(bad, (_, _) {})
        ..onChange(good, (_, _) {})
        ..dispose();

      expect(good.listeners, isEmpty);
      expect((child.isDisposed, scope.isDisposed), (true, true));
      expect(errors, hasLength(1));
    });

    test('reports every failed cleanup and still completes', () async {
      final errors = <Object>[];
      final scope = Scope(errorReporter: (e, _, {meta}) => errors.add(e));
      final stream = Stream<int>.multi(
        (controller) => controller.onCancel = () => throw StateError('cancel'),
      );
      scope
        ..listen(stream, (_) {})
        ..onDispose(() => throw StateError('callback'));
      await scope.dispose();
      expect(errors, hasLength(2));

      // Nothing is left to wait for the scope, so the release runs now.
      scope
        ..attach(() => throw StateError('late release'))
        ..onDispose(() => throw StateError('late callback'));
      await turn();
      expect(errors, hasLength(4));
    });

    test('releases only the facts and bindings of that branch', () {
      final root = Scope();
      final branch = root.child();
      final input = root.source(1);
      final local = branch.derived(() => input.value + 1)..keepAlive();
      final any = root.any();
      final seen = <int>[];
      branch
        ..prove(any, true)
        ..proveBy(any, () => input.value > 0)
        ..onChange(input, (_, value) => seen.add(value));
      expect(any.value, isTrue);

      branch.dispose();
      expect((local.isDisposed, any.value), (true, false));
      expect((input.isDisposed, input.hasListeners), (false, false));
      input.value = 2;
      expect(seen, isEmpty);
      expect(root.children, isEmpty);
    });

    test('leaves no way to create facts', () {
      final scope = Scope()..dispose();
      expect(() => scope.source(0), throwsStateError);
    });
  });

  test('a proof whose listener disposes the scope is withdrawn', () {
    final root = Scope();
    final scope = root.child();
    final fact = root.any();
    fact.addListener(() {
      if (fact.value) scope.dispose();
    });
    scope.prove(fact, true);
    expect((scope.isDisposed, fact.value), (true, false));
  });

  test('a timer canceled by its handle leaves the scope', () {
    final scope = Scope(diagnostics: const Diagnostics.full());
    final timer = scope.periodic(_day, () {})!..cancel();
    expect(timer.isActive, isFalse);
    expectNoResources(scope);
  });

  test('bindings reject facts and events of another tree', () {
    final scope = Scope();
    final other = Scope();
    final fact = other.source(false);
    final event = other.event<int>(label: 'foreign');
    expect(() => scope.onChange(fact, (_, _) {}), throwsStateError);
    expect(() => scope.when(fact).effect(), throwsStateError);
    expect(() => scope.prove(other.any(), true), throwsStateError);
    expect(() => scope.on(event, (_) {}), throwsStateError);
  });

  test('a custom operator is released and inspected like a built-in one', () {
    final log = <String>[];
    final scope = Scope(label: 'app', diagnostics: const Diagnostics.full());
    final ready = scope.source(true, label: 'ready');
    scope
      ..attach(
        () => log.add('leave'),
        describe: () => ScopeBinding('join', label: 'lobby', source: ready),
      )
      ..onChange(ready, (_, _) {})
      ..periodic(const Duration(days: 1), () {})
      ..when(ready).effect();

    expect(
      [for (final b in scope.bindings) (b.kind, b.label, b.sourceLabel)],
      [
        ('join', 'lobby', 'ready'),
        ('onChange', 'app.onChange.ready', 'ready'),
        ('periodic', 'app.periodic', null),
        ('when.effect', 'app.when.effect', 'ready'),
      ],
    );
    expect(scope.bindings.map((b) => b.isReaction), [
      false,
      false,
      false,
      true,
    ]);
    final snapshot = scope.inspect();
    final bound = snapshot.bindingsOf(snapshot.facts.single.id);
    expect(bound.map((binding) => binding.kind), [
      'join',
      'onChange',
      'when.effect',
    ]);

    scope.dispose();
    expect(log, ['leave']);
    expectNoResources(scope);
    scope.attach(() => log.add('late'));
    expect(log, ['leave', 'late']);
  });

  group('onChange', () {
    test('passes both values and reports a failing handler', () {
      final reports = <Object?>[];
      final scope = Scope(
        errorReporter: (e, _, {meta}) => reports.add(meta?['reaction']),
      );
      final source = scope.source(1);
      final log = <(int?, int)>[];
      scope
        ..onChange(source, (_, _) => throw StateError('no'), label: 'bad')
        ..onChange(source, (a, b) => log.add((a, b)), fireImmediately: true);
      source
        ..value = 2
        ..value = 3;
      expect(log, [(null, 1), (1, 2), (2, 3)]);
      expect(reports, ['bad', 'bad']);
    });

    test('ignores repeats of an external value but trusts a fact', () {
      final scope = Scope();
      final external = ExternalValue(1);
      final items = <int>[];
      final fact = scope.source(items, equality: (_, _) => false);
      var calls = 0;
      scope
        ..onChange(external, (_, _) => calls++)
        ..onChange(fact, (_, _) => calls++);
      external.value = 1;
      expect(calls, 0);
      fact.value = items;
      expect(calls, 1);
    });
  });

  test('errors of streams, timers and handlers reach the reporter', () async {
    final errors = <String>[];
    final scope = Scope(errorReporter: (e, _, {meta}) => errors.add('$e'));
    final stream = StreamController<int>(sync: true);
    scope
      ..listen(
        stream.stream,
        (_) => throw const FormatException('data'),
        onDone: () => throw const FormatException('done'),
      )
      ..delay(Duration.zero, () => throw const FormatException('timer'));
    stream
      ..add(1)
      ..addError(const FormatException('stream'));
    await stream.close();
    await turn();
    expect(errors, [
      for (final name in ['data', 'stream', 'done', 'timer'])
        'FormatException: $name',
    ]);
  });

  test('bind publishes mapped events and a final value', () async {
    final scope = Scope();
    final target = scope.source('');
    final stream = StreamController<int>(sync: true);
    scope.bind(stream.stream, target, (n) => 'n$n', onDone: () => 'done');

    stream.add(1);
    expect(target.value, 'n1');
    await stream.close();
    expect((target.value, scope.usage.subscriptions), ('done', 0));
  });

  group('waits', () {
    late Scope scope;
    late List<Object> errors;
    setUp(() {
      errors = [];
      scope = Scope(errorReporter: (error, _, {meta}) => errors.add(error));
    });
    tearDown(() => expectNoResources(scope));

    test('match an event sent during listen', () async {
      final events = Stream<int>.multi((c) => c.addSync(1));
      final outcome = await scope.waitForEvent(events, (v) => v == 1);
      expect(outcome, WaitOutcome.matched);
    });

    test('match the current or a later value', () async {
      final source = scope.source(1);
      final now = scope.waitUntil(source, (v) => v == 1);
      expect(await now, WaitOutcome.matched);
      final later = scope.waitUntil(source, (v) => v == 2);
      source.value = 2;
      expect(await later, WaitOutcome.matched);
      expect(source.hasListeners, isFalse);
    });

    test('tell a timeout from an elapsed delay', () async {
      const soon = Duration(milliseconds: 1);
      expect(await scope.wait(soon), isTrue);
      final never = scope.waitUntil(
        scope.source(1),
        (v) => v == 2,
        timeout: soon,
      );
      expect(await never, WaitOutcome.timedOut);
    });

    test('are canceled by key', () async {
      final delay = scope.wait(_day, key: 1);
      final value = scope.waitUntil(scope.source(1), (v) => v == 2, key: 2);
      scope
        ..cancelWait(1)
        ..cancelWait(2);
      expect((await delay, await value), (false, WaitOutcome.canceled));
    });

    test('tell a closed stream from a failed one', () async {
      const none = Stream<int>.empty();
      final closed = await scope.waitForEvent(none, (_) => true);
      expect(closed, WaitOutcome.closed);

      Future<WaitOutcome> fail([void Function(Object, StackTrace)? onError]) =>
          scope.waitForEvent(
            Stream<int>.error('broken'),
            (_) => true,
            onError: onError,
          );
      expect(await fail(), WaitOutcome.failed);
      expect(errors, ['broken']);
      final own = <Object>[];
      expect(await fail((error, _) => own.add(error)), WaitOutcome.failed);
      expect((own.length, errors.length), (1, 1));
      final bad = fail((_, _) => throw StateError('handler'));
      expect(await bad, WaitOutcome.failed);
      expect(errors.last, isStateError);
    });

    test('close when the awaited fact is disposed', () async {
      final owner = scope.child();
      final source = owner.source(1);
      final waiting = scope.waitUntil(source, (v) => v == 2);
      await owner.dispose();
      expect(await waiting, WaitOutcome.closed);

      final late = scope.waitUntil(source, (v) => v == 2);
      expect(await late, WaitOutcome.closed);
      final last = scope.waitUntil(source, (v) => v == 1);
      expect(await last, WaitOutcome.matched);
    });

    test('fail when the condition throws', () async {
      final waiting = scope.waitUntil(
        scope.source(1),
        (_) => throw StateError('condition'),
      );
      expect(await waiting, WaitOutcome.failed);
      expect(errors, [isStateError]);
    });

    test('outlast a failure of the awaited rule', () async {
      final input = scope.source(2);
      final rule = scope.derived(() => 10 ~/ input.value);
      expect(rule.value, 5);
      input.value = 0;
      final waiting = scope.waitUntil(rule, (v) => v == 5);
      expect(errors, hasLength(1));
      // The same value as before the failure.
      input.value = 2;
      expect(await waiting, WaitOutcome.matched);
    });

    test('are canceled when the scope is disposed', () async {
      final delay = scope.wait(_day);
      final value = scope.waitUntil(scope.source(1), (v) => v == 2);
      await scope.dispose();
      expect((await delay, await value), (false, WaitOutcome.canceled));
      expect(await scope.wait(Duration.zero), isFalse);
    });
  });
}
