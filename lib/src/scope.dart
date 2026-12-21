import 'dart:async';

import 'package:evidence/src/describable.dart';
import 'package:evidence/src/diagnostics.dart';
import 'package:evidence/src/event.dart';
import 'package:evidence/src/fact.dart';
import 'package:evidence/src/inspector.dart';
import 'package:evidence/src/provenance.dart';
import 'package:evidence/src/trace.dart';
import 'package:listen/listen.dart';

part 'package:evidence/src/scope_reactions.dart';
part 'package:evidence/src/scope_wait.dart';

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
  _ScopeState _state = _ScopeState.active;
  final bool _diagnostics = Evidence.diagnostics.isFull;

  List<Scope>? _children;
  List<StreamSubscription<Object?>>? _subscriptions;
  List<Timer>? _timers;
  List<EvidenceScopeBindingEntry>? _bindings;
  Map<Object, _ScopeWait>? _waits;
  List<void Function()>? _listenableCleanups;
  List<FutureOr<void> Function()>? _disposeCallbacks;

  bool get _traceEnabled => _diagnostics && TraceLog.global.enabled;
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
      entries.map((entry) => entry.toSnapshot()),
    );
  }

  void _pruneInactiveTimerBindings() {
    _bindings?.removeWhere(_inactiveTimer);
  }

  static bool _inactiveTimer(EvidenceScopeBindingEntry entry) {
    final kind = entry.kind;
    final timer =
        kind == EvidenceScopeBindingKind.periodic ||
        kind == EvidenceScopeBindingKind.delay;
    return timer && !entry.readActive();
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
      if (cursor.id != id) continue;
      throw StateError('Cyclic Scope parentage detected for "$label"');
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
    if (isActive) {
      (_children ??= []).add(childScope);
      return childScope;
    }
    childScope._deactivateAndCleanSync();
    childScope._markDisposed(unregister: _diagnostics);
    return childScope;
  }

  void _markDisposed({required bool unregister}) {
    _state = _ScopeState.disposed;
    if (unregister) EvidenceRegistry.instance.unregisterScope(id);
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
    _Effect<bool>(
      this,
      condition,
      EvidenceScopeBindingKind.effectWhile,
      label,
      enter == null ? null : (_) => enter(),
      exit == null ? null : (_) => exit(),
    ).start();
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
    _Effect<T>(
      this,
      source,
      EvidenceScopeBindingKind.effectWhilePresent,
      label,
      enter,
      exit,
    ).start();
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
    _StreamReaction<bool, S>(
      this,
      condition,
      EvidenceScopeBindingKind.listenWhile,
      label,
      (_) => stream(),
      (_, data) => onData(data),
      onError,
      onDone,
    ).start();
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
    _StreamReaction<T, S>(
      this,
      source,
      EvidenceScopeBindingKind.listenWhilePresent,
      label,
      stream,
      onData,
      onError,
      onDone,
    ).start();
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
    _ValueReaction<T>(
      this,
      condition,
      label,
      source,
      onChanged,
      fireImmediately,
    ).start();
  }

  void _timerWhile(
    EvidenceScopeBindingKind kind,
    ValueListenable<bool> condition,
    Duration duration,
    void Function() callback,
    String? label, {
    bool fireImmediately = false,
  }) {
    if (!isActive) return;
    _TimerReaction<bool>(
      this,
      condition,
      kind,
      label,
      (_) => callback(),
      interval: duration,
      fireImmediately: fireImmediately,
    ).start();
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
    _timerWhile(
      EvidenceScopeBindingKind.periodicWhile,
      condition,
      duration,
      callback,
      label,
      fireImmediately: fireImmediately,
    );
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
    _timerWhile(
      EvidenceScopeBindingKind.delayWhile,
      condition,
      duration,
      callback,
      label,
    );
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
    _TimerReaction<T>(
      this,
      source,
      EvidenceScopeBindingKind.delayWhilePresent,
      label,
      callback,
      duration: duration,
    ).start();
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
    final listener = _changeListener(source, handler, reactionLabel);
    _watch(source, listener, EvidenceScopeBindingKind.onChange, reactionLabel);
  }

  void Function() _changeListener<T>(
    ValueListenable<T> source,
    void Function(T, T) handler,
    String label,
  ) {
    var previous = source.value;
    return () {
      if (!isActive) return;
      final next = source.value;
      final was = previous;
      if (identical(was, next) || was == next) return;
      previous = next;
      _notifyChange(handler, was, next, label);
    };
  }

  void _notifyChange<T>(
    void Function(T, T) handler,
    T was,
    T next,
    String label,
  ) {
    try {
      handler(was, next);
    } on Object catch (error, stack) {
      report(error, stack, meta: {'reaction': label});
    }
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
    final entry = _eventBinding(channel, handlerLabel);
    _listen<E>(
      channel.stream,
      (event) => _dispatchEvent(handler, event, handlerLabel),
      externalBinding: entry,
      label: handlerLabel,
    );
  }

  void _dispatchEvent<E>(void Function(E) handler, E event, String label) {
    try {
      handler(event);
    } on Object catch (error, stack) {
      report(error, stack, meta: {'event': label});
    }
  }

  EvidenceScopeBindingEntry? _eventBinding(
    EventChannel<Object?> channel,
    String label,
  ) {
    if (!_diagnostics) return null;
    return EvidenceScopeBindingEntry(
      kind: EvidenceScopeBindingKind.onEvent,
      label: label,
      description: channel.description,
      sourceLabel: channel.label,
      readActive: () => isActive,
      readDetail: () => channel.redactFromTrace ? '<redacted>' : 'Event',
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
      _addProofBinding(fact, resolvedReason, resolvedDescription, value);
    }
    (_listenableCleanups ??= []).add(release);
  }

  void _addProofBinding<T>(
    CompositeFact<T> fact,
    String reason,
    String? description,
    T value,
  ) {
    String detail() =>
        fact.redactFromTrace ? '<redacted>' : describeValue(value);
    final entry = EvidenceScopeBindingEntry(
      kind: EvidenceScopeBindingKind.prove,
      label: reason,
      description: description,
      targetLabel: fact.label,
      targetNodeId: fact.node.id,
      readActive: () => isActive && value != null && value != false,
      readDetail: detail,
    );
    (_bindings ??= []).add(entry);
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
      _addDerivationBinding(fact, resolvedReason, resolvedDescription);
    }
    (_listenableCleanups ??= []).add(release);
  }

  void _addDerivationBinding(
    CompositeFact<Object?> fact,
    String reason,
    String? description,
  ) {
    final entry = EvidenceScopeBindingEntry(
      kind: EvidenceScopeBindingKind.derive,
      label: reason,
      description: description,
      targetLabel: fact.label,
      targetNodeId: fact.node.id,
      readActive: () => isActive && fact.activeHolders.contains(reason),
      readDetail: () => fact.node.valueDescription,
    );
    (_bindings ??= []).add(entry);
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
    void publish(S data) {
      if (isActive) target.value = mapper(data);
    }

    void finish() {
      if (isActive) target.value = onDone!();
    }

    final bindLabel = label ?? '${this.label}.bind.${target.label}';
    final entry = _targetBinding(target, bindLabel);
    _listen<S>(
      stream,
      publish,
      externalBinding: entry,
      onError: onError,
      onDone: onDone == null ? null : finish,
      label: bindLabel,
    );
  }

  EvidenceScopeBindingEntry? _targetBinding(
    Fact<Object?> target,
    String label,
  ) {
    if (!_diagnostics) return null;
    return EvidenceScopeBindingEntry(
      kind: EvidenceScopeBindingKind.bind,
      label: label,
      description: target.description,
      targetLabel: target.label,
      targetNodeId: target.node.id,
      readActive: () => isActive,
      readDetail: () => target.node.valueDescription,
    );
  }

  void _reportSubscription(
    String label,
    Object error,
    StackTrace stack, [
    void Function(Object, StackTrace)? handler,
  ]) {
    if (handler != null) return handler(error, stack);
    report(error, stack, meta: {'subscription': label});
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
    void fail(Object error, StackTrace stack) {
      if (isActive) _reportSubscription(subLabel, error, stack, onError);
    }

    void deliver(S data) {
      if (isActive) onData(data);
    }

    // A synchronous stream can finish before listen returns its handle.
    StreamSubscription<S>? subscription;
    var isDone = false;
    final entry = externalBinding ?? _streamBinding(subLabel);
    void finish() {
      isDone = true;
      _removeSubscription(subscription, entry);
      if (isActive) onDone?.call();
    }

    final created = stream.listen(deliver, onError: fail, onDone: finish);
    subscription = created;
    if (!isActive) return unawaited(created.cancel());
    if (isDone) return;
    (_subscriptions ??= []).add(created);
    if (entry != null) (_bindings ??= []).add(entry);
  }

  void _removeSubscription(
    StreamSubscription<Object?>? subscription,
    EvidenceScopeBindingEntry? entry,
  ) {
    if (subscription != null) _subscriptions?.remove(subscription);
    _bindings?.remove(entry);
  }

  EvidenceScopeBindingEntry? _streamBinding(String label) {
    if (!_diagnostics) return null;
    return EvidenceScopeBindingEntry(
      kind: EvidenceScopeBindingKind.listen,
      label: label,
      readActive: () => isActive,
      readDetail: () => 'Stream',
    );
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

    _watch(source, listener, EvidenceScopeBindingKind.listenValue);
    if (fireImmediately) listener();
  }

  void _watch(
    ValueListenable<Object?> source,
    void Function() listener,
    EvidenceScopeBindingKind kind, [
    String? reactionLabel,
  ]) {
    source.addListener(listener);
    if (_diagnostics) _addValueBinding(source, kind, reactionLabel);
    (_listenableCleanups ??= []).add(() => source.removeListener(listener));
  }

  void _addValueBinding(
    ValueListenable<Object?> source,
    EvidenceScopeBindingKind kind,
    String? reactionLabel,
  ) {
    final node = FactNode.of(source);
    final entry = EvidenceScopeBindingEntry(
      kind: kind,
      label: reactionLabel ?? node?.label ?? '$label.listenValue',
      description: node?.description,
      sourceLabel: node?.label,
      sourceNodeId: node?.id,
      readActive: () => isActive,
      readDetail: () => node?.valueDescription,
    );
    (_bindings ??= []).add(entry);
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
    _timerBinding(EvidenceScopeBindingKind.periodic, timer, duration);
    return timer;
  }

  EvidenceScopeBindingEntry? _timerBinding(
    EvidenceScopeBindingKind kind,
    Timer timer,
    Duration duration,
  ) {
    if (!_diagnostics) return null;
    final entry = EvidenceScopeBindingEntry(
      kind: kind,
      label: '$label.${kind.shortName}',
      readActive: () => timer.isActive,
      readDetail: () => '${duration.inMilliseconds}ms',
    );
    (_bindings ??= []).add(entry);
    return entry;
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
      if (bindingEntry != null) _bindings?.remove(bindingEntry);
      if (!isActive) return;
      callback();
    });
    (_timers ??= []).add(timer);
    if (!trackBinding) return timer;
    bindingEntry = _timerBinding(
      EvidenceScopeBindingKind.delay,
      timer,
      duration,
    );
    return timer;
  }

  /// Waits for the delay to elapse. Returns `false` on cancellation or scope
  /// disposal. A new wait with the same [key] cancels the previous one.
  Future<bool> wait(Duration duration, {Object? key}) =>
      _wait(key, duration, elapsed: true);

  /// Cancels the current wait for the given key in this scope.
  void cancelWait(Object key) => _waits?.remove(key)?.cancel();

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
    subscribe: (wait) => wait.listenValue(source, matches),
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
    subscribe: (wait) => wait.listenStream(source, matches),
  );

  Future<bool> _wait(
    Object? key,
    Duration? timeout, {
    bool elapsed = false,
    void Function(Object, StackTrace)? onError,
    void Function() Function(_ScopeWait)? subscribe,
  }) {
    if (!isActive) return Future<bool>.value(false);
    final wait = _ScopeWait(this, key, onError);
    return wait.start(timeout, elapsed: elapsed, subscribe: subscribe);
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
    _markDisposed(unregister: _diagnostics);
    if (_traceEnabled) _traceDisposal(parentLabel);
    return pending;
  }

  void _traceDisposal(String? parentLabel) {
    TraceLog.global.record(
      kind: TraceEntryKind.scopeDisposed,
      label: label,
      ownerLabel: parentLabel,
    );
  }

  Future<void>? _deactivateAndCleanSync() {
    if (_isDisposed) return null;
    _state = _ScopeState.inactive;
    _bindings = null;

    // Reentrant calls see an empty list for the phase being drained.
    _cancelTimers();
    _removeListeners();
    return _releaseResources();
  }

  void _cancelTimers() {
    final timers = _timers;
    _timers = null;
    if (timers == null) return;
    for (final timer in timers) {
      timer.cancel();
    }
  }

  void _removeListeners() {
    final cleanups = _listenableCleanups;
    _listenableCleanups = null;
    if (cleanups == null) return;
    for (final cleanup in cleanups) {
      cleanup();
    }
  }

  Future<void>? _releaseResources() {
    final subs = _subscriptions;
    final callbacks = _disposeCallbacks;
    final childrenSnapshot = _children;
    if (childrenSnapshot == null && subs == null && callbacks == null) {
      return null;
    }
    _subscriptions = null;
    _disposeCallbacks = null;
    _children = null;

    final futures = <Future<void>>[];
    _disposeChildren(childrenSnapshot, futures);
    for (final sub in subs ?? const <StreamSubscription<Object?>>[]) {
      futures.add(sub.cancel());
    }
    _runDisposeCallbacks(callbacks, futures);
    if (futures.isEmpty) return null;
    return Future.wait<void>(futures);
  }

  void _disposeChildren(List<Scope>? children, List<Future<void>> futures) {
    if (children == null) return;
    for (final child in children.reversed) {
      child.detachFromParent();
    }
    for (final child in children.reversed) {
      futures.add(Future<void>.sync(child.dispose));
    }
  }

  void _runDisposeCallbacks(
    List<FutureOr<void> Function()>? callbacks,
    List<Future<void>> futures,
  ) {
    if (callbacks == null) return;
    for (final callback in callbacks.reversed) {
      final result = Future<void>.sync(callback);
      futures.add(result.catchError(_reportDisposal));
    }
  }

  void _reportDisposal(Object error, StackTrace stack) {
    report(error, stack, meta: {'scope': label, 'phase': 'dispose'});
  }
}
