import 'package:evidence/evidence.dart';
import 'package:evidence/src/fact/fact.dart' show FactGraph, FactNode;

import 'support.dart';

void main() {
  group('listeners', () {
    test('run in registration order over a fixed snapshot', () {
      final source = Fact(0);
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
      final source = Fact(0);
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

    test('see derived values that are already up to date', () {
      final source = Fact(1);
      final doubled = Fact.derived(() => source.value * 2).subscribed();
      final seen = <int>[];
      source
        ..addListener(() => seen.add(doubled.value))
        ..value = 2;

      expect(seen, [4]);
    });

    test('of a derived fact run only when its value changes', () {
      final source = Fact(1);
      final isPositive = Fact.derived(() => source.value > 0);
      final seen = <bool>[];
      isPositive.addListener(() => seen.add(isPositive.value));

      source.value = 2;
      expect(seen, isEmpty);
      source.value = -1;
      expect(seen, [false]);
    });

    test('that throw are reported and do not stop the others', () {
      final source = Fact(0);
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
      final source = Fact(1);
      final parity = Fact.derived(
        () => [source.value.isEven],
        equality: (a, b) => a.single == b.single,
      );
      var evaluations = 0;
      final text = Fact.derived(() {
        evaluations++;
        return '${parity.value.single}';
      }).subscribed();

      source.value = 3;
      expect(evaluations, 1);
      source.value = 4;
      expect((text.value, evaluations), ('true', 2));
    });

    test('can publish a write of the same object', () {
      final items = <int>[];
      final source = Fact(items, equality: (_, _) => false);
      final length = Fact.derived(() => source.value.length).subscribed();
      var calls = 0;
      source.addListener(() => calls++);

      items.add(1);
      source.value = items;
      expect((length.value, calls), (1, 1));
    });

    test('shows the same object to a rule without subscribers', () {
      final items = <int>[];
      final source = Fact(items, equality: (_, _) => false);
      final length = Fact.derived(() => source.value.length)..value;
      items.add(1);
      source
        ..value = const []
        ..value = items;
      expect(length.value, 1);
    });
  });

  group('batch', () {
    test('publishes only the final change', () {
      final source = Fact(0);
      final seen = <int>[];
      source.addListener(() => seen.add(source.value));

      batch(() {
        source.value = 1;
        batch(() => source.value = 2);
        expect(seen, isEmpty, reason: 'inner batch must not flush');
      });
      expect(seen, [2]);
    });

    test('that restores the value publishes nothing', () {
      final source = Fact(0);
      var calls = 0;
      source.addListener(() => calls++);

      batch(() {
        source.value = 1;
        source.value = 0;
      });
      expect(calls, 0);
    });

    test('drops a change whose listeners were all removed', () {
      final source = Fact(0);
      var calls = 0;
      void before() => calls++;
      source.addListener(before);

      batch(() {
        source.value = 1;
        source
          ..removeListener(before)
          ..addListener(() => calls++);
      });
      expect(calls, 0);
      source.value = 2;
      expect(calls, 1);
    });

    test('notifies a rule once for several changed inputs', () {
      final a = Fact(1);
      final b = Fact(2);
      final sum = Fact.derived(() => a.value + b.value);
      final seen = <int>[];
      sum.addListener(() => seen.add(sum.value));

      batch(() {
        a.value = 10;
        b.value = 20;
      });
      expect(seen, [30]);
    });

    test('keeps and publishes writes made before an error', () {
      final source = Fact(0);
      final seen = <int>[];
      source.addListener(() => seen.add(source.value));

      expect(
        () => batch(() {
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
      final source = Fact(0);
      final seen = <int>[];
      source.addListener(() => seen.add(source.value));

      batch(() {
        expect(
          () => batch(() {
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
      final bad = Fact(0);
      final good = Fact(0);
      var calls = 0;
      bad.addListener(() => throw StateError('listener'));
      good.addListener(() => calls++);

      batch(() {
        bad.value = 1;
        good.value = 1;
      });
      expect((calls, errors.length), (1, 1));
    });

    test('ends at the first await of an async action', () async {
      final source = Fact(0);
      final seen = <int>[];
      source.addListener(() => seen.add(source.value));

      final done = batch(() async {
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
    test('are not facts, so nobody can write to them', () {
      expect(Fact.derived(() => 1), isNot(isA<Fact<int>>()));
    });

    test('are lazy, cached and detached without subscribers', () {
      final source = Fact(1);
      var evaluations = 0;
      final next = Fact.derived(() {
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
      final source = Fact(1);
      final a = Fact.derived(() => source.value + 1);
      final b = Fact.derived(() => source.value * 2);
      var evaluations = 0;
      final sum = Fact.derived(() {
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

      batch(() {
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

    test('check a shared input once per read', () {
      final source = Fact(1);
      var evaluations = 0;
      ValueListenable<int> rule = source;
      for (var i = 0; i < 40; i++) {
        final input = rule;
        rule = Fact.derived(() {
          evaluations++;
          return (input.value + input.value) % 7 + (input.value & 1);
        });
      }
      // Without a mark each level would double the work.
      final last = Fact.derived(() => rule.value + source.value);
      last.value;
      expect(evaluations, 40);
      last
        ..value
        ..subscribed();
      expect(evaluations, 40);
    });

    test('do not run if the inputs are back to what they were', () {
      final source = Fact(1);
      var evaluations = 0;
      final next = Fact.derived(() {
        evaluations++;
        return source.value + 1;
      })..value;
      source
        ..value = 2
        ..value = 1;
      expect((next.value, evaluations), (2, 1));
    });

    test('are cached with their failure until an input changes', () {
      final source = Fact(0);
      var evaluations = 0;
      final rule = Fact.derived(() {
        evaluations++;
        return 10 ~/ source.value;
      });
      expect(() => rule.value, throwsUnsupportedError);
      expect(() => rule.value, throwsUnsupportedError);
      expect(evaluations, 1);
      source.value = 5;
      expect((rule.value, evaluations), (2, 2));
    });

    test('ignore untracked reads', () {
      final tracked = Fact(1);
      final ignored = Fact(10);
      final sum = Fact.derived(
        () => tracked.value + untracked(() => ignored.value),
      ).subscribed();

      ignored.value = 20;
      expect((sum.value, ignored.hasListeners), (11, false));
      tracked.value = 2;
      expect(sum.value, 22);
    });
  });

  group('dynamic dependencies', () {
    test('follow the inputs read by the last evaluation', () {
      final count = Fact(0);
      final inputs = List.generate(5, (i) => Fact(1 << i));
      final total = Fact.derived(() {
        var sum = 0;
        for (var i = 0; i < count.value; i++) {
          sum += inputs[i].value;
          inputs[i].value; // A repeated read must not add an edge.
        }
        return sum;
      }).subscribed();
      final other = Fact.derived(() => inputs.first.value).subscribed();

      for (final n in [1, 5, 2, 1, 0, 3]) {
        count.value = n;
        expect(total.value, (1 << n) - 1, reason: '$n inputs');
        expect(
          [for (final input in inputs) input.listenerCount],
          [for (var i = 0; i < 5; i++) (i < n ? 1 : 0) + (i == 0 ? 1 : 0)],
          reason: 'edges with $n inputs',
        );
      }

      other.unsubscribe();
      inputs[2].value = 100;
      expect(total.value, 103);
      total.unsubscribe();
      expect(inputs.any((input) => input.hasListeners), isFalse);
    });

    test('do not evaluate for a branch that is no longer read', () {
      final useA = Fact(true);
      final a = Fact('a');
      final b = Fact('b');
      var evaluations = 0;
      final chosen = Fact.derived(() {
        evaluations++;
        return useA.value ? a.value : b.value;
      }).subscribed();

      b.value = 'b2';
      expect(evaluations, 1);
      useA.value = false;
      a.value = 'a2';
      expect((chosen.value, evaluations), ('b2', 2));
    });

    test('survive reading another rule for the first time in a listener', () {
      final source = Fact(1);
      final other = Fact(10);
      final late = Fact.derived(() => source.value + other.value);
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

  group('errors', () {
    test('a direct or indirect cycle is reported', () {
      late ValueListenable<int> self;
      self = Fact.derived(() => self.value);
      expect(() => self.value, throwsA(isA<CyclicDerivationError>()));

      late ValueListenable<int> a;
      final b = Fact.derived(() => a.value);
      a = Fact.derived(() => b.value);
      expect(() => a.value, throwsA(isA<CyclicDerivationError>()));
    });

    test('members of a cycle recover together', () {
      for (final isSubscribed in [false, true]) {
        final isCyclic = Fact(true);
        late final ValueListenable<int> b;
        final a = Fact.derived(() => isCyclic.value ? b.value : 1);
        b = Fact.derived(() => a.value + 1);
        if (isSubscribed) b.subscribed();

        expect(() => a.value, throwsA(isA<CyclicDerivationError>()));
        expect(() => b.value, throwsA(isA<CyclicDerivationError>()));
        Fact(0).value = 1; // An unrelated write changes nothing.
        expect(() => b.value, throwsA(isA<CyclicDerivationError>()));

        isCyclic.value = false;
        expect((a.value, b.value), (1, 2));
        b.unsubscribe();
        expect(isCyclic.hasListeners, isFalse);
      }
    });

    test('a rule may not write facts', () {
      final source = Fact(0);
      final invalid = Fact.derived(() => ++source.value);
      expect(() => invalid.value, throwsStateError);
      expect(source.value, 0);
    });

    test('a live rule reports its failure and then recovers', () {
      final source = Fact(0);
      var evaluations = 0;
      final rule = Fact.derived(() {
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
      final source = Fact(1);
      final broken = Fact.derived(
        () => source.value > 0
            ? source.value
            : throw const FormatException('broken'),
      );
      final next = Fact.derived(() => broken.value + 1);
      final last = Fact.derived(() => next.value + broken.value).subscribed();
      final safe = Fact.derived(() {
        try {
          return next.value;
        } on FormatException {
          return -1;
        }
      }).subscribed();

      source.value = 0;
      expect(errors, hasLength(1));
      expect(() => last.value, throwsA(same(errors.single)));
      expect(safe.value, -1);

      // The value from before the failure must reach the dependents again.
      source.value = 1;
      expect((last.value, safe.value, errors.length), (3, 2, 1));
    });

    test('a failure is reported once when a rule changes hands', () {
      final first = Fact(true);
      final input = Fact(1);
      final rule = Fact.derived(
        () => input.value > 0 ? 1 : throw StateError('no'),
      );
      // Subscribed in this order, the second reader is updated first.
      Fact.derived(() => first.value ? 0 : rule.value).subscribed();
      Fact.derived(() => first.value ? rule.value : 0).subscribed();

      batch(() {
        first.value = false;
        input.value = 0;
      });
      expect(errors, hasLength(1));
      expect((rule as FactNode<int>).listenerCount, 1);
    });

    test('a recovery is announced even if a batch ends on null', () {
      final input = Fact(1);
      final rule = Fact.derived<int?>(
        () => switch (input.value) {
          < 0 => throw StateError('negative'),
          0 => null,
          final value => value,
        },
      );
      final seen = <int?>[];
      rule.addListener(() => seen.add(rule.value));

      input.value = -1;
      batch(() {
        input.value = 2;
        expect(rule.value, 2);
        input.value = 0;
        expect(rule.value, isNull);
      });
      expect(seen, [null]);
    });

    test('listeners skip a change that a failure has replaced', () {
      final input = Fact(1);
      final rule = Fact.derived(
        () => input.value > 0 ? input.value : throw StateError('no'),
      );
      final seen = <int>[];
      rule.addListener(() => seen.add(rule.value));

      batch(() {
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
      final rule = Fact.derived<int>(() => throw StateError('no'));
      expect(() => rule.value, throwsStateError);
      expect(errors, isEmpty);
    });
  });

  group('stream', () {
    test('delivers changes without replay to every subscription', () async {
      final source = Fact(0)..value = 1;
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

    test('is equal to itself, so a builder does not subscribe again', () {
      final source = Fact(0);
      expect(source.stream, source.stream);
    });

    test('holds changes during a pause', () async {
      final source = Fact(0);
      final seen = <int>[];
      final subscription = source.stream.listen(seen.add)..pause();
      source
        ..value = 1
        ..value = 2;
      expect(seen, isEmpty);
      subscription.resume();
      await turn();
      expect(seen, [1, 2]);
      await subscription.cancel();
    });
  });

  group('a disposed fact', () {
    test('keeps its value and forgets its subscribers', () async {
      final source = Fact(1);
      final calls = <int>[];
      void listener() => calls.add(source.value);
      source.addListener(listener);
      final subscription = source.stream.listen(calls.add);
      final rule = Fact.derived(() => source.value * 2).subscribed();

      source
        ..value = 2
        ..dispose()
        ..dispose();
      expect(
        [source.value, rule.value, calls],
        [
          2,
          4,
          [2, 2],
        ],
      );
      expect((source.hasListeners, source.listenerCount), (false, 0));

      source.removeListener(listener);
      rule.unsubscribe();
      await subscription.cancel();
    });

    test('cannot change', () {
      final source = Fact(1, label: 'count')..dispose();
      expect(
        () => source.value = 2,
        throwsA(
          isA<AssertionError>().having(
            (error) => error.message,
            'message',
            'Cannot write count after its disposal',
          ),
        ),
      );
      expect(() => source.update((n) => n + 1), throwsA(isA<AssertionError>()));
      expect(source.value, 1);
    });

    test('ignores new subscribers', () async {
      final source = Fact(1)..dispose();
      final rule = Fact.derived(() => source.value * 2).subscribed();
      final subscription = source.stream.listen((_) {});
      source.subscribed();
      expect((rule.value, source.hasListeners), (2, false));
      rule.unsubscribe();
      await subscription.cancel();
    });

    test('does not stop the rules that have read it', () {
      final ended = Fact(1);
      final other = Fact(10);
      final sum = Fact.derived(() => ended.value + other.value);
      final seen = <int>[];
      sum.addListener(() => seen.add(sum.value));
      final next = Fact.derived(() => sum.value + 1);
      expect(next.value, 12);

      ended.dispose();
      other.value = 20;
      expect(seen, [21]);
      expect(next.value, 22);
    });

    test('updates rules but calls no listeners if a batch is open', () {
      final source = Fact(1);
      final rule = Fact.derived(() => source.value * 2);
      final seen = <String>[];
      source.addListener(() => seen.add('fact'));
      rule.addListener(() => seen.add('rule ${rule.value}'));
      batch(() {
        source
          ..value = 2
          ..dispose();
      });
      expect(seen, ['rule 4']);
    });

    test('still delivers the change that is on its way', () {
      final source = Fact(0);
      final calls = <String>[];
      source
        ..addListener(() {
          calls.add('first');
          source.dispose();
        })
        ..addListener(() => calls.add('second'))
        ..value = 1;
      expect(calls, ['first', 'second']);
      expect(source.hasListeners, isFalse);
    });
  });
}
