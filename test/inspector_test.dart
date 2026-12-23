import 'package:evidence/evidence.dart';
import 'package:evidence/inspector.dart';

import 'support.dart';

enum _Mode { idle, busy }

final class _Unprintable {
  @override
  String toString() => throw StateError('toString');
}

void main() {
  late Inspector inspector;
  setUp(() {
    inspector = Inspector(describe: (_, value) => '$value')..install();
  });
  tearDown(() => inspector.uninstall());

  List<String> lines(Object text) => '$text'.trimRight().split('\n');

  group('an explanation', () {
    test('leads from a rule to its sources', () {
      final a = MutableFact(1, label: 'a');
      final b = DerivedFact(() => a.value + 1, label: 'b');
      final c = DerivedFact(() => a.value + b.value, label: 'c');
      expect(lines(inspector.explain(c)), [
        'c = 3 (derived)',
        '  a = 1 (source)',
        '  b = 2 (derived)',
        '    a = 1 (source)',
      ]);
      expect(inspector.dependentsOf(a), [same(b), same(c)]);
    });

    test('names the missing input', () {
      final input = MutableFact<int?>(null, label: 'input');
      final rule = DerivedFact(() => require(input) + 1);
      expect(inspector.explain(rule).reason, 'missing: input');
      input.value = 1;
      expect(inspector.explain(rule).reason, 'derived');
    });

    test('shows the error of a failed rule', () {
      final broken = DerivedFact<int>(() => throw StateError('no'));
      expect(inspector.explain(broken).value, 'failed: Bad state: no');
      expect(errors, isEmpty);
    });

    test('lists every ground of a conclusion', () {
      final awake = Claims.any(label: 'awake');
      Scope()
        ..prove(awake, MutableFact(true, label: 'manual'))
        ..prove(awake, DerivedFact(() => false, label: 'recording'));
      final explanation = inspector.explain(awake.conclusion);
      expect(
        [for (final cause in explanation.causes.skip(1)) '$cause'.trimRight()],
        ['manual = true (source)', 'recording = false (derived)'],
      );
    });

    test('stops at a cycle', () {
      late final DerivedFact<int> b;
      final a = DerivedFact(() => b.value, label: 'a');
      b = DerivedFact(() => a.value, label: 'b');
      final reasons = <String>[];
      var node = inspector.explain(a);
      while (true) {
        reasons.add('${node.label} ${node.reason}');
        if (node.causes.isEmpty) break;
        node = node.causes.single;
      }
      expect(reasons, ['a derived', 'b derived', 'a cycle']);
    });

    test('needs no installation and hides values by default', () {
      inspector.uninstall();
      final fact = MutableFact('Ann', label: 'user');
      expect(lines(Inspector().explain(fact)), ['user = present (source)']);
    });
  });

  group('a trace', () {
    test('records changes and events, but no first evaluation', () {
      final count = MutableFact(1, label: 'count');
      final next = DerivedFact(() => count.value + 1, label: 'next');
      Scope().keepAlive(next);
      count.value = 2;
      Event<String>(label: 'open').emit('door');
      expect(inspector.trace.map((entry) => '$entry'), [
        'count: 1 -> 2',
        'next: 2 -> 3',
        'open: door',
      ]);
      expect(inspector.trace.last.kind, TraceKind.emitted);
    });

    test('is bounded and can be cleared', () {
      final bounded = Inspector(capacity: 2)..install();
      final flag = MutableFact(false);
      for (var i = 0; i < 5; i++) {
        flag.value = !flag.value;
      }
      expect(bounded.trace, hasLength(2));
      bounded.clearTrace();
      expect(bounded.trace, isEmpty);
    });

    test('adds no inputs to the rules it describes', () {
      final hidden = MutableFact(false, label: 'hidden');
      Inspector(describe: (_, _) => '${hidden.value}').install();
      final source = MutableFact(1);
      final rule = DerivedFact(() => source.value + 1)..value;
      source.value = 2;
      expect([rule.value, ...rule.inputs], [3, same(source)]);
    });

    test('survives a value that cannot be printed', () {
      final fact = MutableFact<Object?>(null, label: 'fact');
      fact.value = _Unprintable();
      expect(inspector.trace.single.detail, 'null -> <unavailable>');
    });
  });

  group('a report', () {
    List<String> report() => lines(inspector.report()).skip(1).toList();

    test('holds states and changes but no user data', () {
      final mode = MutableFact(_Mode.idle, label: 'mode');
      final keep = [
        MutableFact('Ann', label: 'user.name'),
        MutableFact(1, label: 'device 42'),
        DerivedFact<int>(() => fail('must not evaluate'), label: 'lazy'),
      ];
      mode.value = _Mode.busy;
      Event<String>(label: 'open').emit('secret');

      final all = report();
      expect(all.take(5), [
        'Facts (4); cached = last observed, not live',
        'mode = busy',
        'user.name = present',
        '<private> = present',
        'lazy = uncomputed [cached]',
      ]);
      expect(all[6], endsWith(' mode: idle -> busy'));
      expect(all.last, endsWith(' open: present'));
      expect(keep, hasLength(3));
    });

    test('is bounded in size', () {
      final facts = [
        for (var i = 0; i < 9000; i++)
          MutableFact(0, label: 'a.long_name_for_truncation'),
      ];
      expect(report(), contains('[facts truncated]'));
      expect(facts, hasLength(9000));
    });
  });

  test('uninstalling leaves another observer alone', () {
    final other = Inspector()..install();
    inspector.uninstall();
    MutableFact(1).value = 2;
    expect(other.trace, hasLength(1));
    other.uninstall();
    MutableFact(1).value = 2;
    expect(other.trace, hasLength(1));
  });
}
