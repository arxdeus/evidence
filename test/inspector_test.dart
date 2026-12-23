import 'package:evidence/evidence.dart';
import 'package:evidence/inspector.dart';
import 'package:evidence/src/fact/fact.dart' show FactGraph, FactNode;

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
      final a = Fact(1, label: 'a');
      final b = Fact.derived(() => a.value + 1, label: 'b');
      final c = Fact.derived(() => a.value + b.value, label: 'c');
      expect(lines(inspector.explain(c)), [
        'c = 3 (derived)',
        '  a = 1 (source)',
        '  b = 2 (derived)',
        '    a = 1 (source)',
      ]);
      expect(inspector.dependentsOf(a), [same(b), same(c)]);
    });

    test('names the missing input', () {
      final input = Fact<int?>(null, label: 'input');
      final rule = Fact.derived(() => require(input) + 1);
      expect(inspector.explain(rule).reason, 'missing: input');
      input.value = 1;
      expect(inspector.explain(rule).reason, 'derived');
    });

    test('shows the error of a failed rule', () {
      final broken = Fact.derived<int>(() => throw StateError('no'));
      expect(inspector.explain(broken).value, 'failed: Bad state: no');
      expect(errors, isEmpty);
    });

    test('stops at a cycle', () {
      late final ValueListenable<int> b;
      final a = Fact.derived(() => b.value, label: 'a');
      b = Fact.derived(() => a.value, label: 'b');
      final reasons = <String>[];
      var node = inspector.explain(a);
      while (true) {
        reasons.add('${node.label} ${node.reason}');
        if (node.causes.isEmpty) break;
        node = node.causes.single;
      }
      expect(reasons, ['a derived', 'b derived', 'a cycle']);
    });

    test('needs a fact', () {
      expect(() => inspector.explain(ExternalValue(1)), throwsArgumentError);
    });

    test('needs no installation and hides values by default', () {
      inspector.uninstall();
      final fact = Fact('Ann', label: 'user');
      expect(lines(Inspector().explain(fact)), ['user = present (source)']);
    });
  });

  group('a trace', () {
    test('records changes and events, but no first evaluation', () {
      final count = Fact(1, label: 'count');
      final next = Fact.derived(() => count.value + 1, label: 'next');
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
      final flag = Fact(false);
      for (var i = 0; i < 5; i++) {
        flag.value = !flag.value;
      }
      expect(bounded.trace, hasLength(2));
      bounded.clearTrace();
      expect(bounded.trace, isEmpty);
    });

    test('adds no inputs to the rules it describes', () {
      final hidden = Fact(false, label: 'hidden');
      Inspector(describe: (_, _) => '${hidden.value}').install();
      final source = Fact(1);
      final rule = Fact.derived(() => source.value + 1)..value;
      source.value = 2;
      expect(
        [rule.value, ...(rule as FactNode<int>).inputs],
        [3, same(source)],
      );
    });

    test('survives a value that cannot be printed', () {
      final fact = Fact<Object?>(null, label: 'fact');
      fact.value = _Unprintable();
      expect(inspector.trace.single.detail, 'null -> <unavailable>');
    });
  });

  group('a report', () {
    List<String> report() => lines(inspector.report()).skip(1).toList();

    test('holds states and changes but no user data', () {
      final mode = Fact(_Mode.idle, label: 'mode');
      final keep = [
        Fact('Ann', label: 'user.name'),
        Fact(1, label: 'device 42'),
        Fact.derived<int>(() => fail('must not evaluate'), label: 'lazy'),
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
          Fact(0, label: 'a.long_name_for_truncation'),
      ];
      expect(report(), contains('[facts truncated]'));
      expect(facts, hasLength(9000));
    });
  });

  test('uninstalling leaves another observer alone', () {
    final other = Inspector()..install();
    inspector.uninstall();
    Fact(1).value = 2;
    expect(other.trace, hasLength(1));
    other.uninstall();
    Fact(1).value = 2;
    expect(other.trace, hasLength(1));
  });
}
