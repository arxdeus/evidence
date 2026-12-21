import 'dart:async';

import 'package:evidence/src/describable.dart';
import 'package:evidence/src/diagnostics.dart';
import 'package:evidence/src/event.dart';
import 'package:evidence/src/fact.dart';
import 'package:evidence/src/inspector.dart';
import 'package:evidence/src/provenance.dart';
import 'package:evidence/src/trace.dart';
import 'package:listen/listen.dart';

/// The kind of reactive binding registered in a [Scope].
enum EvidenceScopeBindingKind {
  /// `effectWhile`.
  effectWhile('effectWhile', isConditionalReaction: true),

  /// `effectWhilePresent`.
  effectWhilePresent('effectWhilePresent', isConditionalReaction: true),

  /// `listenWhile`.
  listenWhile('listenWhile', isConditionalReaction: true),

  /// `listenWhilePresent`.
  listenWhilePresent('listenWhilePresent', isConditionalReaction: true),

  /// `listenValueWhile`.
  listenValueWhile('listenValueWhile', isConditionalReaction: true),

  /// `periodicWhile`.
  periodicWhile('periodicWhile', isConditionalReaction: true),

  /// `delayWhile`.
  delayWhile('delayWhile', isConditionalReaction: true),

  /// `delayWhilePresent`.
  delayWhilePresent('delayWhilePresent', isConditionalReaction: true),

  /// `onChange`.
  onChange('onChange', isConditionalReaction: false),

  /// `on` (an `EventChannel` subscription).
  onEvent('on', isConditionalReaction: false),

  /// `prove` (a static proof for a composite fact).
  prove('prove', isConditionalReaction: false),

  /// `derive` (a reactive rule for a composite fact).
  derive('derive', isConditionalReaction: false),

  /// `bind` (publishing stream values to a `Fact`).
  bind('bind', isConditionalReaction: false),

  /// `listen` (a `Stream` subscription).
  listen('listen', isConditionalReaction: false),

  /// `listenValue` (a `ValueListenable` subscription).
  listenValue('listenValue', isConditionalReaction: false),

  /// `periodic` (a periodic timer).
  periodic('periodic', isConditionalReaction: false),

  /// `delay` (a one-shot timer).
  delay('delay', isConditionalReaction: false);

  const EvidenceScopeBindingKind(
    this.shortName, {
    required this.isConditionalReaction,
  });

  /// The operator's short name.
  final String shortName;

  /// Whether this binding represents a conditional `*While*` reaction.
  final bool isConditionalReaction;
}

/// An immutable snapshot of a single binding in a [Scope] for the inspector.
final class EvidenceScopeBindingSnapshot implements EvidenceDescribable {
  /// Creates a binding snapshot.
  const EvidenceScopeBindingSnapshot({
    required this.kind,
    required this.label,
    required this.isActive,
    this.description,
    this.sourceLabel,
    this.sourceNodeId,
    this.targetLabel,
    this.targetNodeId,
    this.detail,
  });

  /// The kind of binding.
  final EvidenceScopeBindingKind kind;

  /// A human-readable name for the reaction, subscription, or proof.
  @override
  final String label;

  /// A brief description of the binding or the associated fact.
  @override
  final String? description;

  /// The name of the source (a fact, `EventChannel`, or `ValueListenable`).
  final String? sourceLabel;

  /// The source's `FactNode` ID if the source is a `Fact`.
  final int? sourceNodeId;

  /// The name of the target fact (`prove`/`derive`/`bind`).
  final String? targetLabel;

  /// The target's `FactNode` ID if the target is a `Fact`.
  final int? targetNodeId;

  /// Whether the binding is currently active.
  final bool isActive;

  /// A brief description of the current value or status.
  final String? detail;
}

/// An internal record of a live binding in a [Scope].
final class EvidenceScopeBindingEntry {
  /// Creates a binding record.
  const EvidenceScopeBindingEntry({
    required this.kind,
    required this.label,
    required this.readActive,
    this.description,
    this.sourceLabel,
    this.sourceNodeId,
    this.targetLabel,
    this.targetNodeId,
    this.readDetail,
  });

  /// The kind of binding.
  final EvidenceScopeBindingKind kind;

  /// The binding's name.
  final String label;

  /// A brief description of the binding or the associated fact.
  final String? description;

  /// The source's name.
  final String? sourceLabel;

  /// The source node ID.
  final int? sourceNodeId;

  /// The target's name.
  final String? targetLabel;

  /// The target node ID.
  final int? targetNodeId;

  /// A function that checks whether the binding is active.
  final bool Function() readActive;

  /// An optional function that reads the binding's details.
  final String? Function()? readDetail;

  /// Builds an immutable snapshot for the inspector.
  EvidenceScopeBindingSnapshot toSnapshot() => EvidenceScopeBindingSnapshot(
    kind: kind,
    label: label,
    description: description,
    sourceLabel: sourceLabel,
    sourceNodeId: sourceNodeId,
    targetLabel: targetLabel,
    targetNodeId: targetNodeId,
    isActive: readActive(),
    detail: readDetail?.call(),
  );
}

/// A callback that forwards unexpected Evidence errors to the logger.
typedef EvidenceErrorReporter =
    void Function(
      Object error,
      StackTrace stackTrace, {
      Map<String, Object?>? meta,
    });

enum _ScopeState { active, inactive, disposed }

/// Owns side effects (subscriptions, timers, reactions, and proofs) and serves
/// as a node in the lifetime tree.
///
/// Pure computations (`Fact.derived` / `Fact.optional`) do not need a scope.
class Scope implements EvidenceDescribable {
  /// Creates a root effect scope.
  Scope({
    required this.label,
    this.description,
    EvidenceErrorReporter? errorReporter,
  }) : id = _nextScopeId++,
       _parent = null,
       _errorReporter = errorReporter {
    _owner = this;
    if (_diagnostics) {
      EvidenceRegistry.instance.registerScope(id, this);
    }
  }

  /// Creates a delegating effect scope for [owner]. `ScopeMixin` uses it so the
  /// parent owns the coordinator itself and calls its [dispose] override.
  Scope.delegate({
    required this.label,
    required Scope owner,
    this.description,
    EvidenceErrorReporter? errorReporter,
  }) : id = _nextScopeId++,
       _parent = null,
       _errorReporter = errorReporter {
    _owner = owner;
    if (_diagnostics) {
      EvidenceRegistry.instance.registerScope(id, owner);
    }
  }

