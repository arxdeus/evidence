import 'dart:async';

import 'package:evidence/evidence.dart';
import 'package:evidence/src/scope.dart' show OwnedItems;

import 'support.dart';

final _strategies = <String, EventTransformer<Object?, Object?>>{
  'sequential': sequential(),
  'concurrent': concurrent(),
  'droppable': droppable(),
  'restartable': restartable(),
};

/// Submits tasks that log their progress and finish on demand.
final class _Tasks {
  _Tasks(this.pipeline);

  final Pipeline pipeline;
  final log = <String>[];
  final _gates = <String, Completer<void>>{};
  final contexts = <String, PipelineEventContext>{};

  /// Returns the task name, or null if the task was skipped.
  Future<String?> run(String name) {
    final gate = _gates[name] = Completer<void>();
    return pipeline.run<String?>((context) async {
      contexts[name] = context;
      log.add('+$name');
      await gate.future;
      log.add('-$name');
      return name;
    });
  }

  Future<void> finish(String name) {
    _gates[name]!.complete();
    return turn();
  }

  bool isActive(String name) => contexts[name]!.isActive;
}

void main() {
  _Tasks start(EventTransformer<Object?, Object?> transformer) =>
      _Tasks(Pipeline(transformer: transformer));

  group('strategies', () {
    test('sequential runs one task at a time in order', () async {
      final tasks = start(sequential());
      final results = Future.wait([
        tasks.run('a'),
        tasks.run('b'),
        tasks.run('c'),
      ]);
      await turn();
      expect(tasks.log, ['+a']);
      await tasks.finish('b');
      expect(tasks.log, ['+a']);
      await tasks.finish('a');
      await tasks.finish('c');
      expect(tasks.log, ['+a', '-a', '+b', '-b', '+c', '-c']);
      expect(await results, ['a', 'b', 'c']);
    });

    test('concurrent runs all tasks at once', () async {
      final tasks = start(concurrent());
      final results = Future.wait([tasks.run('a'), tasks.run('b')]);
      await turn();
      expect(tasks.log, ['+a', '+b']);
      await tasks.finish('b');
      expect((tasks.isActive('a'), tasks.log.last), (true, '-b'));
      await tasks.finish('a');
      expect(await results, ['a', 'b']);
    });

    test('droppable never calls tasks submitted while one runs', () async {
      final tasks = start(droppable());
      final first = tasks.run('a');
      // Without a pause as well: a double tap comes before the first `await`.
      expect(await tasks.run('b'), isNull);
      await turn();
      expect(await tasks.run('c'), isNull);
      expect(tasks.log, ['+a']);
      expect(tasks.isActive('a'), isTrue);

      await tasks.finish('a');
      expect(await first, 'a');
      final next = tasks.run('d');
      await turn();
      expect(tasks.isActive('d'), isTrue);
      await tasks.finish('d');
      expect(await next, 'd');
    });

    test('droppable has no result for a task that cannot be null', () async {
      final pipeline = Pipeline(transformer: droppable());
      final gate = Completer<int>();
      final first = pipeline.run((_) => gate.future);
      await expectLater(
        pipeline.run((_) async => 2),
        throwsA(isA<PipelineCancelled>()),
      );
      // Nobody awaits this one, so its error must not reach the zone.
      unawaited(pipeline.run((_) async => 3));
      await turn();
      expect(errors, isEmpty);

      final disposal = pipeline.dispose(force: false);
      gate.complete(1);
      await disposal;
      expect(await first, 1);
    });

    test('droppable answers the caller of a wrapped task too', () async {
      final tasks = start(
        (source, process) => droppable<List<Object?>, Object?>()(
          source.map((task) => [task]),
          (event) => process(event.single),
        ),
      );
      final first = tasks.run('a');
      await turn();
      final dropped = tasks.run('b');
      await turn();
      expect((tasks.isActive('a'), tasks.isActive('b')), (true, false));
      await tasks.finish('b');
      await tasks.finish('a');
      expect([await first, await dropped], ['a', 'b']);
    });

    test('restartable deactivates the task it replaces', () async {
      final tasks = start(restartable());
      final first = tasks.run('a');
      await turn();
      final second = tasks.run('b');
      await turn();
      expect((tasks.isActive('a'), tasks.isActive('b')), (false, true));

      // A started task still supplies its own outcome.
      await tasks.finish('a');
      expect(await first, 'a');
      expect(tasks.isActive('b'), isTrue);
      await tasks.finish('b');
      expect(await second, 'b');
    });

    for (final MapEntry(key: name, value: transformer) in _strategies.entries) {
      test('$name keeps a task submitted right after another one', () async {
        final pipeline = Pipeline(transformer: transformer);
        Future<bool> task(PipelineEventContext context) async {
          await turn();
          return context.isActive;
        }

        expect(await pipeline.run(task), isTrue);
        expect(await pipeline.run(task), isTrue, reason: 'after an await');
        expect(
          await pipeline.run(task).then((_) => pipeline.run(task)),
          isTrue,
          reason: 'inside then',
        );
        try {
          await pipeline.run<void>((_) async {
            await turn();
            throw const FormatException();
          });
        } on FormatException {
          expect(await pipeline.run(task), isTrue, reason: 'a retry');
        }
      });
    }
  });

  group('a failing task', () {
    for (final MapEntry(key: name, value: transformer) in _strategies.entries) {
      test('rejects only its own future when $name', () async {
        final pipeline = Pipeline(transformer: transformer);
        await expectLater(
          pipeline.run<int>((_) async => throw StateError('async')),
          throwsStateError,
        );
        await expectLater(
          pipeline.run<int>((_) => throw StateError('sync')),
          throwsStateError,
        );
        expect(await pipeline.run((_) async => 1), 1);
        await pipeline.dispose(force: false);
      });
    }

    test('does not block the tasks queued behind it', () async {
      final pipeline = Pipeline(transformer: sequential());
      final failed = expectLater(
        pipeline.run<int>((_) async => throw StateError('first')),
        throwsStateError,
      );
      final next = pipeline.run((_) async => 2);
      await failed;
      expect(await next, 2);
    });

    test('reports its error even after it was canceled', () async {
      final pipeline = Pipeline(transformer: restartable());
      final gate = Completer<int>();
      final failed = expectLater(
        pipeline.run((_) => gate.future),
        throwsStateError,
      );
      await turn();
      final next = pipeline.run((_) async => 2);
      gate.completeError(StateError('late'));
      await failed;
      expect(await next, 2);
    });
  });

  group('a task discarded from the queue', () {
    test('is never called and has no result to give', () async {
      final pipeline = Pipeline(transformer: sequential());
      final gate = Completer<void>();
      final running = pipeline.run<void>((_) => gate.future);
      var calls = 0;
      Future<int> task(PipelineEventContext _) async => ++calls;
      final nullable = pipeline.run<int?>(task);
      final required = pipeline.run<int>(task);
      await turn();

      unawaited(pipeline.dispose());
      expect(await nullable, isNull);
      await expectLater(required, throwsA(isA<PipelineCancelled>()));
      gate.complete();
      await running;
      expect(calls, 0);
    });

    test('raises no unhandled error if nobody awaits it', () async {
      final unhandled = <Object>[];
      await runZonedGuarded(() async {
        final pipeline = Pipeline(transformer: sequential());
        final gate = Completer<int>();
        unawaited(pipeline.run<int>((_) => gate.future));
        unawaited(pipeline.run<int>((_) async => 1));
        await turn();
        unawaited(pipeline.dispose());
        await turn();
        gate.complete(0);
        await turn();
      }, (error, _) => unhandled.add(error));
      expect(unhandled, isEmpty);
    });
  });

  group('graceful disposal', () {
    test('finishes queued tasks and deactivates new ones', () async {
      final tasks = start(sequential());
      final accepted = Future.wait([tasks.run('a'), tasks.run('b')]);
      await turn();
      var isDone = false;
      final disposal = tasks.pipeline
          .dispose(force: false)
          .then((_) => isDone = true);
      final late = tasks.run('late');
      expect(tasks.isActive('late'), isFalse);
      expect(tasks.isActive('a'), isTrue);
      await tasks.finish('late');
      expect(await late, 'late');

      await tasks.finish('a');
      expect((tasks.isActive('b'), isDone), (true, false));
      await tasks.finish('b');
      await disposal;
      expect(await accepted, ['a', 'b']);
      expect(tasks.log, ['+a', '+late', '-late', '-a', '+b', '-b']);
    });

    test('waits for a replaced task that is still running', () async {
      final tasks = start(restartable());
      final results = Future.wait([
        tasks.run('a'),
        turn().then((_) => tasks.run('b')),
      ]);
      await turn();
      await turn();
      var isDone = false;
      final disposal = tasks.pipeline
          .dispose(force: false)
          .then((_) => isDone = true);
      await tasks.finish('b');
      expect(isDone, isFalse);
      await tasks.finish('a');
      await disposal;
      expect(await results, ['a', 'b']);
    });

    test('completes even if the last task fails', () async {
      final pipeline = Pipeline(transformer: sequential());
      final failed = expectLater(
        pipeline.run<int>((_) async => throw StateError('last')),
        throwsStateError,
      );
      await pipeline.dispose(force: false);
      await failed;
    });

    test('can be requested by a task', () async {
      final pipeline = Pipeline(transformer: sequential());
      late Future<void> disposal;
      final result = pipeline.run((_) async {
        disposal = pipeline.dispose(force: false);
        return 1;
      });
      expect(await result, 1);
      await disposal;
    });

    for (final MapEntry(key: name, value: transformer) in _strategies.entries) {
      test('completes when idle and $name', () async {
        final pipeline = Pipeline(transformer: transformer);
        await pipeline.run((_) async => 1);
        await pipeline.dispose(force: false);
        await pipeline.dispose(force: false);
        await pipeline.dispose();
        // A late task still runs, but is told not to do anything.
        expect(await pipeline.run((c) async => c.isActive), isFalse);
      });
    }
  });

  group('forced disposal', () {
    test('deactivates the running task and skips the queue', () async {
      final tasks = start(sequential());
      final running = tasks.run('a');
      final queued = tasks.run('b');
      await turn();
      unawaited(tasks.pipeline.dispose());
      expect(tasks.isActive('a'), isFalse);
      expect(await queued, isNull);

      await tasks.finish('a');
      expect(await running, 'a');
      expect(tasks.log, ['+a', '-a']);
    });

    test('deactivates every concurrent task', () async {
      final tasks = start(concurrent());
      final results = Future.wait([tasks.run('a'), tasks.run('b')]);
      await turn();
      unawaited(tasks.pipeline.dispose());
      expect((tasks.isActive('a'), tasks.isActive('b')), (false, false));
      await tasks.finish('a');
      await tasks.finish('b');
      expect(await results, ['a', 'b']);
    });

    test('interrupts a graceful one', () async {
      final tasks = start(sequential());
      final running = tasks.run('a');
      final queued = tasks.run('b');
      await turn();
      final disposal = tasks.pipeline.dispose(force: false);
      unawaited(tasks.pipeline.dispose());
      expect(tasks.isActive('a'), isFalse);
      expect(await queued, isNull);
      await tasks.finish('a');
      await disposal;
      expect(await running, 'a');
      expect(tasks.log, ['+a', '-a']);
    });
  });

  group('a custom transformer', () {
    Stream<Object?> firstOnly(
      Stream<Object?> source,
      EventMapper<Object?, Object?> process,
    ) => source.take(1).asyncExpand(process);

    test('controls the order and sees every result', () async {
      final results = <Object?>[];
      final pipeline = Pipeline(
        transformer: (source, process) => source.asyncExpand(
          (event) => process(event).map((result) {
            results.add(result);
            return result;
          }),
        ),
      );
      final returned = Future.wait([
        pipeline.run((_) async => 1),
        pipeline.run((_) async => 2),
      ]);
      expect(await returned, [1, 2]);
      await turn();
      expect(results, [1, 2]);
      await pipeline.dispose(force: false);
    });

    test('that ends early settles the queue', () async {
      final tasks = start(firstOnly);
      final first = tasks.run('a');
      final queued = tasks.run('b');
      final required = expectLater(
        tasks.pipeline.run<int>((_) async => fail('must not start')),
        throwsA(isA<PipelineCancelled>()),
      );
      await turn();
      await tasks.finish('a');

      expect(await first, 'a');
      expect(await queued, isNull);
      await required;
      expect(tasks.log, ['+a', '-a']);
      await tasks.pipeline.dispose(force: false);
    });

    test('that ends early completes a pending disposal', () async {
      final tasks = start(firstOnly);
      final first = tasks.run('a');
      final queued = tasks.run('b');
      await turn();
      final disposal = tasks.pipeline.dispose(force: false);
      await tasks.finish('a');
      expect(await first, 'a');
      expect(await queued, isNull);
      await disposal;
    });
  });

  test('a scope disposes its pipeline', () async {
    final scope = Scope();
    final tasks = _Tasks(scope.own(Pipeline(transformer: sequential())));
    final running = tasks.run('a');
    final queued = tasks.run('b');
    await turn();
    scope.dispose();
    expect(tasks.isActive('a'), isFalse);
    expect(await queued, isNull);
    await tasks.finish('a');
    expect(await running, 'a');
  });

  group('a scope forgets a pipeline', () {
    test('that was disposed by hand, in every scope that owns it', () {
      final scopes = [Scope(), Scope()];
      final pipeline = Pipeline(transformer: sequential());
      for (final scope in scopes) {
        scope.own(pipeline);
      }
      unawaited(pipeline.dispose());
      expect([for (final scope in scopes) scope.ownedCount], [0, 0]);
      scopes.first.own(pipeline);
      expect(scopes.first.ownedCount, 0);
    });

    test('only after a graceful disposal has finished', () async {
      final scope = Scope();
      final tasks = _Tasks(scope.pipeline(transformer: sequential()));
      final running = tasks.run('a');
      await turn();
      final disposal = tasks.pipeline.dispose(force: false);
      await tasks.pipeline.dispose(force: false);
      expect(scope.ownedCount, 1);
      await tasks.finish('a');
      await disposal;
      expect((await running, scope.ownedCount), ('a', 0));
    });

    test('and can still interrupt a graceful disposal', () async {
      final scope = Scope();
      final tasks = _Tasks(scope.pipeline(transformer: sequential()));
      final running = tasks.run('a');
      await turn();
      final disposal = tasks.pipeline.dispose(force: false);
      scope.dispose();
      expect(tasks.isActive('a'), isFalse);
      await tasks.finish('a');
      await disposal;
      expect(await running, 'a');
    });

    test('but the end of any owner ends it', () async {
      final scopes = [Scope(), Scope()];
      final pipeline = Pipeline(transformer: sequential());
      for (final scope in scopes) {
        scope.own(pipeline);
      }
      scopes.first.dispose();
      expect(scopes.last.ownedCount, 0);
      expect(await pipeline.run((c) async => c.isActive), isFalse);
    });
  });
}
