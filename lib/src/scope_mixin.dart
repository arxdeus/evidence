import 'dart:async';

import 'package:evidence/src/event.dart';
import 'package:evidence/src/fact.dart';
import 'package:evidence/src/scope.dart';
import 'package:listen/listen.dart';
import 'package:meta/meta.dart';

/// A mixin that turns a coordinator or effect controller into a [Scope].
///
/// The scope is created lazily on the first call to an effect method or when
/// attached via `parent.own(this)`. It then calls [mount] exactly once.
/// Constructors stay pure and register no resources before activation.
mixin ScopeMixin implements Scope {
  Scope? _scope;
  bool _disposedBeforeUse = false;

  /// A human-readable scope name for the inspector and tracing.
  String get scopeLabel;

  /// A brief description of this effect scope's responsibilities.
  String? get scopeDescription => null;

  /// Creates the scope's own facts once before [mount]. The scope tracks them
  /// without UI listeners and releases them on [dispose].
  @protected
  @mustCallSuper
  List<Fact<Object?>> buildFacts() => const [];

  /// Called exactly once, immediately after the underlying scope is created.
  ///
  /// At this point, `_scope` is already active. If created via
  /// `parent.own(this)`, it is already attached to its parent.
  @protected
  void mount() {}

  /// Ensures the lazy scope has been created and [mount] called unless the
  /// object was disposed before first use.
  @protected
  void ensureMounted() {
    if (_scope == null && _disposedBeforeUse) return;
    _ensureScope();
  }

  Scope _ensureScope({Scope? initialParent}) {
    final existing = _scope;
    if (existing != null) {
      if (initialParent != null) existing.attachToParent(initialParent);
      return existing;
    }
    final created = Scope.delegate(
      label: scopeLabel,
      description: scopeDescription,
      owner: this,
    );
    _scope = created;
    if (_disposedBeforeUse ||
        (initialParent != null && !initialParent.isActive)) {
      _disposedBeforeUse = true;
      unawaited(Future<void>.sync(created.dispose));
      return created;
    }
    try {
      if (initialParent != null) created.attachToParent(initialParent);
      _registerFacts(created);
      mount();
      return created;
    } on Object {
      // Do not leave a partially initialized scope in the tree.
      unawaited(Future<void>.sync(created.dispose));
      rethrow;
    }
  }

  void _registerFacts(Scope scope) {
    final facts = buildFacts();
    for (final fact in facts) {
      scope.onDispose(fact.dispose);
    }
    for (final fact in facts) {
      fact.keepAlive();
    }
  }

  @override
  int get id => _ensureScope().id;

  @override
  String get label => _scope?.label ?? scopeLabel;

  @override
  String? get description => _scope?.description ?? scopeDescription;

  @override
  Scope? get parent => _scope?.parent;

  @override
  bool get isActive => _scope?.isActive ?? !_disposedBeforeUse;

  @override
  bool get isDisposed => _scope?.isDisposed ?? _disposedBeforeUse;

  @override
  List<Scope> get children => _scope?.children ?? const <Scope>[];

  @override
  int get subscriptionCount => _scope?.subscriptionCount ?? 0;

  @override
  int get timerCount => _scope?.timerCount ?? 0;

  @override
  int get listenableBindingCount => _scope?.listenableBindingCount ?? 0;

  @override
  int get disposeCallbackCount => _scope?.disposeCallbackCount ?? 0;

  @override
  List<EvidenceScopeBindingSnapshot> get bindings =>
      _scope?.bindings ?? const <EvidenceScopeBindingSnapshot>[];

  @override
  T own<T extends Scope>(T child) => _ensureScope().own<T>(child);

  @override
  void attachToParent(Scope parent) {
    _ensureScope(initialParent: parent);
  }

  @override
  void detachFromParent() => _scope?.detachFromParent();

  @override
  void addChild(Scope child) => _ensureScope().addChild(child);

  @override
  void removeChild(Scope child) => _scope?.removeChild(child);

  @override
  Scope child({String? label, String? description}) =>
      _ensureScope().child(label: label, description: description);

  @override
  void effectWhile(
    ValueListenable<bool> condition, {
    void Function()? enter,
    void Function()? exit,
    String? label,
  }) => _ensureScope().effectWhile(
    condition,
    enter: enter,
    exit: exit,
    label: label,
  );

  @override
  void effectWhilePresent<T extends Object>(
    ValueListenable<T?> source, {
    void Function(T value)? enter,
    void Function(T value)? exit,
    String? label,
  }) => _ensureScope().effectWhilePresent<T>(
    source,
    enter: enter,
    exit: exit,
    label: label,
  );

  @override
  void listenWhile<S>(
    ValueListenable<bool> condition,
    Stream<S> Function() stream,
    void Function(S data) onData, {
    void Function(Object error, StackTrace stackTrace)? onError,
    void Function()? onDone,
    String? label,
  }) => _ensureScope().listenWhile<S>(
    condition,
    stream,
    onData,
    onError: onError,
    onDone: onDone,
    label: label,
  );

  @override
  void listenWhilePresent<T extends Object, S>(
    ValueListenable<T?> source,
    Stream<S> Function(T value) stream,
    void Function(T value, S data) onData, {
    void Function(Object error, StackTrace stackTrace)? onError,
    void Function()? onDone,
    String? label,
  }) => _ensureScope().listenWhilePresent<T, S>(
    source,
    stream,
    onData,
    onError: onError,
    onDone: onDone,
    label: label,
  );

  @override
  void listenValueWhile<T>(
    ValueListenable<bool> condition,
    ValueListenable<T> source,
    void Function(T value) onChanged, {
    bool fireImmediately = false,
    String? label,
  }) => _ensureScope().listenValueWhile<T>(
    condition,
    source,
    onChanged,
    fireImmediately: fireImmediately,
    label: label,
  );

  @override
  void periodicWhile(
    ValueListenable<bool> condition,
    Duration duration,
    void Function() callback, {
    bool fireImmediately = false,
    String? label,
  }) => _ensureScope().periodicWhile(
    condition,
    duration,
    callback,
    fireImmediately: fireImmediately,
    label: label,
  );

  @override
  void delayWhile(
    ValueListenable<bool> condition,
    Duration duration,
    void Function() callback, {
    String? label,
  }) => _ensureScope().delayWhile(condition, duration, callback, label: label);

  @override
  void delayWhilePresent<T extends Object>(
    ValueListenable<T?> source,
    Duration? Function(T value) duration,
    void Function(T value) callback, {
    String? label,
  }) => _ensureScope().delayWhilePresent<T>(
    source,
    duration,
    callback,
    label: label,
  );

  @override
  void onChange<T>(
    ValueListenable<T> source,
    void Function(T previous, T current) handler, {
    String? label,
  }) => _ensureScope().onChange<T>(source, handler, label: label);

  @override
  void on<E>(
    EventChannel<E> channel,
    void Function(E event) handler, {
    String? label,
  }) => _ensureScope().on<E>(channel, handler, label: label);

  @override
  void prove<T>(
    CompositeFact<T> fact,
    T value, {
    String? reason,
    String? description,
  }) => _ensureScope().prove<T>(
    fact,
    value,
    reason: reason,
    description: description,
  );

  @override
  void derive<T>(
    CompositeFact<T> fact,
    T? Function(FactReader facts) compute, {
    String? reason,
    String? description,
  }) => _ensureScope().derive<T>(
    fact,
    compute,
    reason: reason,
    description: description,
  );

  @override
  void bind<S, T>(
    Stream<S> stream,
    MutableFact<T> target,
    T Function(S data) mapper, {
    void Function(Object error, StackTrace stackTrace)? onError,
    T Function()? onDone,
    String? label,
  }) => _ensureScope().bind<S, T>(
    stream,
    target,
    mapper,
    onError: onError,
    onDone: onDone,
    label: label,
  );

  @override
  void listen<S>(
    Stream<S> stream,
    void Function(S data) onData, {
    void Function(Object error, StackTrace stackTrace)? onError,
    void Function()? onDone,
    String? label,
  }) => _ensureScope().listen<S>(
    stream,
    onData,
    onError: onError,
    onDone: onDone,
    label: label,
  );

  @override
  void listenValue<T>(
    ValueListenable<T> source,
    void Function(T value) onChanged, {
    bool fireImmediately = false,
  }) => _ensureScope().listenValue<T>(
    source,
    onChanged,
    fireImmediately: fireImmediately,
  );

  @override
  Timer? periodic(Duration duration, void Function() callback) =>
      _ensureScope().periodic(duration, callback);

  @override
  Timer? delay(Duration duration, void Function() callback) =>
      _ensureScope().delay(duration, callback);

  @override
  Future<bool> wait(Duration duration, {Object? key}) =>
      _ensureScope().wait(duration, key: key);

  @override
  void cancelWait(Object key) => _scope?.cancelWait(key);

  @override
  Future<bool> waitUntil<T>(
    ValueListenable<T> source,
    bool Function(T) matches, {
    Duration? timeout,
    Object? key,
  }) => _ensureScope().waitUntil(source, matches, timeout: timeout, key: key);

  @override
  Future<bool> waitForEvent<T>(
    Stream<T> source,
    bool Function(T) matches, {
    Duration? timeout,
    Object? key,
    void Function(Object, StackTrace)? onError,
  }) => _ensureScope().waitForEvent(
    source,
    matches,
    timeout: timeout,
    key: key,
    onError: onError,
  );

  @override
  void onDispose(FutureOr<void> Function() callback) =>
      _ensureScope().onDispose(callback);

  @override
  void report(
    Object error,
    StackTrace stackTrace, {
    Map<String, Object?>? meta,
  }) => _ensureScope().report(error, stackTrace, meta: meta);

  @override
  FutureOr<void> dispose() {
    final existing = _scope;
    if (existing == null) {
      _disposedBeforeUse = true;
      return null;
    }
    return existing.dispose();
  }
}
