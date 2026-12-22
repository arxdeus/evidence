import 'dart:async';

import 'package:evidence/evidence.dart';
import 'package:evidence/inspector.dart';
import 'package:meta/meta.dart';
import 'package:test/test.dart';

import 'support.dart';

void main() {
  late Scope scope;
  late List<Object> errors;
  setUp(() {
    errors = [];
    scope = Scope(errorReporter: (error, _, {meta}) => errors.add(error));
  });

  group('listeners', () {
    test('run in registration order over a fixed snapshot', () {
      final source = scope.source(0);
      final calls = <String>[];
      void added() => calls.add('added');
      void second() => calls.add('second');
      void first() {
        calls.add('first');
        source.removeListener(second);
        source.addListener(added);
        if (source.value == 1) source.value = 2;
      }

      source
        ..addListener(first)
        ..addListener(second)
        ..addListener(second)
        ..value = 1;

      // The nested write is delivered as a second, complete pass.
      expect(calls, ['first', 'second', 'second', 'first', 'second', 'added']);
      // Each removal dropped a single duplicate of `second`.
      expect(source.listenerCount, 3);
    });

    test('may remove themselves while running', () {
      final source = scope.source(0);
      final calls = <String>[];
      void head() {
        calls.add('head');
        source.removeListener(head);
        source.value++;
      }

      void tail() {
        calls.add('tail');
        if (calls.length == 3) source.removeListener(tail);
      }

      source
        ..addListener(head)
        ..addListener(tail)
        ..value = 1;

      expect(calls, ['head', 'tail', 'tail']);
      expect(source.hasListeners, isFalse);
    });

    test('stop at once when a listener disposes the source', () {
      final source = scope.source(0);
      var calls = 0;
      source
        ..addListener(source.dispose)
        ..addListener(() => calls++)
        ..value = 1;

      expect(calls, 0);
      source.value = 2;
      expect(source.value, 1);
    });

    test('see derived values that are already up to date', () {
      final source = scope.source(1);
      final doubled = scope.derived(() => source.value * 2)..keepAlive();
      final seen = <int>[];
      source
        ..addListener(() => seen.add(doubled.value))
        ..value = 2;

      expect(seen, [4]);
    });

    test('of a derived fact run only when its value changes', () {
      final source = scope.source(1);
      final isPositive = scope.derived(() => source.value > 0);
      final seen = <bool>[];
      isPositive.addListener(() => seen.add(isPositive.value));

      source.value = 2;
      expect(seen, isEmpty);
      source.value = -1;
      expect(seen, [false]);
    });

    test('that throw are reported and do not stop the others', () {
      final source = scope.source(0);
      final seen = <int>[];
      source
        ..addListener(() => throw StateError('listener'))
        ..addListener(() => seen.add(source.value))
        ..value = 1
        ..value = 2;
      expect(seen, [1, 2]);
      expect(errors, [isStateError, isStateError]);
    });
  });

  group('custom equality', () {
    test('stops a change from spreading', () {
      final source = scope.source(1);
      final parity = scope.derived(
        () => [source.value.isEven],
        equality: (a, b) => a.single == b.single,
      );
      var evaluations = 0;
      final text = scope.derived(() {
        evaluations++;
        return '${parity.value.single}';
      })..keepAlive();

      source.value = 3;
      expect(evaluations, 1);
      source.value = 4;
      expect((text.value, evaluations), ('true', 2));
    });

    test('can publish a write of the same object', () {
      final items = <int>[];
      final source = scope.source(items, equality: (_, _) => false);
      final length = scope.derived(() => source.value.length)..keepAlive();
      var calls = 0;
      source.addListener(() => calls++);

      items.add(1);
      source.value = items;
      expect((length.value, calls), (1, 1));
    });
  });

  group('batch', () {
    test('publishes only the final change', () {
      final source = scope.source(0);
      final seen = <int>[];
      source.addListener(() => seen.add(source.value));

      scope.batch(() {
        source.value = 1;
        scope.batch(() => source.value = 2);
        expect(seen, isEmpty, reason: 'inner batch must not flush');
      });
      expect(seen, [2]);
    });

    test('that restores the value publishes nothing', () {
      final source = scope.source(0);
      var calls = 0;
      source.addListener(() => calls++);

      scope.batch(() {
        source.value = 1;
        source.value = 0;
      });
      expect(calls, 0);
    });

    test('drops a change whose listeners were all removed', () {
      final source = scope.source(0);
      var calls = 0;
      void before() => calls++;
      source.addListener(before);

      scope.batch(() {
        source.value = 1;
        source
          ..removeListener(before)
          ..addListener(() => calls++);
      });
      expect(calls, 0);
      source.value = 2;
      expect(calls, 1);
    });

    test('drops a pending change of a disposed source only', () {
      final gone = scope.source(0);
      final kept = scope.source(0);
      final calls = <String>[];
      gone.addListener(() => calls.add('gone'));
      kept.addListener(() => calls.add('kept'));

      scope.batch(() {
        gone.value = 1;
        kept.value = 1;
        gone.dispose();
      });
      expect(calls, ['kept']);
    });

    test('notifies a rule once for several changed inputs', () {
      final a = scope.source(1);
      final b = scope.source(2);
      final sum = scope.derived(() => a.value + b.value);
      final seen = <int>[];
      sum.addListener(() => seen.add(sum.value));

      scope.batch(() {
        a.value = 10;
        b.value = 20;
      });
      expect(seen, [30]);
    });

    test('keeps and publishes writes made before an error', () {
      final source = scope.source(0);
      final seen = <int>[];
      source.addListener(() => seen.add(source.value));

      expect(
        () => scope.batch(() {
          source.value = 1;
          throw StateError('action');
        }),
        throwsStateError,
      );
      expect(seen, [1]);
      source.value = 2;
      expect(seen, [1, 2]);
    });

    test('stays open after an inner batch throws', () {
      final source = scope.source(0);
      final seen = <int>[];
      source.addListener(() => seen.add(source.value));

      scope.batch(() {
        expect(
          () => scope.batch(() {
            source.value = 1;
            throw StateError('inner');
          }),
          throwsStateError,
        );
        expect(seen, isEmpty);
        source.value = 2;
      });
      expect(seen, [2]);
    });

    test('delivers other facts when one listener throws', () {
      final bad = scope.source(0);
      final good = scope.source(0);
      var calls = 0;
      bad.addListener(() => throw StateError('listener'));
      good.addListener(() => calls++);

      scope.batch(() {
        bad.value = 1;
        good.value = 1;
      });
      expect((calls, errors.length), (1, 1));
    });

    test('ends at the first await of an async action', () async {
      final source = scope.source(0);
      final seen = <int>[];
      source.addListener(() => seen.add(source.value));

      final done = scope.batch(() async {
        source.value = 1;
        source.value = 2;
        await null;
        source.value = 3;
        source.value = 4;
      });
      expect(seen, [2]);
      await done;
      expect(seen, [2, 3, 4]);
    });
  });

  group('derived rules', () {
    test('are lazy, cached and detached without subscribers', () {
      final source = scope.source(1);
      var evaluations = 0;
      final next = scope.derived(() {
        evaluations++;
        return source.value + 1;
      });
      expect(evaluations, 0);

      expect((next.value, next.value, evaluations), (2, 2, 1));
      expect(source.hasListeners, isFalse);
      source.value = 5;
      expect(evaluations, 1);
      expect((next.value, evaluations), (6, 2));
    });

    test('evaluate a diamond once and never show a mixed state', () {
      final source = scope.source(1);
      final a = scope.derived(() => source.value + 1);
      final b = scope.derived(() => source.value * 2);
      var evaluations = 0;
      final sum = scope.derived(() {
        evaluations++;
        return a.value + b.value;
      });
      final seen = <int>[];
      void listen() => seen.add(sum.value);
      sum.addListener(listen);
      expect((source.listenerCount, evaluations), (2, 1));

      source.value = 2;
      expect(seen, [7]);
      expect(evaluations, 2);

      scope.batch(() {
        source.value = 3;
        expect(sum.value, 10, reason: 'reads see pending writes');
        source.value = 4;
        expect(seen, [7], reason: 'delivery waits for the batch');
      });
      expect(seen, [7, 13]);
      expect(evaluations, 4);

      sum.removeListener(listen);
      expect(source.hasListeners, isFalse);
    });

    test('stay connected with keepAlive until disposed', () {
      final source = scope.source(1);
      var evaluations = 0;
      final next = scope.derived(() {
        evaluations++;
        return source.value + 1;
      });
      next
        ..keepAlive()
        ..keepAlive();

      source.value = 4;
      expect(evaluations, 2);
      next.dispose();
      expect(source.hasListeners, isFalse);
      source.value = 9;
      expect((next.value, evaluations), (5, 2), reason: 'last cached value');
    });

    test('ignore untracked reads', () {
      final tracked = scope.source(1);
      final ignored = scope.source(10);
      final sum = scope.derived(
        () => tracked.value + untracked(() => ignored.value),
      )..keepAlive();

      ignored.value = 20;
      expect((sum.value, ignored.hasListeners), (11, false));
      tracked.value = 2;
      expect(sum.value, 22);
    });

    test('keep the last value of a disposed input', () {
      final source = scope.source(1);
      final next = scope.derived(() => source.value + 1)..keepAlive();
      source
        ..dispose()
        ..value = 5;
      expect(next.value, 2);
    });
  });

  group('dynamic dependencies', () {
    test('follow the inputs read by the last evaluation', () {
      final count = scope.source(0);
      final inputs = List.generate(5, (i) => scope.source(1 << i));
      final total = scope.derived(() {
        var sum = 0;
        for (var i = 0; i < count.value; i++) {
          sum += inputs[i].value;
          inputs[i].value; // A repeated read must not add an edge.
        }
        return sum;
      })..keepAlive();
      final other = scope.derived(() => inputs.first.value)..keepAlive();

      for (final n in [1, 5, 2, 1, 0, 3]) {
        count.value = n;
        expect(total.value, (1 << n) - 1, reason: '$n inputs');
        expect(
          [for (final input in inputs) input.listenerCount],
          [for (var i = 0; i < 5; i++) (i < n ? 1 : 0) + (i == 0 ? 1 : 0)],
          reason: 'edges with $n inputs',
        );
      }

      other.dispose();
      inputs[2].value = 100;
      expect(total.value, 103);
      total.dispose();
      expect(inputs.any((input) => input.hasListeners), isFalse);
    });

    test('do not evaluate for a branch that is no longer read', () {
      final useA = scope.source(true);
      final a = scope.source('a');
      final b = scope.source('b');
      var evaluations = 0;
      final chosen = scope.derived(() {
        evaluations++;
        return useA.value ? a.value : b.value;
      })..keepAlive();

      b.value = 'b2';
      expect(evaluations, 1);
      useA.value = false;
      a.value = 'a2';
      expect((chosen.value, evaluations), ('b2', 2));
    });

    test('survive reading another rule for the first time in a listener', () {
      final source = scope.source(1);
      final other = scope.source(10);
      final late = scope.derived(() => source.value + other.value);
      final seen = <int>[];
      source
        ..addListener(() => seen.add(late.value))
        ..value = 2;

      other.value = 20;
      expect(seen, [12]);
      expect(late.value, 22);
      expect(other.hasListeners, isFalse);
    });
  });

  group('external inputs', () {
    test('are tracked by identity and polled while detached', () {
      final a = _AlwaysEqual(1);
      final b = _AlwaysEqual(2);
      final (first, second) = (scope.watch(a), scope.watch(b));
      final sum = scope.derived(() => first.value + second.value);

      expect(sum.value, 3);
      b.source.value = 7;
      expect(sum.value, 8);
      expect(a.source.listeners, isEmpty);
    });

    test('are subscribed only while a live rule reads them', () {
      final a = _AlwaysEqual(1);
      final b = _AlwaysEqual(2);
      final useB = scope.source(false);
      final (first, second) = (scope.watch(a), scope.watch(b));
      final sum = scope.derived(
        () => first.value + (useB.value ? second.value : 0),
      )..keepAlive();
      expect((a.source.listeners.length, b.source.listeners.length), (1, 0));

      useB.value = true;
      b.source.value = 5;
      expect(sum.value, 6);
      useB.value = false;
      expect((a.source.listeners.length, b.source.listeners.length), (1, 0));
      sum.dispose();
      expect(a.source.listeners, isEmpty);
    });

    test('notify only when the value changes', () {
      final input = ExternalValue(1);
      final fact = scope.watch(input);
      final seen = <int>[];
      fact.addListener(() => seen.add(fact.value));
      input
        ..value = 1
        ..value = 2;
      expect(seen, [2]);
      fact.dispose();
      expect(input.listeners, isEmpty);
      expect(fact.value, 2);
    });

    test('can be facts of another tree', () {
      final other = Scope();
      final remote = other.source(1);
      final local = scope.watch(remote);
      final next = scope.derived(() => local.value + 1)..keepAlive();
      remote.value = 5;
      expect(next.value, 6);
      scope.dispose();
      expect(remote.hasListeners, isFalse);
    });

    test('from the same tree need no adapter', () {
      final own = scope.source(1);
      expect(scope.child().watch(own), same(own));
    });
  });

  group('errors', () {
    test('a direct or indirect cycle is reported', () {
      late DerivedFact<int> self;
      self = scope.derived(() => self.value);
      expect(() => self.value, throwsA(isA<CyclicDerivationError>()));

      late DerivedFact<int> a;
      final b = scope.derived(() => a.value);
      a = scope.derived(() => b.value);
      expect(() => a.value, throwsA(isA<CyclicDerivationError>()));
    });

    test('a rule may not write facts', () {
      final source = scope.source(0);
      final invalid = scope.derived(() => ++source.value);
      expect(() => invalid.value, throwsStateError);
      expect(source.value, 0);
    });

    test('a rule may not read another tree', () {
      final foreign = Scope().source(0);
      final invalid = scope.derived(() => foreign.value);
      expect(() => invalid.value, throwsStateError);
    });

    test('a detached rule retries after a failure', () {
      var fails = true;
      final rule = scope.derived(() => fails ? throw StateError('no') : 42);
      expect(() => rule.value, throwsStateError);
      expect(() => rule.value, throwsStateError);
      fails = false;
      expect(rule.value, 42);
    });

    test('a live rule reports its failure and then recovers', () {
      final source = scope.source(0);
      var evaluations = 0;
      final rule = scope.derived(() {
        evaluations++;
        if (source.value == 1) throw StateError('retry');
        return source.value;
      });
      final seen = <int>[];
      rule.addListener(() => seen.add(rule.value));

      source.value = 1;
      expect(errors, [isStateError]);
      expect(() => rule.value, throwsA(same(errors.single)));
      expect(evaluations, 2, reason: 'reads do not try again');
      source.value = 2;
      expect((rule.value, errors.length), (2, 1));
      expect(seen, [2]);
    });

    test('a failure reaches every dependent but is reported once', () {
      final source = scope.source(1);
      final broken = scope.derived(
        () => source.value > 0
            ? source.value
            : throw const FormatException('broken'),
      );
      final next = scope.derived(() => broken.value + 1);
      final last = scope.derived(() => next.value + broken.value)..keepAlive();
      final safe = scope.derived(() {
        try {
          return next.value;
        } on FormatException {
          return -1;
        }
      })..keepAlive();

      source.value = 0;
      expect(errors, hasLength(1));
      expect(() => last.value, throwsA(same(errors.single)));
      expect(safe.value, -1);

      // The value from before the failure must reach the dependents again.
      source.value = 1;
      expect((last.value, safe.value, errors.length), (3, 2, 1));
    });

    test('a failure is reported once when a rule changes hands', () {
      final first = scope.source(true);
      final input = scope.source(1);
      final rule = scope.derived(
        () => input.value > 0 ? 1 : throw StateError('no'),
      );
      // Subscribed in this order, the second reader is updated first.
      scope.derived(() => first.value ? 0 : rule.value).keepAlive();
      scope.derived(() => first.value ? rule.value : 0).keepAlive();

      scope.batch(() {
        first.value = false;
        input.value = 0;
      });
      expect(errors, hasLength(1));
      expect(rule.listenerCount, 1);
    });

    test('a rule that fails at first can still be listened to', () {
      final source = scope.source<int?>(null);
      final rule = scope.derived(() => require(source) * 2);
      final seen = <int>[];
      rule.addListener(() => seen.add(rule.value));
      expect(errors, [isA<MissingFactException>()]);

      source.value = 1;
      expect(seen, [2]);
      source.value = null;
      source.value = 1;
      expect(seen, [2, 2], reason: 'a recovery is announced');
      expect(errors, hasLength(2));
    });

    test('a recovery is announced even if a batch ends on null', () {
      final input = scope.source(1);
      final rule = scope.derived<int?>(
        () => switch (input.value) {
          < 0 => throw StateError('negative'),
          0 => null,
          final value => value,
        },
      );
      final seen = <int?>[];
      rule.addListener(() => seen.add(rule.value));

      input.value = -1;
      scope.batch(() {
        input.value = 2;
        expect(rule.value, 2);
        input.value = 0;
        expect(rule.value, isNull);
      });
      expect(seen, [null]);
    });

    test('listeners skip a change that a failure has replaced', () {
      final input = scope.source(1);
      final rule = scope.derived(
        () => input.value > 0 ? input.value : throw StateError('no'),
      );
      final seen = <int>[];
      rule.addListener(() => seen.add(rule.value));

      scope.batch(() {
        input.value = 2;
        expect(rule.value, 2);
        input.value = -1;
      });
      expect(seen, isEmpty);
      expect(errors, hasLength(1));
      input.value = 2;
      expect(seen, [2]);
    });

    test('a detached rule only throws to its reader', () {
      final rule = scope.derived<int>(() => throw StateError('no'));
      expect(() => rule.value, throwsStateError);
      expect(errors, isEmpty);
    });

    test('a failing reporter does not break the graph', () async {
      final uncaught = <Object>[];
      await runZonedGuarded(() async {
        final scope = Scope(
          errorReporter: (_, _, {meta}) => throw StateError('reporter'),
        );
        final source = scope.source(0);
        final seen = <int>[];
        source
          ..addListener(() => throw StateError('listener'))
          ..addListener(() => seen.add(source.value))
          ..value = 1
          ..value = 2;
        expect(seen, [1, 2]);
        await turn();
      }, (error, _) => uncaught.add(error));
      expect(uncaught.map((error) => '$error').toSet(), {
        'Bad state: reporter',
      });
    });

    test('a rule disposed before its first read has no value', () {
      final rule = scope.derived(() => 1)..dispose();
      expect(() => rule.value, throwsStateError);
    });
  });

  group('stream', () {
    test('delivers changes without replay to every subscription', () async {
      final source = scope.source(0)..value = 1;
      final first = <int>[];
      final second = <int>[];
      final a = source.stream.listen(first.add);
      final b = source.stream.listen(second.add);

      source.value = 2;
      await turn();
      await a.cancel();
      source.value = 3;
      await turn();

      expect(first, [2]);
      expect(second, [2, 3]);
      await b.cancel();
      expect(source.hasListeners, isFalse);
    });

    test('of a derived fact connects it only while subscribed', () async {
      final source = scope.source(1);
      final doubled = scope.derived(() => source.value * 2);
      final seen = <int>[];
      final subscription = doubled.stream.listen(seen.add);
      expect(source.hasListeners, isTrue);

      scope.batch(() {
        source.value = 2;
        source.value = 3;
      });
      await turn();
      expect(seen, [6]);
      await subscription.cancel();
      expect(source.hasListeners, isFalse);
    });

    test('closes with its fact', () async {
      final source = scope.source(0);
      final closed = expectLater(source.stream, emitsDone);
      source.dispose();
      await closed;
    });
  });

  group('required inputs', () {
    test('make a nullable rule absent', () {
      final input = scope.absent<int>(label: 'input');
      final next = scope.derived<int?>(() => require(input) + 1);
      final last = scope.derived<int?>(() => require(next) + 1)..keepAlive();
      expect((next.value, last.value), (null, null));
      input.value = 1;
      expect(last.value, 3);
      input.value = null;
      expect(last.value, isNull);
      expect(errors, isEmpty);
    });

    test('fail any other rule with the missing label', () {
      final input = scope.absent<int>(label: 'input');
      final next = scope.derived(() => require(input) + 1);
      expect(
        () => next.value,
        throwsA(
          isA<MissingFactException>().having((e) => e.label, 'label', 'input'),
        ),
      );
    });
  });

  group('composite facts', () {
    test('combine grounds until each is withdrawn', () {
      final total = scope.compose<int>(
        empty: 0,
        combine: (values) => values.reduce((a, b) => a + b),
      );
      final seen = <int>[];
      total.addListener(() => seen.add(total.value));

      final one = scope.child()..prove(total, 1);
      final two = scope.child()..prove(total, 2);
      one.dispose();
      two.dispose();
      expect(seen, [1, 3, 2, 0]);
    });

    test('include a rule only while it yields a value', () {
      final input = scope.absent<int>();
      final any = scope.any();
      final branch = scope.child()
        ..proveBy(any, () => require(input) > 0, reason: 'positive');
      expect(any.value, isFalse);
      expect(any.activeHolders, isEmpty);

      input.value = 1;
      expect(any.value, isTrue);
      expect(any.activeHolders, ['positive']);
      branch.dispose();
      expect((any.value, input.hasListeners), (false, false));
    });

    test('fail together with one of their rules', () {
      final input = scope.source(0);
      final any = scope.any();
      scope.prove(any, true);
      final branch = scope.child()
        ..proveBy(
          any,
          () => input.value > 0 || (throw StateError('broken')),
        );
      expect(errors, [isStateError]);
      expect(() => any.value, throwsStateError);

      input.value = 1;
      expect(any.value, isTrue);
      input.value = 0;
      expect(errors, hasLength(2));
      branch.dispose();
      expect((any.value, input.hasListeners), (true, false));
    });
  });
}

/// Equal to every other instance, so tracking has to use identity.
@immutable
final class _AlwaysEqual implements ValueListenable<int> {
  _AlwaysEqual(int value) : source = ExternalValue(value);

  final ExternalValue<int> source;

  @override
  int get value => source.value;

  @override
  void addListener(void Function() listener) => source.addListener(listener);

  @override
  void removeListener(void Function() listener) =>
      source.removeListener(listener);

  @override
  bool operator ==(Object other) => other is _AlwaysEqual;

  @override
  int get hashCode => 0;
}
