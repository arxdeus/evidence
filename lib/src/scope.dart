import 'dart:async';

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
///   late final query = fact('');
/// }
///
/// final search = app.own(SearchController());
/// ```
///
/// It owns its subscriptions, everything passed to [own], and the facts and
/// pipelines that it creates. It refers to them until it ends, so whatever
/// comes and goes needs a scope of its own.
///
/// Errors of cleanups go to the zone and do not stop the other cleanups.
mixin class Scope implements Disposable {
  /// The newest item, which leads to the older ones.
  Link? _newest;

  /// The place of this scope in its owner.
  Link? _place;
  bool _isDisposed = false;

  /// Whether this lifetime has ended.
  bool get isDisposed => _isDisposed;

  /// Ties [item] to this scope and returns it.
  ///
  /// A scope that has ended ends [item] at once. A scope passed as [item]
  /// leaves its previous owner.
  T own<T extends Disposable>(T item) {
    if (item is Ownable) {
      item._joinOwner(this);
    } else if (item is! Scope) {
      _Owned(item).join(this);
    } else if (!item._isDisposed) {
      item._place?.leave();
      item._place = _Owned(item)..join(this);
    }
    return item;
  }

  /// Runs [release] when this scope ends.
  void onDispose(void Function() release) => Release(release).join(this);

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
    _place?.leave();
    _place = null;
    for (var link = _newest; link != null; link = _newest) {
      link._close();
    }
  }
}

/// A piece of work in the list of a scope, which it can leave early.
///
/// A list of its own, because a set takes several times more memory and time.
abstract base class Link {
  Scope? _scope;
  Link? _newer;
  Link? _older;

  /// Whether the work goes on: its scope lives, and the link has not left it.
  bool get isActive => _scope?._isDisposed == false;

  /// Stops the work after this link has left the scope.
  @protected
  void end();

  /// Becomes the newest item of [scope], or ends at once if that has ended.
  void join(Scope scope) {
    if (scope._isDisposed) return _close();
    _scope = scope;
    _older = scope._newest?.._newer = this;
    scope._newest = this;
  }

  /// Leaves the scope without stopping the work.
  void leave() {
    final scope = _scope;
    if (scope == null) return;
    if (_newer case final newer?) {
      newer._older = _older;
    } else {
      scope._newest = _older;
    }
    _older?._newer = _newer;
    _scope = _newer = _older = null;
  }

  void _close() {
    leave();
    try {
      end();
    } on Object catch (error, stack) {
      Zone.current.handleUncaughtError(error, stack);
    }
  }
}

/// An item that leaves its owners when it ends before them.
///
/// Has no visible members, because they would show up in the public classes
/// that use it. A [Scope] has at most one owner and does this by itself.
mixin Ownable implements Disposable {
  static const _ended = <Link>[];

  /// The places in the owners, or [_ended]. Missing until there is an owner.
  ///
  /// One field for everything, because a program may have very many facts.
  List<Link>? _places;

  void _joinOwner(Scope owner) {
    if (hasEnded) return;
    final place = _Owned(this);
    (_places ??= []).add(place);
    place.join(owner);
  }
}

/// Lets an [Ownable] tell its owners that it has ended.
extension Ownership on Ownable {
  /// Whether [leaveOwners] was called.
  @pragma('vm:prefer-inline')
  bool get hasEnded => identical(_places, Ownable._ended);

  /// Leaves all owners for good.
  void leaveOwners() {
    final places = _places;
    _places = Ownable._ended;
    if (places == null) return;
    for (final place in places) {
      place.leave();
    }
  }
}

/// Runs a callback when the scope ends.
final class Release extends Link {
  /// Creates a link that ends with [_callback].
  Release(this._callback);

  final void Function() _callback;

  @override
  void end() => _callback();
}

final class _Owned extends Link {
  _Owned(this.item);

  final Disposable item;

  @override
  void end() {
    try {
      item.dispose();
    } finally {
      // An override may have failed before it reached `super.dispose()`.
      if (item case final Scope scope) scope._release();
    }
  }
}

/// What a scope would end now, for tests.
extension OwnedItems on Scope {
  /// The number of owned items.
  int get ownedCount {
    var count = 0;
    for (var link = _newest; link != null; link = link._older) {
      count++;
    }
    return count;
  }
}