  Scope._child({
    required this.label,
    required Scope parent,
    this.description,
    EvidenceErrorReporter? errorReporter,
  }) : id = _nextScopeId++,
       _parent = parent,
       _errorReporter = errorReporter {
    _owner = this;
    if (_diagnostics) {
      EvidenceRegistry.instance.registerScope(id, this);
    }
  }

  /// The default global handler for unexpected errors.
  static EvidenceErrorReporter? defaultErrorReporter;

  static int _nextScopeId = 1;

  /// The scope's unique ID.
  final int id;

  /// A human-readable scope name for the inspector and tracing.
  @override
  final String label;

  /// A brief description of this effect scope's responsibilities.
  @override
  final String? description;

  late final Scope _owner;
  Scope? _parent;
  final EvidenceErrorReporter? _errorReporter;

  List<Scope>? _children;
  List<StreamSubscription<Object?>>? _subscriptions;
  Map<Object, void Function()>? _waits;
  List<Timer>? _timers;
  List<void Function()>? _listenableCleanups;
  List<FutureOr<void> Function()>? _disposeCallbacks;
  final bool _diagnostics = Evidence.diagnostics.isFull;
  List<EvidenceScopeBindingEntry>? _bindings;

  bool get _traceEnabled => _diagnostics && TraceLog.global.enabled;

  _ScopeState _state = _ScopeState.active;
  bool get _isDisposed => _state == _ScopeState.disposed;

  /// The parent scope, if this scope is attached to the tree.
  Scope? get parent => _parent;

  /// Whether this effect scope is active.
  bool get isActive => _state == _ScopeState.active;

  /// Whether the scope has been disposed.
  bool get isDisposed => _isDisposed;

  /// The active child scopes.
  List<Scope> get children =>
      List<Scope>.unmodifiable(_children ?? const <Scope>[]);

  /// The number of active stream subscriptions.
  int get subscriptionCount => _subscriptions?.length ?? 0;

  /// The number of active timers.
  int get timerCount => _timers?.where((timer) => timer.isActive).length ?? 0;

  /// The number of active `ValueListenable` listeners and composite fact
  /// proofs.
  int get listenableBindingCount => _listenableCleanups?.length ?? 0;

  /// The number of registered cleanup callbacks.
  int get disposeCallbackCount => _disposeCallbacks?.length ?? 0;

  /// An immutable snapshot of all active bindings in this scope.
  List<EvidenceScopeBindingSnapshot> get bindings {
    final entries = _bindings;
    if (entries == null) return const [];
    _pruneInactiveTimerBindings();
    return List<EvidenceScopeBindingSnapshot>.unmodifiable(
      <EvidenceScopeBindingSnapshot>[
        for (final entry in entries) entry.toSnapshot(),
      ],
    );
  }

  void _pruneInactiveTimerBindings() {
    _bindings?.removeWhere(
      (entry) =>
          (entry.kind == EvidenceScopeBindingKind.periodic ||
              entry.kind == EvidenceScopeBindingKind.delay) &&
          !entry.readActive(),
    );
  }

  /// Attaches [child] to this scope and returns [child].
  ///
  /// If the parent has already been disposed, [child] is disposed immediately.
  T own<T extends Scope>(T child) {
    if (!isActive) {
      unawaited(Future<void>.sync(child.dispose));
      return child;
    }
    if (child.isDisposed) {
      return child;
    }
    child.attachToParent(_owner);
    return child;
  }

  /// Attaches this scope to [parent], checking for cycles.
  void attachToParent(Scope parent) {
    if (_isDisposed) return;
    if (identical(_parent, parent)) return;
    for (Scope? cursor = parent; cursor != null; cursor = cursor.parent) {
      if (cursor.id == id) {
        throw StateError('Cyclic Scope parentage detected for "$label"');
      }
    }
    if (!parent.isActive) {
      unawaited(Future<void>.sync(_owner.dispose));
      return;
    }
    _parent?.removeChild(_owner);
    _parent = parent;
    parent.addChild(_owner);
  }

  /// Detaches this scope from its current parent.
  void detachFromParent() {
    final existingParent = _parent;
    _parent = null;
    existingParent?.removeChild(_owner);
  }

  /// Adds [child] to the list of child scopes unless already present.
  void addChild(Scope child) {
    if (!isActive) return;
    final children = _children ??= [];
    if (!children.any(
      (item) => identical(item, child) || item.id == child.id,
    )) {
      children.add(child);
    }
  }

  /// Removes [child] from the list of child scopes.
  void removeChild(Scope child) {
    _children?.removeWhere(
      (item) => identical(item, child) || item.id == child.id,
    );
  }

  /// Creates a child scope that is disposed along with this scope.
  Scope child({String? label, String? description}) {
    final childScope = Scope._child(
      label: label ?? '${this.label}.child',
      description: description,
      parent: _owner,
      errorReporter: _errorReporter,
    );
    if (!isActive) {
      childScope._deactivateAndCleanSync();
      childScope._state = _ScopeState.disposed;
      if (_diagnostics) {
        EvidenceRegistry.instance.unregisterScope(childScope.id);
      }
      return childScope;
    }
    (_children ??= []).add(childScope);
    return childScope;
  }

