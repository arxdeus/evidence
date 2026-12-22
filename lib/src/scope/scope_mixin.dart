part of 'package:evidence/src/scope/scope.dart';

/// A controller that owns a [Scope].
///
/// The constructor stays pure. The scope exists and [mount] runs once a parent
/// takes the controller with `parent.own(controller)`. A controller without a
/// parent gets a root of its own: `Scope().own(controller)`.
///
/// ```dart
/// final class CartController with ScopeMixin {
///   late final items = scope.source(<Item>[]);
///   late final isEmpty = scope.derived(() => items.value.isEmpty);
///
///   @override
///   String get scopeLabel => 'cart';
///
///   @override
///   void mount() {
///     super.mount();
///     scope.onChange(items, (_, current) => save(current));
///   }
/// }
/// ```
mixin ScopeMixin {
  Scope? _scope;

  /// A human-readable scope name for the inspector and tracing.
  String get scopeLabel;

  /// A brief description of this controller's responsibilities.
  String? get scopeDescription => null;

  /// The scope that holds this controller's facts and effects.
  ///
  /// Throws a [StateError] until a parent owns the controller, so create facts
  /// in `late final` fields and not in the constructor.
  @nonVirtual
  Scope get scope =>
      _scope ??
      (throw StateError(
        'Not mounted: $scopeLabel. Pass the controller to scope.own() first',
      ));

  /// Whether [scope] has been disposed. Still `false` in an override of
  /// [dispose] until it calls `super.dispose()`.
  @nonVirtual
  bool get isDisposed => _scope?.isDisposed ?? false;

  /// Starts the effects of this controller. Called once, by `own`.
  ///
  /// Facts are created on first use. To compute a rule before anyone listens
  /// to it, call [Fact.keepAlive] here.
  @protected
  @mustCallSuper
  void mount() {}

  /// Disposes [scope] and everything it owns.
  ///
  /// Override this to release anything else. Disposing the parent or [scope]
  /// itself runs the override too, and then ends the scope at once, even if the
  /// override fails or is still waiting for something.
  ///
  /// Call `super.dispose()` before the first `await`. Until then the controller
  /// is active, and disposing its parent would run the override again.
  ///
  /// A controller disposed before it is owned never mounts.
  @mustCallSuper
  FutureOr<void> dispose() {
    final scope = _scope ??= Scope(
      label: scopeLabel,
      description: scopeDescription,
    );
    // The override has already run, so the scope must not call it again.
    scope._resources?.disposeController = null;
    return scope.dispose();
  }
}

/// Ownership of controllers by a scope.
extension ScopeControllers on Scope {
  /// Mounts [controller] in a child of this scope and returns it.
  ///
  /// If this scope is no longer active, disposes [controller] instead. A
  /// disposed controller is returned unchanged. Throws a [StateError] if
  /// [controller] already has an owner.
  T own<T extends ScopeMixin>(T controller) {
    if (controller.isDisposed) return controller;
    if (controller._scope != null) {
      throw StateError('Already mounted: ${controller.scopeLabel}');
    }
    if (!isActive) {
      unawaited(
        Future<void>.sync(controller.dispose).catchError(_reportDisposal),
      );
      return controller;
    }
    final scope = controller._scope = child(
      label: controller.scopeLabel,
      description: controller.scopeDescription,
    );
    scope._owned.disposeController = controller.dispose;
    try {
      controller.mount();
    } on Object {
      // Do not leave a partially initialized scope in the tree.
      unawaited(Future<void>.sync(scope.dispose));
      rethrow;
    }
    return controller;
  }
}
