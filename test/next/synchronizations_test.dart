import 'dart:async';

import 'package:evidence/src/next/evidence.dart';

import 'support.dart';

const _day = Duration(days: 1);

void main() {
  late Scope scope;
  late List<Object?> log;
  setUp(() {
    scope = Scope();
    log = [];
  });

  group('on', () {
    test('ends with the listening scope', () {
      final event = Event<int>();
      scope.on(event, (payload) {
        log.add(payload);
        if (payload == 2) throw StateError('handler');
      });
      event
        ..emit(1)
        ..emit(2);
      scope.dispose();
      event.emit(3);
      expect(
        [log, errors],
        [
          [1, 2],
          [isStateError],
        ],
      );
    });

    test('connects two concepts that do not know each other', () {
      final checkedOut = Event<String>();
      final user = MutableFact<String?>(null);
      scope.on(checkedOut, (item) {
        if (user.value == null) return;
        log.add(item);
      });
      checkedOut.emit('tea');
      user.value = 'Ann';
      checkedOut.emit('coffee');
      expect(log, ['coffee']);
    });
  });

  group('listen', () {
    test('forgets a stream that has ended', () async {
      final stream = StreamController<int>(sync: true);
      scope.listen(stream.stream, log.add, onDone: () => log.add('done'));
      stream.add(1);
      await stream.close();
      expect(
        [log, scope.owned],
        [
          [1, 'done'],
          isEmpty,
        ],
      );
    });

    test('passes errors to its handler or to the zone', () async {
      scope
        ..listen(
          Stream<int>.error('own'),
          (_) {},
          onError: (e, _) => log.add(e),
        )
        ..listen(Stream<int>.error('zone'), (_) {});
      await turn();
      expect(
        [log, errors],
        [
          ['own'],
          ['zone'],
        ],
      );
    });

    test('cancels a synchronous stream that ends the scope', () {
      var isCanceled = false;
      final stream = _EagerStream(onCancel: () => isCanceled = true);
      scope.listen(stream, (_) => scope.dispose());
      expect(isCanceled, isTrue);
    });

    test('does nothing in a scope that has ended', () {
      final stream = StreamController<int>.broadcast();
      scope
        ..dispose()
        ..listen(stream.stream, log.add);
      expect(stream.hasListener, isFalse);
      unawaited(stream.close());
    });
  });

  test('bind writes mapped elements and a final value', () async {
    final target = MutableFact('');
    final stream = StreamController<int>(sync: true);
    scope.bind(stream.stream, target, (n) => 'n$n', onDone: () => 'done');
    stream.add(1);
    expect(target.value, 'n1');
    await stream.close();
    expect([target.value, scope.owned], ['done', isEmpty]);
  });

  test('watch turns an external value into a fact', () {
    final external = ExternalValue(1);
    final fact = scope.watch(external);
    final next = DerivedFact(() => fact.value + 1);
    fact.addListener(() => log.add(next.value));
    external
      ..value = 1
      ..value = 2;
    expect(log, [3]);
    scope.dispose();
    expect([external.listeners, next.value], [isEmpty, 3]);
  });

  test('keepAlive updates a rule until the scope ends', () {
    final source = MutableFact(1);
    var evaluations = 0;
    final next = DerivedFact(() {
      evaluations++;
      return source.value + 1;
    });
    scope.keepAlive(next);
    source.value = 2;
    expect(evaluations, 2);
    scope.dispose();
    source.value = 3;
    expect((evaluations, source.hasListeners), (2, false));
  });

  group('onChange', () {
    test('passes both values and reports a failing handler', () {
      final source = MutableFact(1);
      scope
        ..onChange(source, (_, _) => throw StateError('no'))
        ..onChange(source, (previous, current) => log.add((previous, current)));
      source
        ..value = 2
        ..value = 3;
      expect(
        [log, errors.length],
        [
          [(1, 2), (2, 3)],
          2,
        ],
      );
    });

    test('ignores repeats of an external value but trusts a fact', () {
      final external = ExternalValue(1);
      final items = <int>[];
      final fact = MutableFact(items, equality: (_, _) => false);
      scope
        ..onChange(external, (_, _) => log.add('external'))
        ..onChange(fact, (_, _) => log.add('fact'));
      external.value = 1;
      fact.value = items;
      expect(log, ['fact']);
    });

    test('continues with the others if one cannot be removed', () {
      final bad = ExternalValue(1, failsOnRemove: true);
      final good = ExternalValue(1);
      scope
        ..onChange(good, (_, _) {})
        ..onChange(bad, (_, _) {})
        ..dispose();
      expect([good.listeners, errors.length], [isEmpty, 1]);
    });
  });

  group('when', () {
    test('runs every resource only while the condition holds', () async {
      final condition = MutableFact(false);
      final value = MutableFact(1);
      final bus = StreamController<int>.broadcast(sync: true);
      scope.when(condition, (active) {
        log.add('+');
        active
          ..onDispose(() => log.add('-'))
          ..listen(bus.stream, (n) => log.add('s$n'))
          ..onChange(value, (_, n) => log.add('v$n'))
          ..periodic(_day, () => log.add('p'))
          ..delay(Duration.zero, () => log.add('d'));
      });

      condition.value = true;
      bus.add(1);
      value.value = 2;
      condition.value = false;
      expect((bus.hasListener, value.hasListeners), (false, false));

      value.value = 3;
      bus.add(2);
      condition.value = true;
      await turn();
      scope.dispose();
      expect((bus.hasListener, condition.hasListeners), (false, false));
      expect(log, ['+', 's1', 'v2', '-', '+', 'd', '-']);
      await bus.close();
    });

    test('starts immediately if the condition already holds', () {
      scope.when(MutableFact(true), (active) {
        log.add('+');
        active.onDispose(() => log.add('-'));
      });
      expect(log, ['+']);
      scope.dispose();
      expect(log, ['+', '-']);
    });

    test('keeps everything as it is while the condition fails', () {
      final input = MutableFact(0);
      final condition = DerivedFact(() => 10 ~/ input.value > 1);
      scope.when(condition, (active) {
        log.add('+');
        active.onDispose(() => log.add('-'));
      });
      expect([log, errors.length], [isEmpty, 1]);

      input
        ..value = 1
        ..value = 0;
      expect(
        [log, errors.length],
        [
          ['+'],
          2,
        ],
      );
      input.value = 10;
      expect(log, ['+', '-']);
    });

    test('subscribes once if the condition flips inside the body', () {
      final condition = ExternalValue(false);
      final bus = StreamController<int>.broadcast(sync: true);
      var flips = true;
      scope.when(condition, (active) {
        if (flips) {
          flips = false;
          condition
            ..value = false
            ..value = true;
        }
        active.listen(bus.stream, log.add);
      });

      condition.value = true;
      bus.add(1);
      expect(log, [1]);
      condition.value = false;
      expect(bus.hasListener, isFalse);
      unawaited(bus.close());
    });

    test('cancels a stream whose first event ends the activation', () {
      final condition = ExternalValue(false);
      var isCanceled = false;
      scope.when(condition, (active) {
        active.listen(
          _EagerStream(onCancel: () => isCanceled = true),
          (_) => condition.value = false,
        );
      });
      condition.value = true;
      expect(isCanceled, isTrue);
    });
  });

  group('whenPresent', () {
    void follow(
      ValueListenable<Object?> source, {
      void Function(Object)? exit,
    }) => scope.whenPresent(source, (active, value) {
      log.add('+$value');
      active.onDispose(() {
        log.add('-$value');
        exit?.call(value);
      });
    });

    test('gives every value a scope of its own', () {
      final key = MutableFact<bool?>(null);
      follow(key);
      // `false` is a value. Only null means absent.
      key
        ..value = false
        ..value = true
        ..value = null;
      expect(log, ['+false', '-false', '+true', '-true']);
    });

    test('does not start again after an exit ends the scope', () {
      final key = MutableFact<int?>(1);
      follow(key, exit: (_) => scope.dispose());
      key.value = 2;
      expect(log, ['+1', '-1']);
    });

    test('starts only the latest value after an exit writes the source', () {
      final key = ExternalValue<int?>(1);
      follow(
        key,
        exit: (value) {
          if (value == 1) key.value = 3;
        },
      );
      key.value = 2;
      scope.dispose();
      expect(log, ['+1', '-1', '+3', '-3']);
    });
  });

  group('timers', () {
    test('leave the scope when they fire or are disposed', () async {
      scope
        ..periodic(_day, () {}).dispose()
        ..delay(Duration.zero, () => log.add('fired'));
      await turn();
      expect(
        [log, scope.owned],
        [
          ['fired'],
          isEmpty,
        ],
      );
    });

    test('never fire after the scope has ended', () async {
      scope
        ..delay(Duration.zero, () => log.add('before'))
        ..dispose()
        ..delay(Duration.zero, () => log.add('after'))
        ..periodic(Duration.zero, () => log.add('periodic'));
      await turn();
      expect(log, isEmpty);
    });
  });

  group('waitUntil', () {
    tearDown(() => expect(scope.owned, isEmpty));

    test('matches the current or a later value', () async {
      final source = MutableFact(1);
      expect(await scope.waitUntil(source, (v) => v == 1), isTrue);
      final later = scope.waitUntil(source, (v) => v == 2);
      source.value = 2;
      expect(await later, isTrue);
      expect(source.hasListeners, isFalse);
    });

    test('ends without a match on a timeout or with the scope', () async {
      final source = MutableFact(1);
      Future<bool> wait([Duration? timeout]) =>
          scope.waitUntil(source, (v) => v == 2, timeout: timeout);
      expect(await wait(const Duration(milliseconds: 1)), isFalse);
      final last = wait();
      scope.dispose();
      expect((await last, await wait()), (false, false));
      expect(source.hasListeners, isFalse);
    });

    test('fails when the condition throws', () async {
      final wait = scope.waitUntil(
        MutableFact(1),
        (_) => throw StateError('condition'),
      );
      await expectLater(wait, throwsStateError);
    });

    test('outlasts a failure of the awaited rule', () async {
      final input = MutableFact(0);
      final rule = DerivedFact(() => 10 ~/ input.value);
      final wait = scope.waitUntil(rule, (v) => v == 5);
      input.value = 2;
      expect((await wait, errors.length), (true, 1));
    });
  });

  group('claims', () {
    test('combine grounds until each is withdrawn', () {
      final total = Claims<int>(
        empty: 0,
        combine: (values) => values.reduce((a, b) => a + b),
      );
      total.conclusion.addListener(() => log.add(total.conclusion.value));
      final input = MutableFact<int?>(null);
      final one = Scope()..prove(total, MutableFact(1));
      final two = Scope()..prove(total, DerivedFact(() => input.value));
      input.value = 2;
      one.dispose();
      two.dispose();
      expect(
        [log, input.hasListeners],
        [
          [1, 3, 2, 0],
          false,
        ],
      );
    });

    test('count one ground of two scopes twice', () {
      final awake = Claims.any();
      final ground = MutableFact(true);
      final one = Scope()..prove(awake, ground);
      scope.prove(awake, ground);
      one.dispose();
      expect(awake.conclusion.value, isTrue);
      scope.dispose();
      expect(awake.conclusion.value, isFalse);
    });

    test('are withdrawn if a listener ends the scope', () {
      final awake = Claims.any();
      awake.conclusion.addListener(() {
        if (awake.conclusion.value) scope.dispose();
      });
      scope.prove(awake, MutableFact(true));
      expect((scope.isDisposed, awake.conclusion.value), (true, false));
    });

    test('fail together with one of their grounds', () {
      final input = MutableFact(0);
      final any = Claims.any();
      scope
        ..prove(any, MutableFact(true))
        ..keepAlive(any.conclusion);
      final branch = Scope()
        ..prove(any, DerivedFact(() => 1 ~/ input.value > 0));
      expect(() => any.conclusion.value, throwsUnsupportedError);
      expect(errors, hasLength(1));
      branch.dispose();
      expect((any.conclusion.value, input.hasListeners), (true, false));
    });
  });

  group('require', () {
    test('makes an optional rule absent', () {
      final input = MutableFact<int?>(null);
      final next = DerivedFact(optional(() => require(input) + 1));
      final last = DerivedFact(optional(() => require(next) + 1)).subscribed();
      expect((next.value, last.value), (null, null));
      input.value = 1;
      expect(last.value, 3);
      input.value = null;
      expect([last.value, errors], [null, isEmpty]);
    });

    test('fails any other rule until the value arrives', () {
      final input = MutableFact<int?>(null, label: 'input');
      final rule = DerivedFact(() => require(input) * 2);
      rule.addListener(() => log.add(rule.value));
      expect(errors, [
        isA<MissingFactException>().having((e) => e.label, 'label', 'input'),
      ]);
      input.value = 1;
      input
        ..value = null
        ..value = 1;
      expect(log, [2, 2], reason: 'a recovery is announced');
    });
  });
}

/// Emits its first event before `listen` returns a subscription.
final class _EagerStream extends Stream<int> {
  _EagerStream({required this.onCancel});

  final void Function() onCancel;

  @override
  StreamSubscription<int> listen(
    void Function(int)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    onData?.call(1);
    return StreamController<int>(onCancel: onCancel).stream.listen(onData);
  }
}
