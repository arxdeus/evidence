import 'dart:async';
import 'dart:collection';

import 'package:evidence/src/base_subscription.dart';

part 'task_queue.dart';

/// Runs asynchronous tasks under one concurrency strategy.
///
/// ```dart
/// final search = Pipeline(transformer: restartable());
///
/// Future<void> onQueryChanged(String query) => search.run((context) async {
///   final results = await api.search(query);
///   // A newer query has replaced this one.
///   if (!context.isActive) return;
///   show(results);
/// });
/// ```
final class Pipeline {
  /// Creates a pipeline that schedules its tasks with [transformer].
  Pipeline({required EventTransformer<Object?, Object?> transformer})
    : _queue = _TaskQueue(transformer);

  final _TaskQueue _queue;

  /// Submits [task] and returns its result or error.
  ///
  /// A failed task does not affect the following ones. A task that has started
  /// supplies its own outcome even if it is cancelled, so check
  /// [PipelineEventContext.isActive] before applying side effects.
  ///
  /// After [dispose], the task runs at once with an inactive context. A forced
  /// disposal skips tasks that are still queued: they return null if [R]
  /// allows it and fail with [PipelineCancelled] otherwise.
  Future<R> run<R>(Future<R> Function(PipelineEventContext context) task) {
    final completer = Completer<R>.sync();
    _queue.add(
      _Task(task, completer, _queue, acceptsNull: _acceptsNull<R>()),
    );
    return completer.future;
  }

  static bool _acceptsNull<R>() => switch (null) {
    R _ => true,
    _ => false,
  };

  /// Stops the pipeline.
  ///
  /// By default, queued and running tasks finish first and stay active until
  /// then. With [force], queued tasks are skipped, running tasks become
  /// inactive immediately, and the future may still wait for them to return.
  ///
  /// Repeated calls are safe, but only the first graceful call waits for the
  /// tasks. A forced call can interrupt a graceful one.
  Future<void> dispose({bool force = false}) => _queue.dispose(force: force);
}

/// Tells a running pipeline task whether it should continue.
///
/// Cancellation is cooperative: a task keeps running until it returns, so
/// check [isActive] after each `await` and before expensive work.
///
/// ```dart
/// await pipeline.run((context) async {
///   for (final item in items) {
///     if (!context.isActive) return;
///     await upload(item);
///   }
/// });
/// ```
abstract final class PipelineEventContext {
  /// Whether the task should continue.
  ///
  /// Becomes false when the transformer cancels the task, for example because
  /// a newer one replaced it, or when the pipeline stops. It is false from the
  /// start for a task submitted after disposal.
  bool get isActive;
}

/// Decides when the events of a [Pipeline] are processed.
///
/// Calling `process` creates the result stream of one event. Listening to that
/// stream starts the task, and canceling the subscription makes its context
/// inactive. The built-in strategies are `sequential`, `concurrent`,
/// `droppable` and `restartable`.
///
/// ```dart
/// // Runs tasks one at a time, starting each after a short delay.
/// Stream<R> delayed<E, R>(
///   Stream<E> source,
///   Stream<R> Function(E event) process,
/// ) => source.asyncExpand((event) async* {
///   await Future<void>.delayed(const Duration(milliseconds: 50));
///   yield* process(event);
/// });
/// ```
typedef EventTransformer<E, R> =
    Stream<R> Function(
      Stream<E> source,
      Stream<R> Function(E event) process,
    );

/// Creates the stream of results for a single event.
typedef EventMapper<E, R> = Stream<R> Function(E event);

/// Reports that a queued task was discarded before it started.
///
/// Happens on a forced disposal, or if a custom transformer ends early.
///
/// Only tasks with a non-nullable result fail with it. Others return null.
final class PipelineCancelled implements Exception {
  /// Creates a cancellation signal.
  const PipelineCancelled();
}