  /// Calls [enter] when [condition] becomes `true` and [exit] when it becomes
  /// `false` or the scope is disposed.
  ///
  /// If [condition] is already `true` at registration, [enter] runs
  /// immediately.
  void effectWhile(
    ValueListenable<bool> condition, {
    void Function()? enter,
    void Function()? exit,
    String? label,
  }) {
    if (!isActive) return;
    final reactionLabel = label ?? '${this.label}.effectWhile';
    var active = false;

    void exitCurrent() {
      if (!active) return;
      active = false;
      if (_traceEnabled) {
        TraceLog.global.record(
          kind: TraceEntryKind.reactionExited,
          label: reactionLabel,
          ownerLabel: this.label,
        );
      }
      if (exit == null) return;
      try {
        exit();
      } on Object catch (error, stackTrace) {
        report(
          error,
          stackTrace,
          meta: <String, Object?>{'reaction': reactionLabel, 'phase': 'exit'},
        );
      }
    }

    void apply() {
      if (!isActive) return;
      if (!condition.value) {
        exitCurrent();
        return;
      }
      if (active) return;
      active = true;
      if (_traceEnabled) {
        TraceLog.global.record(
          kind: TraceEntryKind.reactionEntered,
          label: reactionLabel,
          ownerLabel: this.label,
        );
      }
      if (enter == null) return;
      try {
        enter();
      } on Object catch (error, stackTrace) {
        report(
          error,
          stackTrace,
          meta: <String, Object?>{'reaction': reactionLabel, 'phase': 'enter'},
        );
      }
    }

    condition.addListener(apply);
    if (_diagnostics) {
      final conditionNode = FactNode.of(condition);
      (_bindings ??= []).add(
        EvidenceScopeBindingEntry(
          kind: EvidenceScopeBindingKind.effectWhile,
          label: reactionLabel,
          description: conditionNode?.description,
          sourceLabel: conditionNode?.label,
          sourceNodeId: conditionNode?.id,
          readActive: () => active,
          readDetail: () => conditionNode?.valueDescription,
        ),
      );
    }
    (_listenableCleanups ??= []).add(() {
      condition.removeListener(apply);
      exitCurrent();
    });
    apply();
  }

  /// Calls [enter] for each non-`null` value of [source] and [exit] when the
  /// value disappears or changes, or when the scope is disposed.
  ///
  /// If a value is already present at registration, [enter] runs immediately.
  void effectWhilePresent<T extends Object>(
    ValueListenable<T?> source, {
    void Function(T value)? enter,
    void Function(T value)? exit,
    String? label,
  }) {
    if (!isActive) return;
    final reactionLabel = label ?? '${this.label}.effectWhilePresent';
    final sourceNode = !_diagnostics ? null : FactNode.of(source);
    T? activeValue;
    var hasActive = false;

    void exitCurrent() {
      if (!hasActive) return;
      final previous = activeValue;
      activeValue = null;
      hasActive = false;
      if (_traceEnabled) {
        TraceLog.global.record(
          kind: TraceEntryKind.reactionExited,
          label: reactionLabel,
          ownerLabel: this.label,
        );
      }
      if (exit == null || previous == null) return;
      try {
        exit(previous);
      } on Object catch (error, stackTrace) {
        report(
          error,
          stackTrace,
          meta: <String, Object?>{'reaction': reactionLabel, 'phase': 'exit'},
        );
      }
    }

    void apply() {
      if (!isActive) return;
      final next = source.value;
      if (next == null) {
        exitCurrent();
        return;
      }
      if (hasActive && activeValue == next) return;
      exitCurrent();
      activeValue = next;
      hasActive = true;
      if (_traceEnabled) {
        TraceLog.global.record(
          kind: TraceEntryKind.reactionEntered,
          label: reactionLabel,
          detail: next,
          ownerLabel: this.label,
          redacted: sourceNode?.redactFromTrace ?? false,
        );
      }
      if (enter == null) return;
      try {
        enter(next);
      } on Object catch (error, stackTrace) {
        report(
          error,
          stackTrace,
          meta: <String, Object?>{'reaction': reactionLabel, 'phase': 'enter'},
        );
      }
    }

    source.addListener(apply);
    if (_diagnostics) {
      (_bindings ??= []).add(
        EvidenceScopeBindingEntry(
          kind: EvidenceScopeBindingKind.effectWhilePresent,
          label: reactionLabel,
          description: sourceNode?.description,
          sourceLabel: sourceNode?.label,
          sourceNodeId: sourceNode?.id,
          readActive: () => hasActive,
          readDetail: () => sourceNode?.valueDescription,
        ),
      );
    }
    (_listenableCleanups ??= []).add(() {
      source.removeListener(apply);
      exitCurrent();
    });
    apply();
  }

  /// Subscribes to the stream returned by [stream] while [condition] is `true`.
  ///
  /// Cancels the subscription synchronously when the condition becomes `false`
  /// or the scope is disposed.
  void listenWhile<S>(
    ValueListenable<bool> condition,
    Stream<S> Function() stream,
    void Function(S data) onData, {
    void Function(Object error, StackTrace stackTrace)? onError,
    void Function()? onDone,
    String? label,
  }) {
    if (!isActive) return;
    final reactionLabel = label ?? '${this.label}.listenWhile';
    var active = false;
    StreamSubscription<S>? subscription;

    void cancelSubscription() {
      final current = subscription;
      if (current == null) return;
      subscription = null;
      _subscriptions?.remove(current);
      unawaited(current.cancel());
    }

    void exitCurrent() {
      if (!active) return;
      active = false;
      cancelSubscription();
      if (_traceEnabled) {
        TraceLog.global.record(
          kind: TraceEntryKind.reactionExited,
          label: reactionLabel,
          ownerLabel: this.label,
        );
      }
    }

    void apply() {
      if (!isActive) return;
      if (!condition.value) {
        exitCurrent();
        return;
      }
      if (active) return;
      active = true;
      if (_traceEnabled) {
        TraceLog.global.record(
          kind: TraceEntryKind.reactionEntered,
          label: reactionLabel,
          ownerLabel: this.label,
        );
      }
      final Stream<S> source;
      try {
        source = stream();
      } on Object catch (error, stackTrace) {
        report(
          error,
          stackTrace,
          meta: <String, Object?>{'subscription': reactionLabel},
        );
        return;
      }
      if (!isActive || !active) return;
      StreamSubscription<S>? created;
      var isDone = false;
      created = source.listen(
        (data) {
          if (!isActive || !active || !identical(subscription, created)) {
            return;
          }
          onData(data);
        },
        onError: (Object error, StackTrace stackTrace) {
          if (!isActive || !active || !identical(subscription, created)) {
            return;
          }
          if (onError != null) {
            onError(error, stackTrace);
            return;
          }
          report(
            error,
            stackTrace,
            meta: <String, Object?>{'subscription': reactionLabel},
          );
        },
        onDone: () {
          isDone = true;
          if (created != null) {
            _subscriptions?.remove(created);
          }
          if (identical(subscription, created)) {
            subscription = null;
          }
          if (!isActive || !active) return;
          onDone?.call();
        },
      );
      if (!isActive || !active) {
        unawaited(created.cancel());
      } else if (!isDone) {
        subscription = created;
        (_subscriptions ??= []).add(created);
      }
    }

    condition.addListener(apply);
    if (_diagnostics) {
      final conditionNode = FactNode.of(condition);
      (_bindings ??= []).add(
        EvidenceScopeBindingEntry(
          kind: EvidenceScopeBindingKind.listenWhile,
          label: reactionLabel,
          description: conditionNode?.description,
          sourceLabel: conditionNode?.label,
          sourceNodeId: conditionNode?.id,
          readActive: () => active,
          readDetail: () => conditionNode?.valueDescription,
        ),
      );
    }
    (_listenableCleanups ??= []).add(() {
      condition.removeListener(apply);
      exitCurrent();
    });
    apply();
  }

