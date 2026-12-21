import 'dart:collection';
import 'dart:developer' show log;

import 'package:listen/listen.dart';

import 'package:evidence/src/describable.dart';
import 'package:evidence/src/diagnostics.dart';
import 'package:evidence/src/inspector.dart';
import 'package:evidence/src/provenance.dart';
import 'package:evidence/src/trace.dart';

part 'package:evidence/src/composite_fact.dart';
part 'package:evidence/src/derived_fact.dart';
part 'package:evidence/src/runtime.dart';

// One word per fact, including the rule-only flags. Dirty and queued are
// independent: a read inside a batch can refresh a still-queued rule.
extension type const _FactState(int value) {
  static const disposed = 1 << 0;
  static const redacted = 1 << 1;
  static const unregistered = 1 << 2;
  static const dirty = 1 << 3;
  static const force = 1 << 4;
  static const evaluating = 1 << 5;
  static const queued = 1 << 6;
  static const keepAlive = 1 << 7;

  bool has(int flags) => value & flags == flags;
  _FactState withFlags(int flags) => _FactState(value | flags);
  _FactState without(int flags) => _FactState(value & ~flags);
}

/// A read-only view of a value. Only [MutableFact] allows writes.
/// Reading [value] inside a rule automatically registers a dependency.
sealed class Fact<T> implements ValueListenable<T>, EvidenceDescribable {
  Fact._(this.label, this.description, bool redactFromTrace, this._equality)
    : _state = _FactState(redactFromTrace ? _FactState.redacted : 0);

  /// Creates a mutable source without wrapping a separate store.
  static MutableFact<T> source<T>(
    T initial, {
    String label = 'source',
    String? description,
    bool Function(T, T)? equality,
    bool redactFromTrace = false,
  }) => MutableFact<T>(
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
  }) => explained<T>(
    (_) => compute(),
    label: label,
    description: description,
    equality: equality,
    redactFromTrace: redactFromTrace,
  );

  /// Creates a rule with named checks and external [ValueListenable] inputs.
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

  @override
  final String label;
  @override
  final String? description;

  /// Whether to omit the value from traces and explanations.
  bool get redactFromTrace => _state.has(_FactState.redacted);
  final bool Function(T, T)? _equality;
  late T _value;
  int _revision = 0;
  _FactState _state;
  bool get _disposed => _state.has(_FactState.disposed);
  List<void Function()>? _listeners;
  Set<_Rule<Object?>>? _dependents;
  _Publication<T>? _pending;
  _FactDetails? _details;

  /// Whether the value is computed from other sources.
  bool get isDerived => false;

  /// Whether this fact combines independent grounds.
  bool get isComposite => false;

  /// Whether the fact has released its subscriptions.
  bool get isDisposed => _disposed;

  /// The number of direct listeners and active dependent facts.
  int get listenerCount =>
      (_listeners?.length ?? 0) + (_dependents?.length ?? 0);

  /// Whether this node has any listeners or active dependents.
  bool get hasListeners => _listeners != null || _dependents != null;

  /// The number of changes recorded while diagnostics were enabled.
  int get changeCount => _details?.changes ?? 0;

  /// The time of the last change recorded while diagnostics were enabled.
  DateTime? get lastChangedAt => _details?.lastChange;

  /// Node metadata. With diagnostics off, this is created only on request.
  FactNode get node => (_details ??= _FactDetails(this)).node;

  bool get _live => hasListeners;
  bool get _initialized => true;
  bool get _register => !_state.has(_FactState.unregistered);
  List<FactDependencyRef> get _dependencies => const [];
  List<EvidenceCondition> get _conditions => const [];
  String? get _missingLabel => null;
  List<FactGroundMeta> get _grounds => const [];

  /// Labels of the active grounds for a composite fact.
  List<String> get activeHolders => const [];

  void _initDiagnostics() {
    if (Evidence.diagnostics.isEnabled) _details = _FactDetails(this);
  }

  @override
  T get value {
    _refresh();
    _reader?._track(this);
    return _value;
  }

  void _refresh() {}
  void _activate() {}
  void _deactivate() {}

  /// Keeps the derived rule active until [dispose].
  void keepAlive() {}

  @override
  void addListener(void Function() listener) {
    if (_disposed) return;
    if (!_live) _activate();
    (_listeners ??= []).add(listener);
  }

  @override
  void removeListener(void Function() listener) {
    final listeners = _listeners;
    if (listeners == null || !listeners.remove(listener)) return;
    if (listeners.isEmpty) {
      _listeners = null;
      _pending = null;
      if (!_live) _deactivate();
    }
  }

  void _attach(_Rule<Object?> dependent) {
    if (_disposed) return;
    if (!_live) _activate();
    (_dependents ??= Set.identity()).add(dependent);
  }

  void _detach(_Rule<Object?> dependent) {
    final dependents = _dependents;
    if (dependents == null || !dependents.remove(dependent)) return;
    if (dependents.isEmpty) {
      _dependents = null;
      if (!_live) _deactivate();
    }
  }

  bool _same(T a, T b) => _equality?.call(a, b) ?? (identical(a, b) || a == b);

  void _accept(T next) {
    final previous = _value;
    if (_same(previous, next)) return;
    _value = next;
    _revision++;
    if (_live || !isDerived) _details?.record(this, previous, next);
    if (_listeners != null && _pending == null) {
      final publication = _pending = _Publication(this, previous);
      _publications.addLast(publication);
    }
    final targets = _dependents;
    if (targets != null) {
      for (final target in targets) {
        target._invalidate();
      }
    }
  }

  void _notify() {
    final listeners = _listeners;
    if (listeners == null) return;
    if (listeners.length == 1) return listeners.first();
    for (final listener in List.of(listeners)) {
      if (_disposed) break;
      listener();
    }
  }

  /// Releases resources. Calling this again is safe.
  void dispose() {
    if (_disposed) return;
    _state = _state.withFlags(_FactState.disposed);
    _listeners = null;
    _pending = null;
    _dependents = null;
    final metadata = _details;
    if (metadata != null) {
      EvidenceRegistry.instance.unregisterNode(metadata.node.id);
      metadata.node.dispose();
    }
  }
}

/// A mutable source that can be exposed as a [Fact] or [ValueListenable].
final class MutableFact<T> extends Fact<T> {
  /// Creates a source without counting its initial value as a change.
  MutableFact(
    T initial, {
    String label = 'source',
    String? description,
    bool redactFromTrace = false,
    bool Function(T, T)? equality,
  }) : super._(label, description, redactFromTrace, equality) {
    _value = initial;
    _initDiagnostics();
  }

  /// Sets the value and defers notification until the outermost [batch] ends.
  set value(T next) {
    if (_disposed) return;
    _checkWrite();
    // With no dependent rules, there is nothing to reconcile. Reentrant
    // writes from a listener still go through the shared queue.
    if (_dependents == null && _depth == 0 && !_flushing && _details == null) {
      if (_same(_value, next)) return;
      _value = next;
      _revision++;
      if (_listeners != null) {
        _flushing = true;
        try {
          _notify();
        } finally {
          _flushing = false;
          _flush();
        }
      }
      return;
    }
    _accept(next);
    _flush();
  }

  /// Updates the source based on its current value.
  void update(T Function(T current) transform) {
    if (!_disposed) value = transform(_value);
  }
}
