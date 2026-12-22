import 'dart:async';
import 'dart:collection';
import 'dart:developer' show log;

import 'package:evidence/src/common/bit_flags.dart';
import 'package:evidence/src/common/synchronous_future.dart';
import 'package:evidence/src/describable.dart';
import 'package:evidence/src/diagnostics.dart';
import 'package:evidence/src/inspector.dart';
import 'package:evidence/src/observer.dart';
import 'package:evidence/src/provenance.dart';
import 'package:evidence/src/trace.dart';
import 'package:listen/listen.dart';
import 'package:meta/meta.dart';

part 'package:evidence/src/composite_fact.dart';
part 'package:evidence/src/derived_fact.dart';
part 'package:evidence/src/runtime.dart';

part 'package:evidence/src/batch.dart';
part 'package:evidence/src/internal/state/globals.dart';
part 'package:evidence/src/internal/state/fact_metadata.dart';
part 'package:evidence/src/internal/state/listener_node.dart';
part 'package:evidence/src/internal/state/dependency_node.dart';
part 'package:evidence/src/internal/state/reactive_subscription.dart';
part 'package:evidence/src/internal/state/reactive_source.dart';
part 'package:evidence/src/implementation/state/mutable_fact.dart';
part 'package:evidence/src/implementation/state/computed.dart';

/// A read-only view of a value. Only [MutableFact] allows writes.
/// Reading [value] inside a rule automatically registers a dependency.
sealed class Fact<T> implements ValueListenable<T>, EvidenceDescribable {
  /// Creates a source with registration-order snapshots of its listeners.
  /// Only the final change of a batch is published. For pureflow's immediate,
  /// newest-first invalidation order, use [MutableFact] directly.
  static MutableFact<T> source<T>(
    T initial, {
    String label = 'source',
    String? description,
    bool Function(T, T)? equality,
    bool redactFromTrace = false,
  }) => _SourceFact<T>(
    initial,
    label: label,
    description: description,
    equality: equality,
    redactFromTrace: redactFromTrace,
  );

  /// Creates an optional source whose initial value is `null`.
  static MutableFact<T?> absent<T extends Object>({
    String label = 'absent',
    String? description,
    bool Function(T?, T?)? equality,
    bool redactFromTrace = false,
  }) => source<T?>(
    null,
    label: label,
    description: description,
    equality: equality,
    redactFromTrace: redactFromTrace,
  );

  /// Creates a lazy rule that tracks dependencies on each evaluation.
  static DerivedFact<T> derived<T>(
    T Function() compute, {
    String label = 'derived',
    String? description,
    bool Function(T, T)? equality,
    bool redactFromTrace = false,
  }) => DerivedFact<T>._plain(
    compute,
    label,
    description,
    redactFromTrace,
    equality,
  );

  /// Creates a rule with named checks and external [ValueListenable] inputs.
  ///
  /// Unlike [optional], this propagates [MissingFactSignal] when a required
  /// input is absent. Use [FactReader.watch] for nullable inputs instead.
  static DerivedFact<T> explained<T>(
    T Function(FactReader facts) compute, {
    String label = 'explained',
    String? description,
    bool Function(T, T)? equality,
    bool redactFromTrace = false,
  }) =>
      DerivedFact<T>._(compute, label, description, redactFromTrace, equality);

  /// Returns `null` if [FactReader.require] finds a missing input.
  /// All other errors propagate.
  static DerivedFact<T?> optional<T extends Object>(
    T? Function(FactReader facts) compute, {
    String label = 'optional',
    String? description,
    bool Function(T?, T?)? equality,
    bool redactFromTrace = false,
  }) => DerivedFact<T?>._(
    compute,
    label,
    description,
    redactFromTrace,
    equality,
    missing: () => null,
  );

  @override
  T get value;

  /// Whether the value is computed from other sources.
  bool get isDerived;

  /// Whether this fact combines independent grounds.
  bool get isComposite;

  /// A synchronous broadcast stream of changes, without replay.
  Stream<T> get stream;

  /// Subscribes to value changes without emitting the current value.
  StreamSubscription<T> listen(
    void Function(T event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  });

  /// Whether this fact accepts multiple independent subscriptions.
  bool get isBroadcast;

  /// Number of direct listeners and active dependent facts.
  int get listenerCount;

  /// Whether this node has listeners or dependents.
  bool get hasListeners;

  /// Keeps a derived rule active until disposal.
  void keepAlive();

  /// Whether the fact has released its subscriptions.
  bool get isDisposed;

  /// Releases listeners, dependencies, and diagnostic metadata.
  void dispose();

  @override
  String get label;

  @override
  String? get description;

  /// The optional label supplied to the flow observer.
  String? get debugLabel;

  /// Whether to hide the value from diagnostic traces.
  bool get redactFromTrace;

  /// Number of changes recorded by diagnostics.
  int get changeCount;

  /// Most recent change recorded by diagnostics.
  DateTime? get lastChangedAt;

  /// Metadata, created on demand when diagnostics are disabled.
  FactNode get node;

  /// Labels of the active grounds for a composite fact.
  List<String> get activeHolders;

  /// Combines active grounds or returns [empty] if none are active.
  static CompositeFact<T> compose<T>({
    required T empty,
    required T Function(Iterable<T> values) combine,
    String label = 'composite',
    String? description,
    bool Function(T, T)? equality,
    bool redactFromTrace = false,
  }) => CompositeFact<T>._(
    empty,
    combine,
    label,
    description,
    redactFromTrace,
    equality,
  );