  /// Subscribes to the stream returned by [stream] for each non-`null` value of
  /// [source]. Cancels the subscription when the value changes or disappears,
  /// or when the scope is disposed.
  void listenWhilePresent<T extends Object, S>(
    ValueListenable<T?> source,
    Stream<S> Function(T value) stream,
    void Function(T value, S data) onData, {
    void Function(Object error, StackTrace stackTrace)? onError,
    void Function()? onDone,
    String? label,
  }) {
    if (!isActive) return;
    final reactionLabel = label ?? '${this.label}.listenWhilePresent';
    final sourceNode = !_diagnostics ? null : FactNode.of(source);
    T? activeValue;
    var hasActive = false;
    StreamSubscription<S>? subscription;

    void cancelSubscription() {
      final current = subscription;
      if (current == null) return;
      subscription = null;
      _subscriptions?.remove(current);
      unawaited(current.cancel());
    }

    void exitCurrent() {
      if (!hasActive) return;
      activeValue = null;
      hasActive = false;
      cancelSubscription();
      if (_traceEnabled) {
        TraceLog.global.record(
          kind: TraceEntryKind.reactionExited,
          label: reactionLabel,
          ownerLabel: this.label,
        );
      }
    }

    void apply() {
      if (!isActive) return;
      final next = source.value;
      if (next == null) {
        exitCurrent();
        return;
      }
      if (hasActive && activeValue == next) return;
      exitCurrent();
      activeValue = next;
      hasActive = true;
      if (_traceEnabled) {
        TraceLog.global.record(
          kind: TraceEntryKind.reactionEntered,
          label: reactionLabel,
          detail: next,
          ownerLabel: this.label,
          redacted: sourceNode?.redactFromTrace ?? false,
        );
      }
      final Stream<S> nextStream;
      try {
        nextStream = stream(next);
      } on Object catch (error, stackTrace) {
        report(
          error,
          stackTrace,
          meta: <String, Object?>{'subscription': reactionLabel},
        );
        return;
      }
      if (!isActive || !hasActive || activeValue != next) return;
      StreamSubscription<S>? created;
      var isDone = false;
      created = nextStream.listen(
        (data) {
          final isCurrent =
              isActive && hasActive && identical(subscription, created);
          if (!isCurrent || activeValue != next) return;
          onData(next, data);
        },
        onError: (Object error, StackTrace stackTrace) {
          final isCurrent =
              isActive && hasActive && identical(subscription, created);
          if (!isCurrent || activeValue != next) return;
          if (onError != null) {
            onError(error, stackTrace);
            return;
          }
          report(
            error,
            stackTrace,
            meta: <String, Object?>{'subscription': reactionLabel},
          );
        },
        onDone: () {
          isDone = true;
          if (created != null) {
            _subscriptions?.remove(created);
          }
          if (identical(subscription, created)) {
            subscription = null;
          }
          if (!isActive || !hasActive || activeValue != next) return;
          onDone?.call();
        },
      );
      if (!isActive || !hasActive || activeValue != next) {
        unawaited(created.cancel());
      } else if (!isDone) {
        subscription = created;
        (_subscriptions ??= []).add(created);
      }
    }

    source.addListener(apply);
    if (_diagnostics) {
      (_bindings ??= []).add(
        EvidenceScopeBindingEntry(
          kind: EvidenceScopeBindingKind.listenWhilePresent,
          label: reactionLabel,
          description: sourceNode?.description,
          sourceLabel: sourceNode?.label,
          sourceNodeId: sourceNode?.id,
          readActive: () => hasActive,
          readDetail: () => sourceNode?.valueDescription,
        ),
      );
    }
    (_listenableCleanups ??= []).add(() {
      source.removeListener(apply);
      exitCurrent();
    });
    apply();
  }

  /// Listens for changes to [source] while [condition] is `true`.
  void listenValueWhile<T>(
    ValueListenable<bool> condition,
    ValueListenable<T> source,
    void Function(T value) onChanged, {
    bool fireImmediately = false,
    String? label,
  }) {
    if (!isActive) return;
    final reactionLabel = label ?? '${this.label}.listenValueWhile';
    var active = false;
    void Function()? listener;

    void exitCurrent() {
      if (!active) return;
      active = false;
      final currentListener = listener;
      listener = null;
      if (currentListener != null) {
        source.removeListener(currentListener);
      }
      if (_traceEnabled) {
        TraceLog.global.record(
          kind: TraceEntryKind.reactionExited,
          label: reactionLabel,
          ownerLabel: this.label,
        );
      }
    }

    void apply() {
      if (!isActive) return;
      if (!condition.value) {
        exitCurrent();
        return;
      }
      if (active) return;
      active = true;
      if (_traceEnabled) {
        TraceLog.global.record(
          kind: TraceEntryKind.reactionEntered,
          label: reactionLabel,
          ownerLabel: this.label,
        );
      }
      void handleValue() {
        if (!isActive || !active) return;
        onChanged(source.value);
      }

      listener = handleValue;
      source.addListener(handleValue);
      if (fireImmediately) {
        handleValue();
      }
    }

    condition.addListener(apply);
    if (_diagnostics) {
      final conditionNode = FactNode.of(condition);
      final sourceNode = FactNode.of(source);
      (_bindings ??= []).add(
        EvidenceScopeBindingEntry(
          kind: EvidenceScopeBindingKind.listenValueWhile,
          label: reactionLabel,
          description: sourceNode?.description ?? conditionNode?.description,
          sourceLabel: sourceNode?.label ?? conditionNode?.label,
          sourceNodeId: sourceNode?.id ?? conditionNode?.id,
          targetLabel: conditionNode?.label,
          targetNodeId: conditionNode?.id,
          readActive: () => active,
          readDetail: () => sourceNode?.valueDescription,
        ),
      );
    }
    (_listenableCleanups ??= []).add(() {
      condition.removeListener(apply);
      exitCurrent();
    });
    apply();
  }

