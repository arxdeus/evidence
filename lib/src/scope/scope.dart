import 'dart:async';
import 'dart:collection';

import 'package:evidence/src/base_subscription.dart';
import 'package:evidence/src/event.dart';
import 'package:evidence/src/inspector/diagnostics.dart';
import 'package:evidence/src/inspector/error_history.dart';
import 'package:evidence/src/inspector/snapshots.dart';
import 'package:evidence/src/inspector/trace.dart';
import 'package:evidence/src/pipeline/pipeline.dart';
import 'package:listen/listen.dart';
import 'package:meta/meta.dart';

part 'package:evidence/src/fact/composite_fact.dart';
part 'package:evidence/src/fact/derived_fact.dart';
part 'package:evidence/src/fact/fact.dart';
part 'package:evidence/src/fact/fact_listeners.dart';
part 'package:evidence/src/fact/input_tracking.dart';
part 'package:evidence/src/fact/mutable_fact.dart';
part 'package:evidence/src/fact/rule.dart';
part 'package:evidence/src/fact/scope_facts.dart';
part 'package:evidence/src/inspector/inspection.dart';
part 'package:evidence/src/scope/scope_disposal.dart';
part 'package:evidence/src/scope/scope_effects.dart';
part 'package:evidence/src/scope/scope_graph.dart';
part 'package:evidence/src/scope/scope_mixin.dart';
part 'package:evidence/src/scope/scope_reactions.dart';
part 'package:evidence/src/scope/scope_waits.dart';

/// Receives the errors of a scope tree: failed listeners, handlers, timers,
/// cleanups and live rules.
///
/// Without a reporter they become uncaught errors of the current zone. An error
/// never interrupts the write, event or disposal that led to it.
typedef ErrorReporter =
    void Function(
      Object error,
      StackTrace stackTrace, {
      Map<String, Object?>? meta,
    });

enum _ScopeState { active, inactive, disposed }

/// A lifetime boundary for reactive state, children and side effects.
///
/// A new root starts an isolated graph. Use [child] to share dependencies,
/// batching and diagnostics without sharing the lifetime of every resource.
final class Scope implements Describable {
  /// Creates an independent tree. No diagnostics are collected by default.
  Scope({
    this.label = 'root',
    this.description,
    Diagnostics diagnostics = const Diagnostics.disabled(),
    ErrorReporter? errorReporter,
  }) {
    if (diagnostics.isEnabled || errorReporter != null) {
      _storage = _ScopeGraph(diagnostics, errorReporter);
    }
  }

  Scope._child(Scope parent, this.label, this.description)
    : _parent = parent,
      _storage = _BranchStorage(parent._graph);

  /// A human-readable scope name for the inspector and tracing.
  @override
  final String label;

  /// A brief description of this effect scope's responsibilities.
  @override
  final String? description;

  late final _id = ScopeId();
  _ScopeStorage? _storage;
  Scope? _parent;
  _ScopeState _state = _ScopeState.active;
  _ScopeResources? _resources;

  // An empty root creates its graph on first use.
  _ScopeStorage get _ownStorage =>
      _storage ??= _ScopeGraph(const Diagnostics.disabled(), null);

  _ScopeGraph get _graph => _ownStorage.graph;

  bool get _diagnostics => _storage?.graph.diagnostics.isFull ?? false;
  _ScopeResources get _owned => _resources ??= _ScopeResources();

  /// The scope that created this one, or `null` for a root or once disposed.
  Scope? get parent => _parent;

  /// Whether this effect scope is active.
  bool get isActive => _state == _ScopeState.active;

  /// Whether the scope has been disposed.
  bool get isDisposed => _state == _ScopeState.disposed;

  /// Creates a child scope that is disposed along with this scope.
  Scope child({String? label, String? description}) {
    final childScope = Scope._child(
      this,
      label ?? '${this.label}.child',
      description,
    );
    if (isActive) {
      _owned.addChild(childScope);
    } else {
      childScope._markDisposed();
    }
    return childScope;
  }

