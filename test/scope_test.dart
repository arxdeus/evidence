import 'package:evidence/evidence.dart';
import 'package:evidence/src/scope.dart' show OwnedItems;

import 'support.dart';

base class _Counter with Scope {
  _Counter(this.log) {
    keepAlive(doubled);
    onChange(count, (_, value) => log.add('count:$value'));
  }

  final List<String> log;
  final count = Fact(0);
  late final doubled = Fact.derived(() => count.value * 2);
}

final class _Closing extends _Counter {
  _Closing(super.log, {this.fails = false});

  final bool fails;

  @override
  void dispose() {
    log.add('dispose, disposed: $isDisposed');
    if (fails) throw StateError('dispose');
    super.dispose();
  }
}

void main() {
  late Scope scope;
  late List<String> log;
  setUp(() {
    scope = Scope();
    log = [];
  });

  group('an owned fact', () {
    test('ends with its scope', () {
      final fact = scope.own(Fact(1))..addListener(() => log.add('called'));
      expect(scope.ownedCount, 1);
      fact.value = 2;
      scope.dispose();
      expect((fact.value, fact.hasListeners), (2, false));
      expect(log, ['called']);
      expect(() => fact.value = 3, throwsA(isA<AssertionError>()));
    });

    test('leaves its scope if it ends first', () {
      final fact = scope.own(Fact(1))..dispose();
      expect(scope.ownedCount, 0);
      scope.own(fact);
      expect(scope.ownedCount, 0);
    });

    test('ends at once in a scope that has ended', () {
      scope.dispose();
      final fact = scope.own(Fact(1))..subscribed();
      expect(fact.hasListeners, isFalse);
    });
  });

  test('disposal ends everything once, newest first', () {
    final child = scope.own(Scope());
    child.onDispose(() => log.add('child'));
    scope
      ..onDispose(() => log.add('first:${child.isDisposed}'))
      ..onDispose(() {
        log.add('second:${scope.isDisposed}');
        scope
          ..onDispose(() => log.add('late'))
          ..dispose();
      })
      ..dispose()
      ..dispose();
    expect(log, ['second:true', 'late', 'first:false', 'child']);
  });

  test('a failed cleanup is reported and does not stop the others', () {
    scope
      ..onDispose(() => log.add('last'))
      ..onDispose(() => throw StateError('cleanup'))
      ..dispose()
      ..onDispose(() => throw StateError('late'));
    expect(
      [log, errors],
      [
        ['last'],
        [isStateError, isStateError],
      ],
    );
  });

  group('own', () {
    test('returns the item and ends it with the scope', () {
      final child = scope.own(Scope());
      expect(scope.ownedCount, 1);
      scope.dispose();
      expect(child.isDisposed, isTrue);
    });

    test('ends the item at once if the scope has ended', () {
      scope.dispose();
      expect(scope.own(Scope()).isDisposed, isTrue);
      expect(scope.ownedCount, 0);
    });

    test('forgets a child that has ended before or after', () {
      scope.own(Scope()).dispose();
      scope.own(Scope()..dispose());
      expect(scope.ownedCount, 0);
    });

    test('moves a child between owners', () {
      final other = Scope();
      final child = scope.own(other.own(Scope()));
      other.dispose();
      expect(
        [child.isDisposed, other.ownedCount, scope.ownedCount],
        [false, 0, 1],
      );
      scope.dispose();
      expect(child.isDisposed, isTrue);
    });
  });

  group('a controller', () {
    test('works from its constructor and ends with its owner', () {
      final counter = scope.own(_Counter(log));
      counter.count.value = 2;
      expect(
        [counter.doubled.value, log],
        [
          4,
          ['count:2'],
        ],
      );

      scope.dispose();
      expect((counter.isDisposed, counter.count.hasListeners), (true, false));
      counter.count.value = 3;
      expect(
        [counter.doubled.value, log],
        [
          6,
          ['count:2'],
        ],
      );
    });

    test('runs an override once however it ends', () {
      const once = ['dispose, disposed: false'];
      scope.own(_Closing(log)).dispose();
      expect([log, scope.ownedCount], [once, 0]);

      log.clear();
      scope.own(Scope()).own(_Closing(log));
      scope.dispose();
      expect(log, once);

      log.clear();
      scope.own(_Closing(log));
      expect(log, once, reason: 'the owner has already ended');
    });

    test('ends with its owner even if the override fails', () {
      final counter = scope.own(_Closing(log, fails: true));
      scope.dispose();
      expect((counter.isDisposed, counter.count.hasListeners), (true, false));
      expect(errors, [isStateError]);
    });
  });
}