  /// Runs a periodic timer with interval [duration] while [condition] is
  /// `true`.
  ///
  /// If [fireImmediately] is `true`, calls [callback] as soon as the timer
  /// starts.
  void periodicWhile(
    ValueListenable<bool> condition,
    Duration duration,
    void Function() callback, {
    bool fireImmediately = false,
    String? label,
  }) {
    if (!isActive) return;
    final reactionLabel = label ?? '${this.label}.periodicWhile';
    var active = false;
    Timer? timer;

    void cancelTimer() {
      final current = timer;
      if (current == null) return;
      timer = null;
      current.cancel();
      _timers?.remove(current);
    }

    void exitCurrent() {
      if (!active) return;
      active = false;
      cancelTimer();
      if (_traceEnabled) {
        TraceLog.global.record(
          kind: TraceEntryKind.reactionExited,
          label: reactionLabel,
          ownerLabel: this.label,
        );
      }
    }

    void apply() {
      if (!isActive) return;
      if (!condition.value) {
        exitCurrent();
        return;
      }
      if (active) return;
      active = true;
      if (_traceEnabled) {
        TraceLog.global.record(
          kind: TraceEntryKind.reactionEntered,
          label: reactionLabel,
          ownerLabel: this.label,
        );
      }
      _timers?.removeWhere((item) => !item.isActive);
      final armed = Timer.periodic(duration, (_) {
        if (!isActive || !active) return;
        callback();
      });
      timer = armed;
      (_timers ??= []).add(armed);
      if (fireImmediately && isActive && active) {
        callback();
      }
    }

    condition.addListener(apply);
    if (_diagnostics) {
      final conditionNode = FactNode.of(condition);
      (_bindings ??= []).add(
        EvidenceScopeBindingEntry(
          kind: EvidenceScopeBindingKind.periodicWhile,
          label: reactionLabel,
          description: conditionNode?.description,
          sourceLabel: conditionNode?.label,
          sourceNodeId: conditionNode?.id,
          readActive: () => active,
          readDetail: () => '${duration.inMilliseconds}ms',
        ),
      );
    }
    (_listenableCleanups ??= []).add(() {
      condition.removeListener(apply);
      exitCurrent();
    });
    apply();
  }

  /// Starts a one-shot timer for [duration] while [condition] is `true`.
  ///
  /// Cancels the timer synchronously if [condition] becomes `false` before the
  /// timer fires or if the scope is disposed.
  void delayWhile(
    ValueListenable<bool> condition,
    Duration duration,
    void Function() callback, {
    String? label,
  }) {
    if (!isActive) return;
    final reactionLabel = label ?? '${this.label}.delayWhile';
    var active = false;
    Timer? timer;

    void cancelTimer() {
      final current = timer;
      if (current == null) return;
      timer = null;
      current.cancel();
      _timers?.remove(current);
    }

    void exitCurrent() {
      if (!active) return;
      active = false;
      cancelTimer();
      if (_traceEnabled) {
        TraceLog.global.record(
          kind: TraceEntryKind.reactionExited,
          label: reactionLabel,
          ownerLabel: this.label,
        );
      }
    }

    void apply() {
      if (!isActive) return;
      if (!condition.value) {
        exitCurrent();
        return;
      }
      if (active) return;
      active = true;
      if (_traceEnabled) {
        TraceLog.global.record(
          kind: TraceEntryKind.reactionEntered,
          label: reactionLabel,
          ownerLabel: this.label,
        );
      }
      _timers?.removeWhere((item) => !item.isActive);
      late final Timer armed;
      armed = Timer(duration, () {
        _timers?.remove(armed);
        if (identical(timer, armed)) {
          timer = null;
        }
        if (!isActive || !active) return;
        callback();
      });
      timer = armed;
      (_timers ??= []).add(armed);
    }

    condition.addListener(apply);
    if (_diagnostics) {
      final conditionNode = FactNode.of(condition);
      (_bindings ??= []).add(
        EvidenceScopeBindingEntry(
          kind: EvidenceScopeBindingKind.delayWhile,
          label: reactionLabel,
          description: conditionNode?.description,
          sourceLabel: conditionNode?.label,
          sourceNodeId: conditionNode?.id,
          readActive: () => active,
          readDetail: () => '${duration.inMilliseconds}ms',
        ),
      );
    }
    (_listenableCleanups ??= []).add(() {
      condition.removeListener(apply);
      exitCurrent();
    });
    apply();
  }

