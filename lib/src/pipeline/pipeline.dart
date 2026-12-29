import 'dart:async';
import 'dart:collection';

import 'package:evidence/src/scope.dart';
import 'package:evidence/src/subscription.dart';
import 'package:meta/meta.dart';

part 'task_queue.dart';

/// Runs asynchronous tasks under one concurrency strategy.
///
/// ```dart
/// late final _search = own(Pipeline(transformer: restartable()));
///
/// Future<void> onQueryChanged(String query) => _search.run((context) async {
///   final results = await api.search(query);
///   // A newer query has replaced this one.
///   if (!context.isActive) return;
///   show(results);
/// });
/// ```
final class Pipeline with Ownable implements Disposable {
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
  /// disposal skips tasks that are still queued, and `droppable` skips those
  /// submitted while another one runs. A skipped task is never called: it
  /// returns null if [R] allows it and fails with [PipelineCancelled]
  /// otherwise.
  Future<R> run<R>(Future<R> Function(PipelineEventContext context) task) {
    // Not a sync completer: the caller must continue after the transformer has
    // heard that this task is done. Otherwise `droppable` would drop a task
    // that the caller submits right after this one.
    final completer = Completer<R>();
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
  /// Skips the queued tasks and makes the running ones inactive. Without
  /// [force] all accepted tasks finish first and stay active until then.
  ///
  /// Only the first call waits for the tasks. A forced call can interrupt one
  /// that is not.
  @override
  Future<void> dispose({bool force = true}) =>
      _queue.dispose(force: force, onStopped: leaveOwners);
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
/// An event that never starts leaves the caller of [Pipeline.run] waiting, so
/// use `droppable` to skip events: it answers the caller.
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

/// An event whose caller waits for an answer even if it is never processed.
@internal
abstract interface class Discardable {
  /// Answers the caller without processing the event.
  void discard();
}

/// Reports that a task was discarded before it started.
///
/// Happens if `droppable` drops it, on a forced disposal, or if a custom
/// transformer ends early.
///
/// Only tasks with a non-nullable result fail with it. Others return null.
final class PipelineCancelled implements Exception {
  /// Creates a cancellation signal.
  const PipelineCancelled();
}
