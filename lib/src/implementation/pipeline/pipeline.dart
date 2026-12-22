import 'dart:async';

import 'package:evidence/src/internal/pipeline/task_stream.dart';
import 'package:evidence/src/observer.dart';
import 'package:evidence/src/pipeline.dart';

export 'package:evidence/src/implementation/pipeline/pipeline_event_context.dart'
    show PipelineEventContext;

/// Processes tasks through a single event stream and its transformer.
class PipelineImpl implements Pipeline {
  PipelineImpl({
    required EventTransformer<Object?, Object?> transformer,
    this.debugLabel,
  }) : _taskStream = TaskStream(transformer: transformer) {
    final observer = Pureflow.observer;
    observer?.onCreated?.call(debugLabel, FlowKind.pipeline);
  }

  final TaskStream _taskStream;

  @override
  final String? debugLabel;

  /// Runs a task through the pipeline event bus.
  /// The task receives a PipelineEventContext object that provides access
  /// to the `isActive` getter.
  @override
  @pragma('vm:prefer-inline')
  Future<R> run<R>(
    Future<R> Function(PipelineEventContext context) task, {
    String? debugLabel,
  }) {
    final observer = Pureflow.observer;
    observer?.onPipelineEvent?.call(this.debugLabel, debugLabel);

    final completer = Completer<R>.sync();
    final event = PipelineEventContext(
      task: task,
      acceptsNull: _acceptsNull<R>(),
      completer: completer,
      taskStream: _taskStream,
    );
    _taskStream.add(event);
    return completer.future;
  }

  static bool _acceptsNull<R>() => switch (null) {
    R _ => true,
    _ => false,
  };

  /// Disposes the pipeline.
  ///
  /// If [force] is `true`, all events become inactive immediately.
  /// If [force] is `false`, new events are prevented and the method waits
  /// for all active events to complete.
  @override
  @pragma('vm:prefer-inline')
  Future<void> dispose({bool force = false}) =>
      _taskStream.dispose(force: force);
}