  /// Starts a one-shot timer for the interval returned by [duration] for each
  /// non-`null` value of [source]. Cancels the previous timer when the value
  /// changes or disappears, or when the scope is disposed.
  ///
  /// If [duration] returns `null`, no timer is scheduled for that value.
  void delayWhilePresent<T extends Object>(
    ValueListenable<T?> source,
    Duration? Function(T value) duration,
    void Function(T value) callback, {
    String? label,
  }) {
    if (!isActive) return;
    final reactionLabel = label ?? '${this.label}.delayWhilePresent';
    final sourceNode = !_diagnostics ? null : FactNode.of(source);
    T? activeValue;
    var hasActive = false;
    Timer? timer;

    void cancelTimer() {
      final current = timer;
      if (current == null) return;
      timer = null;
      current.cancel();
      _timers?.remove(current);
    }

    void exitCurrent() {
      if (!hasActive) return;
      activeValue = null;
      hasActive = false;
      cancelTimer();
      if (_traceEnabled) {
        TraceLog.global.record(
          kind: TraceEntryKind.reactionExited,
          label: reactionLabel,
          ownerLabel: this.label,
        );
      }
    }

    void apply() {
      if (!isActive) return;
      final next = source.value;
      if (next == null) {
        exitCurrent();
        return;
      }
      if (hasActive && activeValue == next) return;
      exitCurrent();
      activeValue = next;
      hasActive = true;
      if (_traceEnabled) {
        TraceLog.global.record(
          kind: TraceEntryKind.reactionEntered,
          label: reactionLabel,
          detail: next,
          ownerLabel: this.label,
          redacted: sourceNode?.redactFromTrace ?? false,
        );
      }
      final Duration? waitDuration;
      try {
        waitDuration = duration(next);
      } on Object catch (error, stackTrace) {
        report(
          error,
          stackTrace,
          meta: <String, Object?>{
            'reaction': reactionLabel,
            'phase': 'duration',
          },
        );
        return;
      }
      if (!isActive || !hasActive || activeValue != next) return;
      if (waitDuration == null) return;
      _timers?.removeWhere((item) => !item.isActive);
      late final Timer armed;
      armed = Timer(waitDuration, () {
        _timers?.remove(armed);
        if (identical(timer, armed)) {
          timer = null;
        }
        if (!isActive || !hasActive || activeValue != next) return;
        callback(next);
      });
      timer = armed;
      (_timers ??= []).add(armed);
    }

    source.addListener(apply);
    if (_diagnostics) {
      (_bindings ??= []).add(
        EvidenceScopeBindingEntry(
          kind: EvidenceScopeBindingKind.delayWhilePresent,
          label: reactionLabel,
          description: sourceNode?.description,
          sourceLabel: sourceNode?.label,
          sourceNodeId: sourceNode?.id,
          readActive: () => hasActive,
          readDetail: () => sourceNode?.valueDescription,
        ),
      );
    }
    (_listenableCleanups ??= []).add(() {
      source.removeListener(apply);
      exitCurrent();
    });
    apply();
  }

  /// Reacts synchronously to changes in the value of [source].
  ///
  /// The initial state at registration does not trigger a transition. The
  /// [handler] manages any asynchronous work.
  void onChange<T>(
    ValueListenable<T> source,
    void Function(T previous, T current) handler, {
    String? label,
  }) {
    if (!isActive) return;
    final reactionLabel = label ?? '${this.label}.onChange';
    var previous = source.value;
    void listener() {
      if (!isActive) return;
      final next = source.value;
      final was = previous;
      if (identical(was, next) || was == next) return;
      previous = next;
      try {
        handler(was, next);
      } on Object catch (error, stackTrace) {
        report(
          error,
          stackTrace,
          meta: <String, Object?>{'reaction': reactionLabel},
        );
      }
    }

    source.addListener(listener);
    if (_diagnostics) {
      final sourceNode = FactNode.of(source);
      (_bindings ??= []).add(
        EvidenceScopeBindingEntry(
          kind: EvidenceScopeBindingKind.onChange,
          label: reactionLabel,
          description: sourceNode?.description,
          sourceLabel: sourceNode?.label,
          sourceNodeId: sourceNode?.id,
          readActive: () => isActive,
          readDetail: () => sourceNode?.valueDescription,
        ),
      );
    }
    (_listenableCleanups ??= []).add(() => source.removeListener(listener));
  }

  /// Subscribes synchronously to one-off events from [channel].
  ///
  /// The [handler] manages any asynchronous work.
  void on<E>(
    EventChannel<E> channel,
    void Function(E event) handler, {
    String? label,
  }) {
    if (!isActive) return;
    final handlerLabel = label ?? '${this.label}.on.${channel.label}';
    final entry = !_diagnostics
        ? null
        : EvidenceScopeBindingEntry(
            kind: EvidenceScopeBindingKind.onEvent,
            label: handlerLabel,
            description: channel.description,
            sourceLabel: channel.label,
            readActive: () => isActive,
            readDetail: () => channel.redactFromTrace ? '<redacted>' : 'Event',
          );
    _listen<E>(
      channel.stream,
      (event) {
        try {
          handler(event);
        } on Object catch (error, stackTrace) {
          report(
            error,
            stackTrace,
            meta: <String, Object?>{'event': handlerLabel},
          );
        }
      },
      label: handlerLabel,
      externalBinding: entry,
    );
  }

  /// Adds [value] as a static proof for the composite [fact] for the lifetime
  /// of this scope. Calling `dispose()` removes the proof synchronously.
  void prove<T>(
    CompositeFact<T> fact,
    T value, {
    String? reason,
    String? description,
  }) {
    if (!isActive) return;
    final resolvedReason = reason ?? label;
    final resolvedDescription = description ?? fact.description;
    final release = fact.addProof(
      value,
      reason: resolvedReason,
      description: resolvedDescription,
    );
    if (_diagnostics) {
      (_bindings ??= []).add(
        EvidenceScopeBindingEntry(
          kind: EvidenceScopeBindingKind.prove,
          label: resolvedReason,
          description: resolvedDescription,
          targetLabel: fact.label,
          targetNodeId: fact.node.id,
          readActive: () => isActive && value != null && value != false,
          readDetail: () =>
              fact.redactFromTrace ? '<redacted>' : describeValue(value),
        ),
      );
    }
    (_listenableCleanups ??= []).add(release);
  }

  /// Adds a reactive rule to the composite [fact] for the lifetime of this
  /// scope. Calling `dispose()` synchronously removes the subscriptions and
  /// proof.
  void derive<T>(
    CompositeFact<T> fact,
    T? Function(FactReader facts) compute, {
    String? reason,
    String? description,
  }) {
    if (!isActive) return;
    final resolvedReason = reason ?? label;
    final resolvedDescription = description ?? fact.description;
    final release = fact.addDerivation(
      compute,
      reason: resolvedReason,
      description: resolvedDescription,
    );
    if (_diagnostics) {
      (_bindings ??= []).add(
        EvidenceScopeBindingEntry(
          kind: EvidenceScopeBindingKind.derive,
          label: resolvedReason,
          description: resolvedDescription,
          targetLabel: fact.label,
          targetNodeId: fact.node.id,
          readActive: () =>
              isActive && fact.activeHolders.contains(resolvedReason),
          readDetail: () => fact.node.valueDescription,
        ),
      );
    }
    (_listenableCleanups ??= []).add(release);
  }

