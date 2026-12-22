import 'dart:async';

import 'package:evidence/evidence.dart';
import 'package:test/test.dart';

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

    test('droppable deactivates tasks submitted while one runs', () async {
      final tasks = start(droppable());
      final first = tasks.run('a');
      await turn();
      // A dropped task still starts and supplies its own outcome.
      final dropped = tasks.run('b');
      await turn();
      expect(tasks.log, ['+a', '+b']);
      expect((tasks.isActive('a'), tasks.isActive('b')), (true, false));
      await tasks.finish('b');
      expect(await dropped, 'b');
      expect(tasks.isActive('a'), isTrue);

      await tasks.finish('a');
      expect(await first, 'a');
      final next = tasks.run('c');
      await turn();
      expect(tasks.isActive('c'), isTrue);
      await tasks.finish('c');
      expect(await next, 'c');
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
        await pipeline.dispose();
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

      final disposal = pipeline.dispose(force: true);
      expect(await nullable, isNull);
      await expectLater(required, throwsA(isA<PipelineCancelled>()));
      gate.complete();
      await running;
      await disposal;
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
        final disposal = pipeline.dispose(force: true);
        await turn();
        gate.complete(0);
        await disposal;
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
      var disposed = false;
      final disposal = tasks.pipeline.dispose().then((_) => disposed = true);
      final late = tasks.run('late');
      expect(tasks.isActive('late'), isFalse);
      expect(tasks.isActive('a'), isTrue);
      await tasks.finish('late');
      expect(await late, 'late');

      await tasks.finish('a');
      expect((tasks.isActive('b'), disposed), (true, false));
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
      var disposed = false;
      final disposal = tasks.pipeline.dispose().then((_) => disposed = true);
      await tasks.finish('b');
      expect(disposed, isFalse);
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
      await pipeline.dispose();
      await failed;
    });

    test('can be requested by a task', () async {
      final pipeline = Pipeline(transformer: sequential());
      late Future<void> disposal;
      final result = pipeline.run((_) async {
        disposal = pipeline.dispose();
        return 1;
      });
      expect(await result, 1);
      await disposal;
    });

    for (final MapEntry(key: name, value: transformer) in _strategies.entries) {
      test('completes when idle and $name', () async {
        final pipeline = Pipeline(transformer: transformer);
        await pipeline.run((_) async => 1);
        await pipeline.dispose();
        await pipeline.dispose();
        await pipeline.dispose(force: true);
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
      final disposal = tasks.pipeline.dispose(force: true);
      expect(tasks.isActive('a'), isFalse);
      expect(await queued, isNull);

      await tasks.finish('a');
      expect(await running, 'a');
      await disposal;
      expect(tasks.log, ['+a', '-a']);
    });

    test('deactivates every concurrent task', () async {
      final tasks = start(concurrent());
      final results = Future.wait([tasks.run('a'), tasks.run('b')]);
      await turn();
      final disposal = tasks.pipeline.dispose(force: true);
      expect((tasks.isActive('a'), tasks.isActive('b')), (false, false));
      await tasks.finish('a');
      await tasks.finish('b');
      expect(await results, ['a', 'b']);
      await disposal;
    });

    test('interrupts a graceful one', () async {
      final tasks = start(sequential());
      final running = tasks.run('a');
      final queued = tasks.run('b');
      await turn();
      final graceful = tasks.pipeline.dispose();
      final forced = tasks.pipeline.dispose(force: true);
      expect(tasks.isActive('a'), isFalse);
      expect(await queued, isNull);
      await tasks.finish('a');
      await Future.wait([graceful, forced]);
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
      await pipeline.dispose();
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
      await tasks.pipeline.dispose();
    });

    test('that ends early completes a pending disposal', () async {
      final tasks = start(firstOnly);
      final first = tasks.run('a');
      final queued = tasks.run('b');
      await turn();
      final disposal = tasks.pipeline.dispose();
      await tasks.finish('a');
      expect(await first, 'a');
      expect(await queued, isNull);
      await disposal;
    });
  });

  test('disposing the scope forces its pipeline to stop', () async {
    final scope = Scope();
    final tasks = _Tasks(scope.pipeline(transformer: sequential()));
    final running = tasks.run('a');
    final queued = tasks.run('b');
    await turn();
    final disposal = scope.dispose();
    expect(tasks.isActive('a'), isFalse);
    expect(await queued, isNull);
    await tasks.finish('a');
    expect(await running, 'a');
    await disposal;
  });
}