  /// Ties an acquired resource to this scope and shows it in the inspector.
  ///
  /// This is the building block for custom operators:
  ///
  /// ```dart
  /// extension SocketScope on Scope {
  ///   void join(Room room) {
  ///     room.enter();
  ///     attach(
  ///       room.leave,
  ///       describe: () => ScopeBinding('join', label: room.name),
  ///     );
  ///   }
  /// }
  /// ```
  ///
  /// Disposal calls [release] synchronously, before the callbacks registered
  /// with [onDispose]. If the scope is already inactive, for example because
  /// acquiring the resource disposed it, [release] runs at once.
  ///
  /// [describe] runs on each inspection, and only with full diagnostics.
  void attach(
    void Function() release, {
    ScopeBinding Function()? describe,
  }) {
    if (!isActive) return _tryRelease(release, _reportDisposal);
    _owned.addAttachment(release);
    if (describe != null && _diagnostics) _owned.addBinding(describe);
  }

  /// Registers a callback to release a resource when the scope is disposed.
  void onDispose(FutureOr<void> Function() callback) {
    if (!isActive) {
      unawaited(Future<void>.sync(callback).catchError(_reportDisposal));
      return;
    }
    _owned.addDisposeCallback(callback);
  }

  /// Forwards an error to the reporter of this tree. Never throws.
  void report(
    Object error,
    StackTrace stackTrace, {
    Map<String, Object?>? meta,
  }) {
    final reporter = _graph.errorReporter;
    if (reporter == null) return _throwLater(error, stackTrace);
    try {
      reporter(error, stackTrace, meta: meta);
    } on Object catch (failure, stack) {
      _throwLater(failure, stack);
    }
  }

  /// Disposes this scope and all its descendants. Repeated and reentrant calls
  /// have no effect.
  ///
  /// Before returning, synchronously detaches from the parent, deactivates the
  /// tree, cancels timers, and removes listeners and composite fact proofs. The
  /// result completes once stream cancellations and cleanup callbacks have. It
  /// never fails: their errors go to the [ErrorReporter].
  FutureOr<void> dispose() {
    if (!isActive) return null;
    if (_resources?.disposeController case final disposeController?) {
      _resources?.disposeController = null;
      return _disposeWith(disposeController);
    }
    final parent = _parent;
    parent?._resources?.children?.remove(this);
    _parent = null;
    _state = _ScopeState.inactive;
    final pending = _resources?.release(_reportDisposal);
    _resources = null;
    _storage?.disposeFacts(_reportDisposal);
    _markDisposed();
    if (_diagnostics) _traceDisposal(parent?.label);
    return pending;
  }

  // The controller goes first, while its facts still work. It normally comes
  // back to dispose, but this scope must end now even if it does not.
  Future<void> _disposeWith(FutureOr<void> Function() disposeController) {
    final controller = Future<void>.sync(
      disposeController,
    ).catchError(_reportDisposal);
    return Future.wait<void>([controller, Future<void>.sync(dispose)]);
  }

  void _markDisposed() {
    _state = _ScopeState.disposed;
  }

  void _traceDisposal(String? parentLabel) {
    trace.record(
      scopeId: id,
      kind: TraceEntryKind.scopeDisposed,
      label: label,
      ownerLabel: parentLabel,
    );
  }

  void _reportDisposal(Object error, StackTrace stack) {
    report(error, stack, meta: {'scope': label, 'phase': 'dispose'});
  }

  /// Defers notifications in this tree until the outermost batch returns.
  /// Reads see pending writes. Exceptions do not roll back changes.
  @pragma('vm:prefer-inline')
  R batch<R>(R Function() action) => _graph.batch.run(action);

  static void _throwLater(Object error, StackTrace stack) =>
      scheduleMicrotask(() => Error.throwWithStackTrace(error, stack));

  void _requireActive() {
    if (!isActive) throw StateError('Inactive scope: $label');
  }

  void _checkOwner(Scope other) {
    if (!identical(_graph, other._graph)) {
      throw StateError('A scope and its bindings must share the same root');
    }
  }

  void _checkSource(ValueListenable<Object?> source) {
    if (source case Fact<Object?>(:final scope)) _checkOwner(scope);
  }
}

Describable? _describable(Object source) => switch (source) {
  final Describable described => described,
  _ => null,
};

/// Whether [source] is a failed rule, which reports its error by itself.
bool _isBroken(ValueListenable<Object?> source) => switch (source) {
  final Fact<Object?> fact => fact._failure != null,
  _ => false,
};