  /// Subscribes to [stream] and publishes the mapped values to [target].
  void bind<S, T>(
    Stream<S> stream,
    MutableFact<T> target,
    T Function(S data) mapper, {
    void Function(Object error, StackTrace stackTrace)? onError,
    T Function()? onDone,
    String? label,
  }) {
    if (!isActive) return;
    final bindLabel = label ?? '${this.label}.bind.${target.label}';
    final entry = !_diagnostics
        ? null
        : EvidenceScopeBindingEntry(
            kind: EvidenceScopeBindingKind.bind,
            label: bindLabel,
            description: target.description,
            targetLabel: target.label,
            targetNodeId: target.node.id,
            readActive: () => isActive,
            readDetail: () => target.node.valueDescription,
          );
    _listen<S>(
      stream,
      (data) {
        if (!isActive) return;
        target.value = mapper(data);
      },
      onError: onError,
      onDone: onDone == null
          ? null
          : () {
              if (isActive) {
                target.value = onDone();
              }
            },
      label: bindLabel,
      externalBinding: entry,
    );
  }

  /// Subscribes to [stream] and cancels the subscription on scope disposal.
  void listen<S>(
    Stream<S> stream,
    void Function(S data) onData, {
    void Function(Object error, StackTrace stackTrace)? onError,
    void Function()? onDone,
    String? label,
  }) => _listen<S>(
    stream,
    onData,
    onError: onError,
    onDone: onDone,
    label: label,
  );

  void _listen<S>(
    Stream<S> stream,
    void Function(S data) onData, {
    void Function(Object error, StackTrace stackTrace)? onError,
    void Function()? onDone,
    String? label,
    EvidenceScopeBindingEntry? externalBinding,
  }) {
    if (!isActive) return;
    final subLabel = label ?? '${this.label}.listen';
    final bindingEntry = !_diagnostics
        ? null
        : externalBinding ??
              EvidenceScopeBindingEntry(
                kind: EvidenceScopeBindingKind.listen,
                label: subLabel,
                readActive: () => isActive,
                readDetail: () => 'Stream',
              );
    StreamSubscription<S>? subscription;
    var isDone = false;
    final created = stream.listen(
      (data) {
        if (!isActive) return;
        onData(data);
      },
      onError: (Object error, StackTrace stackTrace) {
        if (!isActive) return;
        if (onError != null) {
          onError(error, stackTrace);
          return;
        }
        report(
          error,
          stackTrace,
          meta: <String, Object?>{'subscription': subLabel},
        );
      },
      onDone: () {
        isDone = true;
        final current = subscription;
        if (current != null) {
          _subscriptions?.remove(current);
        }
        _bindings?.remove(bindingEntry);
        if (!isActive) return;
        onDone?.call();
      },
    );
    subscription = created;
    if (!isActive) {
      unawaited(created.cancel());
    } else if (!isDone) {
      (_subscriptions ??= []).add(created);
      if (bindingEntry != null) (_bindings ??= []).add(bindingEntry);
    }
  }

  /// Listens for changes to [source] and removes the listener on scope
  /// disposal.
  void listenValue<T>(
    ValueListenable<T> source,
    void Function(T value) onChanged, {
    bool fireImmediately = false,
  }) {
    if (!isActive) return;
    void listener() {
      if (!isActive) return;
      onChanged(source.value);
    }

    source.addListener(listener);
    if (_diagnostics) {
      final sourceNode = FactNode.of(source);
      (_bindings ??= []).add(
        EvidenceScopeBindingEntry(
          kind: EvidenceScopeBindingKind.listenValue,
          label: sourceNode?.label ?? '$label.listenValue',
          description: sourceNode?.description,
          sourceLabel: sourceNode?.label,
          sourceNodeId: sourceNode?.id,
          readActive: () => isActive,
          readDetail: () => sourceNode?.valueDescription,
        ),
      );
    }
    (_listenableCleanups ??= []).add(() => source.removeListener(listener));
    if (fireImmediately) {
      listener();
    }
  }

  /// Starts a periodic timer that is canceled when the scope is disposed.
  Timer? periodic(Duration duration, void Function() callback) {
    if (!isActive) return null;
    _timers?.removeWhere((timer) => !timer.isActive);
    _pruneInactiveTimerBindings();
    final timer = Timer.periodic(duration, (_) {
      if (!isActive) return;
      callback();
    });
    (_timers ??= []).add(timer);
    if (_diagnostics) {
      (_bindings ??= []).add(
        EvidenceScopeBindingEntry(
          kind: EvidenceScopeBindingKind.periodic,
          label: '$label.periodic',
          readActive: () => timer.isActive,
          readDetail: () => '${duration.inMilliseconds}ms',
        ),
      );
    }
    return timer;
  }

  /// Starts a one-shot timer that is canceled on scope disposal and removed
  /// from the list of active timers after it fires.
  Timer? delay(Duration duration, void Function() callback) =>
      _delay(duration, callback);

  Timer? _delay(
    Duration duration,
    void Function() callback, {
    bool trackBinding = true,
  }) {
    if (!isActive) return null;
    _timers?.removeWhere((timer) => !timer.isActive);
    _pruneInactiveTimerBindings();
    late final Timer timer;
    EvidenceScopeBindingEntry? bindingEntry;
    timer = Timer(duration, () {
      _timers?.remove(timer);
      if (bindingEntry != null) {
        _bindings?.remove(bindingEntry);
      }
      if (!isActive) return;
      callback();
    });
    (_timers ??= []).add(timer);
    if (trackBinding && _diagnostics) {
      bindingEntry = EvidenceScopeBindingEntry(
        kind: EvidenceScopeBindingKind.delay,
        label: '$label.delay',
        readActive: () => timer.isActive,
        readDetail: () => '${duration.inMilliseconds}ms',
      );
      (_bindings ??= []).add(bindingEntry);
    }
    return timer;
  }

  /// Waits for the delay to elapse. Returns `false` on cancellation or scope
  /// disposal. A new wait with the same [key] cancels the previous one.
  Future<bool> wait(Duration duration, {Object? key}) =>
      _wait(key, duration, elapsed: true);

  /// Cancels the current wait for the given key in this scope.
  void cancelWait(Object key) => _waits?.remove(key)?.call();

