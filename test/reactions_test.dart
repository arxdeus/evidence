import 'dart:async';

import 'package:evidence/evidence.dart';
import 'package:evidence/inspector.dart';
import 'package:test/test.dart';

import 'support.dart';

const _day = Duration(days: 1);

void main() {
  group('whenPresent', () {
    test('replaces effect, stream and timer with each value', () async {
      final scope = Scope(
        diagnostics: const Diagnostics.full(),
        label: 'private',
      );
      final key = scope.absent<bool>(redactFromTrace: true);
      final off = StreamController<int>.broadcast(sync: true);
      final on = StreamController<int>.broadcast(sync: true);
      final log = <String>[];
      scope.whenPresent(key)
        ..effect(
          enter: (v) => log.add('+$v'),
          exit: (v) => log.add('-$v'),
        )
        ..listen(
          (v) => v ? on.stream : off.stream,
          (v, n) => log.add('$v:$n'),
        )
        ..delay((_) => Duration.zero, (v) => log.add('tick:$v'));
      expect(log, isEmpty);
      expect(scope.usage.subscriptions, 0);

      // `false` is a value. Only null means absent.
      key.value = false;
      off.add(1);
      key.value = true;
      expect((off.hasListener, on.hasListener), (false, true));
      expect(scope.usage.subscriptions, 1);
      off.add(2);
      on.add(3);

      await turn();
      key.value = null;
      expect((on.hasListener, scope.usage.timers), (false, 0));
      expect(log, [
        '+false',
        'false:1',
        '-false',
        '+true',
        'true:3',
        'tick:true',
        '-true',
      ]);

      final entered = scope.trace.entries.where(
        (e) => e.kind == TraceEntryKind.reactionEntered,
      );
      expect(entered, hasLength(6));
      expect(entered.map((e) => e.ownerLabel).toSet(), {'private'});
      expect(entered.map((e) => e.detail).toSet(), {'<redacted>'});
      await scope.dispose();
      await off.close();
      await on.close();
    });

    test('starts no timer without a duration', () {
      final scope = Scope();
      scope
          .whenPresent(scope.source<int?>(1))
          .delay((_) => null, (_) => fail('must not fire'));
      expect(scope.usage.timers, 0);
    });
  });

  group('when', () {
    test('runs every resource only while the condition holds', () async {
      final scope = Scope();
      final active = scope.source(false);
      final value = scope.source(1);
      final bus = StreamController<int>.broadcast(sync: true);
      final log = <String>[];
      scope.when(active)
        ..effect(enter: () => log.add('+'), exit: () => log.add('-'))
        ..listen(() => bus.stream, (n) => log.add('s$n'))
        ..onChange(value, (_, n) => log.add('v$n'), fireImmediately: true)
        ..periodic(_day, () => log.add('p'), fireImmediately: true)
        ..delay(Duration.zero, () => log.add('d'));

      active.value = true;
      expect(scope.usage.timers, 2);
      bus.add(1);
      value.value = 2;
      active.value = false;
      expect((scope.usage.timers, bus.hasListener), (0, false));

      value.value = 3;
      bus.add(2);
      active.value = true;
      await turn();
      expect(scope.usage.timers, 1, reason: 'a fired delay leaves the scope');

      await scope.dispose();
      expect((scope.usage.timers, bus.hasListener), (0, false));
      expect(log, ['+', 'v1', 'p', 's1', 'v2', '-', '+', 'v3', 'p', 'd', '-']);
      await bus.close();
    });

    test('enters immediately if the condition already holds', () {
      final scope = Scope();
      final log = <String>[];
      scope
          .when(scope.source(true))
          .effect(enter: () => log.add('+'), exit: () => log.add('-'));
      expect(log, ['+']);
      scope.dispose();
      expect(log, ['+', '-']);
    });
  });

  test('a failing callback is reported with its reaction and phase', () {
    final reports = <String>[];
    final scope = Scope(
      errorReporter: (error, stack, {meta}) {
        final label = meta?['reaction'] ?? meta?['subscription'];
        reports.add('$label:${meta?['phase']}');
      },
    );
    final active = scope.source(true);
    final key = scope.source<bool?>(false);
    Never fail() => throw StateError('callback');
    scope.when(active)
      ..effect(enter: fail, exit: fail, label: 'effect')
      ..listen<int>(fail, (_) {}, label: 'stream');
    scope.whenPresent(key).delay((_) => fail(), (_) {}, label: 'timer');

    active.value = false;
    expect(reports, [
      'effect:enter',
      'stream:stream',
      'timer:duration',
      'effect:exit',
    ]);
  });

  test('a condition that fails keeps its reactions as they are', () {
    final errors = <Object>[];
    final scope = Scope(errorReporter: (e, _, {meta}) => errors.add(e));
    final input = scope.source(0);
    final on = scope.derived(() => 10 ~/ input.value > 1);
    final log = <String>[];
    scope.when(on).effect(enter: () => log.add('+'), exit: () => log.add('-'));
    expect(log, isEmpty);
    expect(errors, hasLength(1));

    input.value = 1;
    input.value = 0;
    expect(log, ['+']);
    expect(errors, hasLength(2));
    input.value = 10;
    expect(log, ['+', '-']);
  });

  group('a reaction changed from its own callback', () {
    test('does not enter again after exit disposes the scope', () {
      final root = Scope();
      final scope = root.child();
      final key = root.source<int?>(1);
      final log = <String>[];
      scope
          .whenPresent(key)
          .effect(
            enter: (v) => log.add('+$v'),
            exit: (v) {
              log.add('-$v');
              scope.dispose();
            },
          );
      key.value = 2;
      expect(log, ['+1', '-1']);
    });

    test('enters only the latest value after exit writes the source', () {
      final scope = Scope();
      final key = ExternalValue<int?>(1);
      final log = <String>[];
      scope
          .whenPresent(key)
          .effect(
            enter: (v) => log.add('+$v'),
            exit: (v) {
              log.add('-$v');
              if (v == 1) key.value = 3;
            },
          );
      key.value = 2;
      scope.dispose();
      expect(log, ['+1', '-1', '+3', '-3']);
    });

    test('subscribes once if the condition flips inside the factory', () {
      final scope = Scope();
      final on = ExternalValue(false);
      final bus = StreamController<int>.broadcast(sync: true);
      final seen = <int>[];
      var flips = true;
      scope.when(on).listen(() {
        if (flips) {
          flips = false;
          on
            ..value = false
            ..value = true;
        }
        return bus.stream;
      }, seen.add);

      on.value = true;
      bus.add(1);
      expect(seen, [1]);
      expect(scope.usage.subscriptions, 1);
      on.value = false;
      expect(bus.hasListener, isFalse);
      unawaited(bus.close());
    });

    test('cancels a stream whose first event ends the activation', () {
      final scope = Scope();
      final on = ExternalValue(false);
      var canceled = false;
      scope
          .when(on)
          .listen(
            () => _EagerStream(onCancel: () => canceled = true),
            (_) => on.value = false,
          );
      on.value = true;
      expect((canceled, scope.usage.subscriptions), (true, 0));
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
