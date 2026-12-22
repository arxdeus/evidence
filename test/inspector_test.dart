import 'package:evidence/evidence.dart';
import 'package:evidence/inspector.dart';
import 'package:test/test.dart';

import 'support.dart';

enum _Mode { idle, busy }

void main() {
  late Scope scope;
  setUp(() => scope = Scope(diagnostics: const Diagnostics.full()));

  group('a fact snapshot', () {
    test('names the missing input and the checks, without secrets', () {
      final input = scope.absent<int>(label: 'secret', redactFromTrace: true);
      final positive = scope.derived<int?>(() {
        final value = require(input);
        return check('positive', value > 0) ? value : null;
      });
      expect(positive.inspect().reason, 'missing: secret');

      input.value = -1;
      expect(positive.inspect().reason, 'failed: positive');
      expect(positive.inspect().hasIssue, isTrue);

      input.value = 1;
      final snapshot = positive.inspect();
      expect((snapshot.value, snapshot.hasIssue), ('1', false));
      expect(snapshot.checks.single.isSatisfied, isTrue);
      expect(snapshot.inputs.single.value, '<redacted>');
      expect(input.inspect().value, '<redacted>');
      expect(scope.trace.entries.map((entry) => entry.detail).toSet(), {
        '<redacted>',
      });
    });

    test('lists every ground and names the active ones', () {
      final input = scope.source(0, label: 'input');
      final any = scope.any();
      scope
        ..prove(any, true, reason: 'manual')
        ..proveBy(any, () => input.value > 0, reason: 'positive');
      final snapshot = any.inspect();
      expect(
        [for (final g in snapshot.grounds) (g.label, g.isActive, g.isRule)],
        [('manual', true, false), ('positive', false, true)],
      );
      expect(snapshot.reason, 'supported by: manual');
      expect(snapshot.inputs.single.id, input.id);
    });

    test('of a failing rule keeps the inspector working', () {
      final broken = scope.derived<int>(() => throw StateError('no'));
      final snapshot = broken.inspect();
      expect((snapshot.value, snapshot.hasIssue), ('failed', true));
      expect(snapshot.reason, 'error: Bad state: no');
      expect(scope.inspect().facts, hasLength(1));
    });

    test('needs no diagnostics to show the value', () {
      final plain = Scope();
      final next = plain.source(1);
      expect(plain.derived(() => next.value + 1).inspect().value, '2');
    });
  });

  group('a graph snapshot', () {
    test('lists the facts of each scope until they are disposed', () {
      final input = scope.source(1);
      final child = scope.child();
      final any = child.any();
      child.proveBy(any, () => input.value > 0);
      // The rule behind a ground is private.
      expect(scope.inspect().facts.map((fact) => fact.id), [input.id, any.id]);
      any.dispose();
      input.dispose();
      expect(scope.inspect().facts, isEmpty);
    });

    test('of a branch shows only that branch', () {
      final branch = scope.child(label: 'branch');
      final outer = scope.source(1);
      final inner = branch.derived(() => outer.value)..keepAlive();
      outer.value = 2;

      final snapshot = branch.inspect();
      expect(snapshot.facts.map((fact) => fact.id), [inner.id]);
      expect(snapshot.trace.map((entry) => entry.scopeId).toSet(), {
        branch.id,
      });
      final cause = snapshot.explain(inner.id).causes.single;
      expect((cause.reason, cause.value), ('outside this snapshot', '2'));
      expect(() => snapshot.explain(outer.id), throwsArgumentError);
    });

    test('finds the rules and bindings around a fact', () {
      final input = scope.source(1);
      final next = scope.derived(() => input.value + 1);
      scope
        ..onChange(input, (_, _) {})
        ..onChange(next, (_, _) {});
      final snapshot = scope.inspect();
      expect(snapshot.dependentsOf(input.id).single.id, next.id);
      expect(snapshot.bindingsOf(input.id), hasLength(1));
    });

    test('prints a readable report', () {
      final app = Scope(label: 'app', diagnostics: const Diagnostics.full());
      final online = app.source(true, label: 'online');
      app.child(label: 'sync').when(online).effect(label: 'upload');
      final lines = '${app.inspect()}'.trimRight().split('\n').skip(1);
      expect(lines, [
        'app:',
        '  online = true (source)',
        '  sync:',
        '    when.effect upload',
      ]);
    });
  });

  group('an explanation', () {
    test('leads from a rule to its sources', () {
      final a = scope.source(1, label: 'a');
      final b = scope.derived(() => a.value + 1, label: 'b');
      final x = scope.watch(ExternalValue(3), label: 'x');
      final c = scope.derived(() => a.value + b.value + x.value, label: 'c');
      expect('${c.explain()}'.trimRight().split('\n'), [
        'c = 6 (derived)',
        '  a = 1 (source)',
        '  b = 2 (derived)',
        '    a = 1 (source)',
        '  x = 3 (external)',
      ]);
    });

    test('needs full diagnostics and a live fact', () {
      expect(Scope().source(1).explain, throwsStateError);
      expect((scope.source(1)..dispose()).explain, throwsStateError);
    });
  });

  group('an error report', () {
    List<String> report(Scope scope) =>
        scope.errorReport().trimRight().split('\n').skip(1).toList();

    test('holds states and transitions but no user data', () {
      final root = Scope(diagnostics: const Diagnostics.errors());
      final mode = root.child().source(_Mode.idle, label: 'mode');
      root
        ..source('Ann', label: 'user.name')
        ..source(1, label: 'device 42')
        ..source(true, label: 'secret', redactFromTrace: true)
        ..derived(() => fail('must not evaluate'), label: 'lazy');
      mode.value = _Mode.busy;

      final lines = report(root);
      expect(lines.take(6), [
        'Facts (5); cached = last observed, not live',
        'user.name = present',
        '<private> = present',
        '<private> = <redacted>',
        'lazy = uncomputed [cached]',
        'mode = busy',
      ]);
      expect(lines.last, endsWith(' mode: idle -> busy'));

      root.clearErrorHistory();
      expect(report(root).last, startsWith('Recent changes (0'));
    });

    test('is bounded in history and size', () {
      final root = Scope(
        diagnostics: const Diagnostics.errors(historyLimit: 2),
      );
      final count = root.source(false, label: 'flag');
      for (var i = 0; i < 5; i++) {
        count.value = !count.value;
      }
      expect(report(root).where((line) => line.contains('->')), hasLength(2));
      for (var i = 0; i < 9000; i++) {
        root.source(0, label: 'a.long_name_for_truncation');
      }
      expect(report(root), contains('[facts truncated]'));
    });

    test('is empty without diagnostics', () {
      expect(Scope().errorReport(), 'Evidence disabled');
    });
  });
}
