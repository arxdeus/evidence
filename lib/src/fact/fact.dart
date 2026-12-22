part of 'package:evidence/src/scope/scope.dart';

/// A read-only view of a value. Only [MutableFact] allows writes.
///
/// Reading [value] inside a rule automatically registers a dependency.
/// A rule and its inputs must belong to the same scope tree.
sealed class Fact<T> extends _ReactiveSource<T> implements Describable {
  Fact._({
    required this.scope,
    required String label,
    String? description,
    bool redactFromTrace = false,
    bool Function(T, T)? equality,
  }) : _profile = _FactProfile.label(label) {
    if (redactFromTrace) _status |= _redactedBit;
    if (description != null || equality != null) {
      _useDetails(
        _FactDetails<T>(label, description: description, equality: equality),
      );
    }
  }

  /// The scope that owns this fact's lifetime.
  final Scope scope;

  _FactProfile _profile;

  /// The next older fact owned by the same scope.
  Fact<Object?>? _nextOwned;

  late T _value;

  // Creating a fact creates the storage, so it always exists here.
  _ScopeGraph get _graph => scope._storage!.graph;

  @override
  String get label => _profile.label;
  @override
  String? get description => _details?.description;

  // The flag spares the common case a type test on every read and write.
  @pragma('vm:prefer-inline')
  _FactDetails<T>? get _details =>
      _status.hasFlag(_detailedBit) ? _loadDetails() : null;

  @pragma('vm:never-inline')
  _FactDetails<T>? _loadDetails() => _profile.details<T>();

  _FactDetails<T> _useDetails(_FactDetails<T> details) {
    _profile = _FactProfile.details(details);
    _status |= _detailedBit;
    return details;
  }

  /// A synchronous broadcast stream of changes. The current value is not
  /// emitted on subscription.
  Stream<T> get stream => _FactStream<T>(this);

  /// Whether the fact has released its listeners and inputs.
  bool get isDisposed => _disposed;

  /// Keeps a derived rule up to date without listeners, until disposal.
  void keepAlive() {}

  // What the inspector shows. Rules override these.
  String get _kind => 'source';
  bool get _isCurrent => true;
  _Failure? get _failure => null;
  String? get _missing => null;
  List<InputSnapshot> get _inputs => const [];
  List<CheckSnapshot> get _checks => const [];
  List<GroundSnapshot> get _grounds => const [];

  bool get _redacted => _status.hasFlag(_redactedBit);

  _FactDiagnostics get _diagnosed =>
      _details?.diagnostics ?? _attachDiagnostics();

  @override
  bool get _live => hasListeners;
  bool get _initialized => true;
  bool get _isPresent => _initialized && _failure == null && _present(_value);

  /// Whether this is the rule behind a ground, owned by its composite fact.
  bool get _private => _status.hasFlag(_privateBit);

  void _refresh() {}

  @override
  void _report(Object error, StackTrace stack) =>
      scope.report(error, stack, meta: {'fact': label});

  void _checkWrite() {
    final rule = _activeRule;
    if (rule == null || !identical(rule._graph, _graph)) return;
    throw StateError('Cannot mutate a fact while computing a derived value');
  }

  @override
  void _activate() {}
  @override
  void _deactivate() {}

  void _register() {
    scope._requireActive();
    if (!_private) scope._ownStorage.add(this);
    if (scope._graph.diagnostics.isEnabled) _attachDiagnostics();
  }

  _FactDiagnostics _attachDiagnostics() {
    final details = _details ?? _useDetails(_FactDetails<T>(label));
    return details.diagnostics = _FactDiagnostics(this);
  }

  @pragma('vm:prefer-inline')
  bool _same(T a, T b) {
    if (_status.hasFlag(_detailedBit)) return _sameByDetails(a, b);
    return identical(a, b) || a == b;
  }

  @pragma('vm:never-inline')
  bool _sameByDetails(T a, T b) {
    final equality = _details?.equality;
    if (equality != null) return equality(a, b);
    return identical(a, b) || a == b;
  }

  /// Identifies the current value for change detection in dependent rules.
  @pragma('vm:prefer-inline')
  Object? get _observation {
    if (_status.hasFlag(_detailedBit | _failedBit)) return _observeByDetails();
    return _value;
  }

