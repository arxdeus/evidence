import 'dart:async';

import 'package:evidence/evidence.dart';
import 'package:evidence/inspector.dart';
import 'package:test/test.dart';

import 'support.dart';

base class _Counter with ScopeMixin {
  _Counter({this.onMount});

  final void Function(_Counter self)? onMount;
  int mounts = 0;

  late final MutableFact<int> count = scope.source(0);
  late final DerivedFact<int> doubled = scope.derived(() => count.value * 2);

  @override
  String get scopeLabel => 'counter';

  @override
  void mount() {
    super.mount();
    mounts++;
    doubled.keepAlive();
    onMount?.call(this);
  }
}

final class _Closing extends _Counter {
  _Closing(this.log, {this.onDispose, super.onMount});

  final List<String> log;
  final FutureOr<void> Function()? onDispose;

  @override
  FutureOr<void> dispose() async {
    log.add('dispose, disposed: $isDisposed');
    await onDispose?.call();
    await super.dispose();
  }
}

void main() {
  late Scope parent;
  setUp(() => parent = Scope());

  test('own mounts the controller once in a child scope', () {
    Scope? parentAtMount;
    final counter = parent.own(
      _Counter(
        onMount: (self) => parentAtMount = self.scope.parent,
      ),
    );

    expect(counter.mounts, 1);
    expect(parentAtMount, same(parent));
    expect(parent.children, [same(counter.scope)]);
    expect(counter.scope.label, 'counter');
  });

  test('an owned controller shares the graph of its parent', () {
    final counter = parent.own(_Counter());
    final next = parent.derived(() => counter.doubled.value + 1);
    counter.count.value = 2;
    expect(next.value, 5);
  });

  test('a controller without an owner fails and can still be owned', () {
    final counter = _Counter();
    final notMounted = throwsA(
      isStateError.having((e) => e.message, 'message', contains('own()')),
    );
    expect(() => counter.scope, notMounted);
    expect(() => counter.count, notMounted);
    expect(() => counter.doubled.value, notMounted);
    expect((counter.mounts, counter.isDisposed), (0, false));

    parent.own(counter);
    counter.count.value = 2;
    expect((counter.mounts, counter.doubled.value), (1, 4));
  });

  test('a mounted controller cannot be owned again', () {
    final owned = parent.own(_Counter());
    expect(() => parent.own(owned), throwsStateError);
    expect(() => Scope().own(owned), throwsStateError);

    expect((owned.isDisposed, owned.mounts), (false, 1));
    expect(parent.children, [same(owned.scope)]);
  });

  test('an inactive parent disposes the controller without mounting', () {
    parent.dispose();
    final counter = parent.own(_Counter());
    expect((counter.isDisposed, counter.mounts), (true, 0));
  });

  test('a failed mount releases everything and rethrows', () {
    final input = parent.source(0);
    final counter = _Counter(
      onMount: (self) {
        self.scope.onChange(input, (_, _) {});
        throw StateError('mount');
      },
    );
    expect(() => parent.own(counter), throwsStateError);
    expect(counter.isDisposed, isTrue);
    expect(parent.children, isEmpty);
    expect(input.hasListeners, isFalse);
  });

  test('disposing the parent releases what the controller holds', () {
    final log = <String>[];
    final counter = parent.own(
      _Counter(onMount: (self) => self.scope.onDispose(() => log.add('bye'))),
    );
    parent.dispose();
    expect(counter.isDisposed, isTrue);
    expect(counter.count.isDisposed, isTrue);
    expect(log, ['bye']);
  });

  test('disposing the controller leaves its parent', () {
    final counter = parent.own(_Counter())..dispose();
    expect(counter.isDisposed, isTrue);
    expect(parent.isActive, isTrue);
    expectNoResources(parent);
  });

  test('a controller disposed before use never mounts', () {
    final counter = _Counter()..dispose();
    expect(counter.scope.isDisposed, isTrue);
    expect((counter.isDisposed, counter.mounts), (true, 0));
  });

  group('an overridden dispose', () {
    const once = ['dispose, disposed: false'];
    late List<String> log;
    setUp(() => log = []);

    test('runs once however the controller ends', () async {
      await parent.own(_Closing(log)).dispose();
      expect(log, once, reason: 'directly');

      log.clear();
      await parent.own(_Closing(log)).scope.dispose();
      expect(log, once, reason: 'through its scope');

      log.clear();
      final nested = parent.child().own(_Closing(log));
      await parent.dispose();
      expect(log, once, reason: 'through an ancestor');
      expect(nested.isDisposed, isTrue);

      log.clear();
      parent.own(_Closing(log));
      expect(log, once, reason: 'the parent is no longer active');
    });

    test('is awaited but does not keep the scope open', () async {
      final gate = Completer<void>();
      final counter = parent.own(_Closing(log, onDispose: () => gate.future));
      var isDone = false;
      final done = Future<void>.sync(
        parent.dispose,
      ).then((_) => isDone = true);
      expect(counter.isDisposed, isTrue);
      await turn();
      expect(isDone, isFalse);

      gate.complete();
      await done;
      expect(log, once);
    });

    test('reports its error and still releases the scope', () async {
      final errors = <Object>[];
      final parent = Scope(errorReporter: (e, _, {meta}) => errors.add(e));
      final counter = parent.own(
        _Closing(log, onDispose: () => throw StateError('dispose')),
      );
      await parent.dispose();
      expect((counter.isDisposed, counter.count.isDisposed), (true, true));
      expect(errors, [isStateError]);
    });

    test('runs after a failed mount', () {
      final counter = _Closing(
        log,
        onMount: (_) => throw StateError('mount'),
      );
      expect(() => parent.own(counter), throwsStateError);
      expect(log, once);
      expect(counter.isDisposed, isTrue);
      expectNoResources(parent);
    });
  });
}