  /// Checks the current value and waits for the first value that satisfies
  /// [matches].
  Future<bool> waitUntil<T>(
    ValueListenable<T> source,
    bool Function(T) matches, {
    Duration? timeout,
    Object? key,
  }) => _wait(
    key,
    timeout,
    subscribe: (finish, fail) {
      void check() {
        try {
          if (matches(source.value)) finish(true);
        } on Object catch (error, stackTrace) {
          fail(error, stackTrace);
        }
      }

      void remove() => source.removeListener(check);
      source.addListener(check);
      (_listenableCleanups ??= []).add(remove);
      check();
      return () {
        if (_listenableCleanups?.remove(remove) == true) remove();
      };
    },
  );

  /// Subscribes before returning. Releases the subscription and returns `false`
  /// on error, stream completion, timeout, or cancellation.
  Future<bool> waitForEvent<T>(
    Stream<T> source,
    bool Function(T) matches, {
    Duration? timeout,
    Object? key,
    void Function(Object, StackTrace)? onError,
  }) => _wait(
    key,
    timeout,
    onError: onError,
    subscribe: (finish, fail) {
      final subscription = source.listen(
        (event) {
          try {
            if (matches(event)) finish(true);
          } on Object catch (error, stackTrace) {
            fail(error, stackTrace);
          }
        },
        onError: fail,
        onDone: () => finish(false),
      );
      (_subscriptions ??= []).add(subscription);
      return () {
        if (_subscriptions?.remove(subscription) == true) {
          unawaited(
            subscription.cancel().catchError(
              (Object error, StackTrace stack) => report(error, stack),
            ),
          );
        }
      };
    },
  );

  Future<bool> _wait(
    Object? key,
    Duration? timeout, {
    bool elapsed = false,
    void Function(Object, StackTrace)? onError,
    void Function() Function(
      void Function(bool) finish,
      void Function(Object, StackTrace) fail,
    )?
    subscribe,
  }) {
    if (!isActive) return Future<bool>.value(false);
    final result = Completer<bool>();
    Timer? timer;
    void Function()? unsubscribe;
    late final void Function() cancel;

    void finish(bool matched) {
      if (result.isCompleted) return;
      result.complete(matched && isActive);
      _disposeCallbacks?.remove(cancel);
      if (key != null && identical(_waits?[key], cancel)) _waits?.remove(key);
      if (timer != null) {
        timer.cancel();
        _timers?.remove(timer);
      }
      unsubscribe?.call();
    }

    void fail(Object error, StackTrace stackTrace) {
      if (result.isCompleted) return;
      finish(false);
      onError?.call(error, stackTrace);
    }

    cancel = () => finish(false);
    (_disposeCallbacks ??= []).add(cancel);
    if (key != null) {
      final previous = _waits?[key];
      (_waits ??= {})[key] = cancel;
      previous?.call();
    }
    if (result.isCompleted) return result.future;
    try {
      unsubscribe = subscribe?.call(finish, fail);
      // The source may emit an event synchronously during subscription.
      if (result.isCompleted) {
        unsubscribe?.call();
      } else if (timeout != null) {
        if (timeout <= Duration.zero) {
          finish(elapsed);
        } else {
          timer = _delay(timeout, () => finish(elapsed), trackBinding: false);
        }
      }
    } on Object catch (error, stackTrace) {
      fail(error, stackTrace);
    }
    return result.future;
  }

  /// Registers a callback to release a resource when the scope is disposed.
  void onDispose(FutureOr<void> Function() callback) {
    if (!isActive) {
      unawaited(Future<void>.sync(callback));
      return;
    }
    (_disposeCallbacks ??= []).add(callback);
  }

  /// Forwards an error to the scope's configured reporter.
  void report(
    Object error,
    StackTrace stackTrace, {
    Map<String, Object?>? meta,
  }) {
    final reporter = _errorReporter ?? defaultErrorReporter;
    if (reporter != null) {
      reporter(error, stackTrace, meta: meta);
      return;
    }
    Zone.current.handleUncaughtError(error, stackTrace);
  }

  /// Disposes this scope and all its descendants. Repeated calls have no
  /// effect.
  ///
  /// Before the first `await`, synchronously detaches from the parent,
  /// deactivates the tree, cancels timers, and removes listeners and composite
  /// fact proofs.
  FutureOr<void> dispose() {
    if (_isDisposed) return null;
    final parentLabel = _traceEnabled ? _parent?.label : null;
    detachFromParent();
    final pending = _deactivateAndCleanSync();
    _state = _ScopeState.disposed;
    if (_diagnostics) {
      EvidenceRegistry.instance.unregisterScope(id);
    }
    if (_traceEnabled) {
      TraceLog.global.record(
        kind: TraceEntryKind.scopeDisposed,
        label: label,
        ownerLabel: parentLabel,
      );
    }
    return pending;
  }

  Future<void>? _deactivateAndCleanSync() {
    if (_isDisposed) return null;
    _state = _ScopeState.inactive;
    _bindings = null;

    // Detach each list at its original cleanup phase. Reentrant calls see
    // an empty collection without mutating the snapshot being drained.
    final timers = _timers;
    _timers = null;
    if (timers != null) {
      for (final timer in timers) {
        timer.cancel();
      }
    }

    final cleanups = _listenableCleanups;
    _listenableCleanups = null;
    if (cleanups != null) {
      for (final cleanup in cleanups) {
        cleanup();
      }
    }

    final subs = _subscriptions;
    _subscriptions = null;
    final callbacks = _disposeCallbacks;
    _disposeCallbacks = null;
    final childrenSnapshot = _children;
    _children = null;

    if (childrenSnapshot == null && subs == null && callbacks == null)
      return null;
    final futures = <Future<void>>[];
    if (childrenSnapshot != null) {
      for (final childScope in childrenSnapshot.reversed) {
        childScope.detachFromParent();
      }
      for (final childScope in childrenSnapshot.reversed) {
        futures.add(Future<void>.sync(childScope.dispose));
      }
    }
    if (subs != null) {
      for (final sub in subs) {
        futures.add(sub.cancel());
      }
    }
    if (callbacks != null) {
      for (final callback in callbacks.reversed) {
        futures.add(
          Future<void>.sync(callback).catchError((
            Object error,
            StackTrace stackTrace,
          ) {
            report(
              error,
              stackTrace,
              meta: <String, Object?>{'scope': label, 'phase': 'dispose'},
            );
          }),
        );
      }
    }
    if (futures.isEmpty) {
      return null;
    }
    return Future.wait<void>(futures);
  }
}
