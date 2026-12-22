import 'package:evidence/src/inspector.dart';
import 'package:evidence/src/observer.dart';
import 'package:evidence/src/provenance.dart';
import 'package:evidence/src/trace.dart';

/// Diagnostic settings for a new graph.
final class Diagnostics {
  /// Skips registration of facts, bindings, and events.
  const Diagnostics.disabled()
    : isEnabled = false,
      isFull = false,
      historyLimit = 0,
      traceCapacity = 0;

  /// Retains only safe state transitions for error reports.
  const Diagnostics.errors({this.historyLimit = 200})
    : isEnabled = true,
      isFull = false,
      traceCapacity = 0;

  /// Enables the inspector, explanations, and a bounded trace log.
  const Diagnostics.full({this.traceCapacity = 500, this.historyLimit = 200})
    : isEnabled = true,
      isFull = true;

  /// Whether to record node state for error reports.
  final bool isEnabled;

  /// Whether detailed diagnostics are enabled.
  final bool isFull;

  /// The maximum number of transitions in an error report.
  final int historyLimit;

  /// The maximum number of events in the inspector trace log.
  final int traceCapacity;
}

/// Graph settings for the current isolate.
final class Evidence {
  Evidence._();

  static final _current = Evidence._();
  Diagnostics _diagnostics = const Diagnostics.disabled();

  /// The current mode. Diagnostics are disabled by default.
  static Diagnostics get diagnostics => _current._diagnostics;

  /// The shared observer for facts and pipelines, independent of tracing.
  static FlowObserver? get observer => Pureflow.observer;
  static set observer(FlowObserver? value) => Pureflow.observer = value;

  /// Call this before building the graph. Reconfiguring clears the registry
  /// and history without registering existing nodes again.
  static void configure({required Diagnostics diagnostics}) {
    RangeError.checkNotNegative(diagnostics.historyLimit, 'historyLimit');
    RangeError.checkNotNegative(diagnostics.traceCapacity, 'traceCapacity');
    _current._diagnostics = diagnostics;
    EvidenceRegistry.instance.resetDiagnostics();
    FactNode.resetAttachments();
    TraceLog.global
      ..clear()
      ..enabled = diagnostics.isFull;
  }
}

/// Summarizes a value without traversing collections.
/// Returns `<unavailable>` if `toString` throws.
String describeValue(Object? value) {
  try {
    final text = switch (value) {
      List<Object?> items => 'List(length: ${items.length})',
      Set<Object?> items => 'Set(length: ${items.length})',
      Map<Object?, Object?> items => 'Map(length: ${items.length})',
      Iterable<Object?>() => 'Iterable',
      String text => text,
      _ => '$value',
    };
    if (text.length <= 256) return text;
    final last = text.codeUnitAt(254);
    final end = last >= 0xd800 && last <= 0xdbff ? 254 : 255;
    return '${text.substring(0, end)}…';
  } on Object {
    return '<unavailable>';
  }
}