  @pragma('vm:never-inline')
  Object? _observeByDetails() {
    if (_failure case final failure?) return failure;
    return switch (_details) {
      _FactDetails<T>(equality: _?, :final change) => change,
      _ => _value,
    };
  }

  // Every write must go through here to invalidate the change token.
  @pragma('vm:prefer-inline')
  void _storeValue(T value) {
    _value = value;
    if (_status.hasFlag(_detailedBit)) _details?.invalidateChange();
  }

  @pragma('vm:prefer-inline')
  void _record(Object? oldValue, T newValue) {
    if (_status.hasFlag(_detailedBit)) {
      _details?.diagnostics?.record(oldValue, newValue);
    }
  }

  // Use the source itself as the queue entry. Remember the first old value
  // so a batch that returns to the original value emits nothing.
  @pragma('vm:prefer-inline')
  void _deferToBatch(T? previous) {
    final list = _listenerList!;
    if (list.publication != _Publication.none) {
      if (list.publication == _Publication.pending) {
        list.publication = _Publication.coalesced;
      }
      return;
    }
    list.publication = _Publication.pending;
    list.before = previous;
    if (_status.hasFlag(_inBatchBit)) return;
    _status |= _inBatchBit;
    _graph.batch.queueListeners(this);
  }

  void _publishChange() {
    final list = _listenerList;
    if (list == null || list.publication == _Publication.none) return;
    final coalesced = list.publication == _Publication.coalesced;
    final before = list.before;
    list.cancelPublication();
    // There is no value to read. Listeners will hear of the recovery.
    if (_status.hasFlag(_failedBit)) return;
    if (coalesced && _isRestored(before)) return;
    _notifyListeners();
  }

  /// Whether several writes have led back to the value [before] them.
  bool _isRestored(T? before) {
    try {
      if (before case final T initial) return _same(initial, _value);
    } on Object catch (error, stack) {
      // A custom comparator failed.
      _report(error, stack);
    }
    return false;
  }

  /// Releases listeners and dependencies. The last value stays readable.
  @override
  void dispose() {
    if (_disposed) return;
    if (!_private) scope._storage!.remove(this);
    _cancelPublication();
    super.dispose();
  }
}

/// The label of a fact, or its [_FactDetails] if it has any other settings.
///
/// Most facts have only a label. Sharing one field keeps each of them 16 bytes
/// smaller, and the constructors admit nothing but these two types.
extension type const _FactProfile._(Object _data) {
  const _FactProfile.label(String label) : this._(label);
  const _FactProfile.details(_FactDetails<Object?> details) : this._(details);

  String get label => switch (_data) {
    final _FactDetails<Object?> details => details.label,
    final label => '$label',
  };

  _FactDetails<T>? details<T>() => switch (_data) {
    final _FactDetails<T> details => details,
    _ => null,
  };
}

/// Settings of a fact with a description, a custom comparator or diagnostics.
final class _FactDetails<T> {
  _FactDetails(this.label, {this.description, this.equality});

  final String label;
  final String? description;
  final bool Function(T, T)? equality;

  _FactDiagnostics? diagnostics;

  // With a custom comparator, writing the same object can count as a change.
  // Dependents then compare this token instead of the value itself.
  _ChangeToken? _change;

  _ChangeToken get change => _change ??= _ChangeToken();
  void invalidateChange() => _change = null;
}

/// Identifies one committed value of a fact with a custom comparator.
final class _ChangeToken {}

// Flags share one integer per fact, so hot paths need a single load.

// Any source.
const int _disposedBit = 1 << 0;
const int _notifyingBit = 1 << 1;
const int _inBatchBit = 1 << 2;
const int _pruneBit = 1 << 3;
const int _redactedBit = 1 << 4;
const int _detailedBit = 1 << 5;
const int _privateBit = 1 << 6;

// Rules only.
const int _dirtyBit = 1 << 7;
const int _runningBit = 1 << 8;
const int _forceBit = 1 << 9;
const int _hasValueBit = 1 << 10;
const int _keepAliveBit = 1 << 11;
const int _queuedBit = 1 << 12;
const int _indexedBit = 1 << 13;
const int _failedBit = 1 << 14;

extension _StatusFlags on int {
  /// Whether any bit of [flags] is set.
  @pragma('vm:prefer-inline')
  bool hasFlag(int flags) => (this & flags) != 0;
}