  /// Creates a fact that is `true` while any ground contributes `true`.
  static CompositeFact<bool> any({
    String label = 'any',
    String? description,
    bool redactFromTrace = false,
  }) => compose<bool>(
    empty: false,
    combine: (values) => values.any((v) => v),
    label: label,
    description: description,
    redactFromTrace: redactFromTrace,
  );
}

// Concrete facts inherit Stream directly. The read-only interface keeps
// Fact.any(), which would otherwise conflict with Stream.any(predicate).
sealed class _FactSource<T> extends _ReactiveSource<T> implements Fact<T> {
  _FactSource._(
    String? label,
    String? description,
    bool redactFromTrace,
    this._equality, {
    String? debugLabel,
  }) : _metadata = _FactMetadata(label, description, debugLabel) {
    if (redactFromTrace) _status |= _redactedBit;
  }

  _FactMetadata _metadata;

  @override
  String get label => _metadata.label;
  @override
  String? get description => _metadata.description;
  @override
  String? get debugLabel => _metadata.debugLabel;

  @override
  Stream<T> get stream => this;
  @override
  bool get redactFromTrace => _status.hasFlag(_redactedBit);
  @override
  bool get isDerived => false;
  @override
  bool get isComposite => false;
  @override
  bool get isDisposed => _disposed;

  @override
  int get listenerCount {
    var count = _listenerCount;
    for (var edge = _dependencies; edge != null; edge = edge.next) {
      count++;
    }
    return count;
  }

  @override
  int get changeCount => _metadata.diagnostics?.changes ?? 0;
  @override
  DateTime? get lastChangedAt => _metadata.diagnostics?.lastChange;
  @override
  FactNode get node => (_metadata.diagnostics ?? _attachDiagnostics()).node;

  @override
  List<String> get activeHolders => const [];
  @override
  void keepAlive() {}

  late T _value;
  final bool Function(T, T)? _equality;
  int _revision = 0;

  @override
  bool get _live => hasListeners;
  bool get _initialized => true;
  bool get _register => !_status.hasFlag(_unregisteredBit);

  List<FactDependencyRef> get _inputRefs => const [];
  List<EvidenceCondition> get _conditions => const [];
  String? get _missingLabel => null;
  List<FactGroundMeta> get _grounds => const [];
  FlowKind get _kind => FlowKind.store;

  void _refresh() {}
  @override
  void _activate() {}
  @override
  void _deactivate() {}

  void _initDiagnostics() {
    if (Evidence.diagnostics.isEnabled) _attachDiagnostics();
    Pureflow.observer?.onCreated?.call(debugLabel, _kind);
  }

  _FactDiagnostics _attachDiagnostics() {
    final diagnostics = _FactDiagnostics(this);
    _metadata = _FactMetadata._(diagnostics);
    return diagnostics;
  }

  @pragma('vm:prefer-inline')
  bool _same(T a, T b) {
    final eq = _equality;
    return eq == null ? identical(a, b) || a == b : eq(a, b);
  }

  @pragma('vm:prefer-inline')
  void _trackRead(_DependentSource<Object?> targetView, [String? label]) {
    if (_reader?._explanation != null) _describeInput(targetView, label);
    _trackDependency(targetView);
  }

  void _describeInput(_DependentSource<Object?> target, String? label) {
    final edge = _trackingNode;
    if (edge != null && identical(edge.target, target) && edge.wasRead) return;
    _reader!._describe(_value, node, label);
  }

  /// Reuse an existing edge, including repeated reads in the same evaluation.
  @pragma('vm:prefer-inline')
  void _trackDependency(_DependentSource<Object?> targetView) {
    final node = _trackingNode;

    if (node != null && identical(node.target, targetView)) {
      node.revision = _revision;
      return;
    }

    _linkDependency(targetView, node);
  }

  @pragma('vm:never-inline')
  void _linkDependency(
    _DependentSource<Object?> targetView,
    _DependencyNode? oldNode,
  ) {
    final node = _DependencyNode(
      source: this,
      target: targetView,
      revision: _revision,
      rollback: oldNode,
    );
    targetView._appendInput(node);
    _trackingNode = node;

    // Detached rules remember their inputs without subscribing to them.
    if (targetView._live) _addDependencyNode(node);
  }

  @pragma('vm:never-inline')
  void _record(Object? oldValue, T newValue, {bool first = false}) {
    if (!first && (_live || !isDerived)) {
      _metadata.diagnostics?.record(this, oldValue, newValue);
    }
    Pureflow.observer?.onObservableChanged?.call(
      debugLabel,
      _kind,
      oldValue,
      newValue,
    );
  }

  // Use the source itself as the queue entry. Remember the first old value
  // so a batch that returns to the original value emits nothing.
  @pragma('vm:prefer-inline')
  void _deferToBatch(T previous) {
    final list = _listenerList!;
    if (list.pendingRevision != null) return;
    list.pendingRevision = _revision;
    list.before = previous;
    if (_status.hasFlag(_inBatchBit)) return;
    _status |= _inBatchBit;
    _queueSnapshot(this);
  }

  @pragma('vm:prefer-inline')
  void _enqueue() {
    if (_status.hasFlag(_inBatchBit)) return;
    _status |= _inBatchBit;
    _enqueueSource(this);
  }

  void _deliverSnapshot() {
    final list = _listenerList;
    if (list == null) return;
    final revision = list.pendingRevision;
    if (revision == null) return;
    final before = list.before;
    list.cancelPublication();
    if (revision != _revision) {
      if (before case final T initial when _same(initial, _value)) return;
    }
    _notifySubscribers();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _cancelPublication();
    final diagnostics = _metadata.diagnostics;
    if (diagnostics != null) {
      EvidenceRegistry.instance.unregisterNode(diagnostics.node.id);
      diagnostics.node.dispose();
    }
    super.dispose();
  }
}
