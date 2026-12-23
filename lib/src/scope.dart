import 'dart:async';
import 'dart:collection';

import 'package:meta/meta.dart';

/// Something that works on its own and has to be stopped.
abstract interface class Disposable {
  /// Stops the work. A repeated call has no effect.
  void dispose();
}

/// A lifetime. Ends everything it owns, newest first.
///
/// A controller is a scope itself and starts its work in the constructor:
///
/// ```dart
/// final class SearchController with Scope {
///   SearchController() {
///     onChange(query, (_, text) => search(text));
///   }
///
///   final query = MutableFact('');
/// }
///
/// final search = app.own(SearchController());
/// ```
///
/// Errors of cleanups go to the zone and do not stop the other cleanups.
mixin class Scope implements Disposable {
  LinkedHashSet<Disposable>? _owned;
  Scope? _parent;
  bool _isDisposed = false;

  /// Whether this lifetime has ended.
  bool get isDisposed => _isDisposed;

  /// Ties [item] to this scope and returns it.
  ///
  /// A scope that has ended ends [item] at once. A scope passed as [item]
  /// leaves its previous owner.
  T own<T extends Disposable>(T item) {
    if (_isDisposed) {
      _end(item);
      return item;
    }
    if (item case final Scope child) {
      if (child._isDisposed) return item;
      child._leaveParent();
      child._parent = this;
    }
    (_owned ??= LinkedHashSet.identity()).add(item);
    return item;
  }

  /// Runs [release] when this scope ends.
  void onDispose(void Function() release) => own(Release(this, release));

  /// Ends this scope and everything it owns.
  ///
  /// An override runs when the owner ends too. It should call
  /// `super.dispose()`, but its scope ends with the owner even if it does not.
  @override
  @mustCallSuper
  void dispose() => _release();

  void _release() {
    if (_isDisposed) return;
    _isDisposed = true;
    _leaveParent();
    final items = [...?_owned].reversed;
    _owned = null;
    items.forEach(_end);
  }

  void _leaveParent() {
    _parent?._owned?.remove(this);
    _parent = null;
  }

  static void _end(Disposable item) {
    try {
      item.dispose();
    } on Object catch (error, stack) {
      Zone.current.handleUncaughtError(error, stack);
    }
    // An override may have failed before it reached `super.dispose()`.
    if (item case final Scope scope) scope._release();
  }
}

/// A callback that can also run and leave its scope earlier.
final class Release implements Disposable {
  /// Creates a callback that [_scope] has to own.
  Release(this._scope, this._callback);

  final Scope _scope;
  void Function()? _callback;

  @override
  void dispose() {
    final callback = _callback;
    _callback = null;
    _scope._owned?.remove(this);
    callback?.call();
  }
}

/// What a scope would end now, for tests.
extension OwnedItems on Scope {
  /// The owned items, oldest first.
  List<Disposable> get owned => [...?_owned];
}
