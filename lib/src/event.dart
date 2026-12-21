import 'dart:async';

import 'package:evidence/src/describable.dart';
import 'package:evidence/src/diagnostics.dart';
import 'package:evidence/src/trace.dart';

/// A synchronous broadcast channel for one-off events of type [E].
///
/// Unlike a `Fact<T>`, the channel holds no current value. New listeners
/// receive no past events, and equal events are delivered separately.
final class EventChannel<E> implements EvidenceDescribable {
  /// Creates a channel with the diagnostic name [label].
  EventChannel({
    required this.label,
    this.description,
    this.redactFromTrace = false,
  });

  /// The channel name shown in traces.
  @override
  final String label;

  /// A brief description of the channel's purpose.
  @override
  final String? description;

  /// Whether to hide event payloads in the trace log.
  final bool redactFromTrace;

  final StreamController<E> _controller = StreamController<E>.broadcast(
    sync: true,
  );
  bool _isDisposed = false;

  /// The stream of incoming events.
  Stream<E> get stream => _controller.stream;

  /// Sends [event] to all active listeners.
  void emit(E event, {String? source}) {
    if (_isDisposed) return;
    if (Evidence.diagnostics.isFull && TraceLog.global.enabled) {
      _trace(event, source);
    }
    if (_controller.hasListener) {
      _controller.add(event);
    }
  }

  void _trace(E event, String? source) {
    TraceLog.global.record(
      kind: TraceEntryKind.eventEmitted,
      label: label,
      detail: event,
      ownerLabel: source,
      redacted: redactFromTrace,
    );
  }

  /// Closes the channel. Calling this again is safe.
  void dispose() {
    if (_isDisposed) return;
    _isDisposed = true;
    unawaited(_controller.close());
  }
}
