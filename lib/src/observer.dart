import 'package:evidence/src/fact.dart';
import 'package:evidence/src/pipeline.dart';

/// The kind of Pureflow reactive primitive.
enum FlowKind {
  /// [MutableFact] - mutable reactive value holder.
  store,

  /// [DerivedFact] - derived reactive value.
  computed,

  /// [Pipeline] - async task executor.
  pipeline,
}

/// A global observer for monitoring Pureflow reactive primitives.
///
/// Set [Pureflow.observer] to an instance of [FlowObserver] to receive
/// callbacks when reactive values change, pipeline events occur, or
/// new observables are created.
///
/// All callbacks are optional. Only the callbacks you provide will be invoked.
///
/// **Important:** Observers must not modify reactive state. Doing so can
/// cause reentrant notifications and unpredictable behavior.
///
/// **Exception propagation:** Observer exceptions propagate to the caller
/// (e.g. the `value` setter, constructor, or `run()`). Handle failures inside
/// the observer itself.
///
/// ## Example
///
/// ```dart
/// Pureflow.observer = FlowObserver(
///   onObservableChanged: (label, kind, oldValue, newValue) {
///     print('[$kind] $label: $oldValue → $newValue');
///   },
///   onPipelineEvent: (pipelineLabel, eventLabel) {
///     print('[Pipeline] $pipelineLabel.$eventLabel');
///   },
///   onCreated: (label, kind) {
///     print('Created $kind: $label');
///   },
/// );
/// ```
class FlowObserver {
  /// Creates a `FlowObserver` with optional callbacks.
  const FlowObserver({
    this.onObservableChanged,
    this.onPipelineEvent,
    this.onCreated,
  });

  /// Called when a [MutableFact] or [DerivedFact] value changes.
  ///
  /// - `debugLabel`: The label of the observable (null if not set).
  /// - `kind`: Whether this is a [MutableFact] or [Computed].
  /// - `oldValue`: The previous value (null for first Computed evaluation).
  /// - `newValue`: The new value.
  final void Function(
    String? debugLabel,
    FlowKind kind,
    Object? oldValue,
    Object? newValue,
  )?
  onObservableChanged;

  /// Called when [Pipeline.run] is invoked.
  ///
  /// - `pipelineLabel`: The debugLabel of the pipeline (null if not set).
  /// - `eventLabel`: The optional debug label of the individual run.
  final void Function(
    String? pipelineLabel,
    String? eventLabel,
  )?
  onPipelineEvent;

  /// Called when a new [Fact] or [Pipeline] is created.
  ///
  /// - `debugLabel`: The label of the created object (null if not set).
  /// - `kind`: The type of object created.
  final void Function(
    String? debugLabel,
    FlowKind kind,
  )?
  onCreated;
}

/// Global entry point for Pureflow configuration.
///
/// Use [Pureflow.observer] to set a global observer for debugging
/// and monitoring reactive state changes.
///
/// ## Example
///
/// ```dart
/// Pureflow.observer = FlowObserver(
///   onObservableChanged: (label, kind, old, next) {
///     print('$label changed: $old → $next');
///   },
/// );
/// ```
final class Pureflow {
  Pureflow._();
  static final _instance = Pureflow._();
  FlowObserver? _observer;

  /// The global observer for all Pureflow reactive primitives.
  ///
  /// Set to a `FlowObserver` instance to receive callbacks.
  /// Set to `null` to disable observation (default).
  ///
  /// When `null`, all observer hooks are zero-cost (single null check).
  ///
  /// Set to `null` when observation is no longer needed to allow the observer
  /// (and any objects it captures in closures) to be garbage collected.
  static FlowObserver? get observer => _instance._observer;
  static set observer(FlowObserver? value) => _instance._observer = value;
}
