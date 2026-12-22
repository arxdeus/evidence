part of 'package:evidence/src/fact.dart';

/// A lightweight [StreamSubscription] implementation that wraps a
/// reactive source listener without using [StreamController].
///
/// The subscription is its own listener node. No extra allocation per listen.
class _ReactiveSubscription<T> extends _ListenerNode
    implements StreamSubscription<T> {
  _ReactiveSubscription(
    this._source,
    void Function(T)? onData,
    void Function()? onDone,
  ) : _onData = onData,
      _onDone = onDone,
      super(_noop) {
    if (_source._disposed) {
      onSourceDisposed();
      return;
    }

    callback = _handleData;
    _source._addListenerNode(this);
  }

  static void _noop() {}

  void Function(T)? _onData;
  void Function()? _onDone;

  bool _isCanceled = false;
  int _pauseCount = 0;
  final _ReactiveSource<T> _source;

  void _handleData() {
    if (!_isCanceled && _onData != null && _pauseCount == 0) {
      _onData!(_source.value);
    }
  }

  /// Called by the source when it is disposed.
  @override
  void onSourceDisposed() {
    if (_isCanceled) return;
    _isCanceled = true;
    _onDone?.call();
    _onDone = null;
    _onData = null;
  }

  @override
  Future<void> cancel() {
    if (!_isCanceled) {
      _isCanceled = true;
      _source._removeListenerNode(this);
      _onDone?.call();
      _onData = null;
      _onDone = null;
    }
    return const SynchronousFuture<void>(null);
  }

  @override
  void onData(void Function(T)? handleData) {
    _onData = handleData;
  }

  @override
  void onError(Function? handleError) {}

  @override
  void onDone(void Function()? handleDone) {
    _onDone = handleDone;
  }

  @override
  void pause([Future<void>? resumeSignal]) {
    _pauseCount++;
    if (resumeSignal != null) unawaited(resumeSignal.whenComplete(resume));
  }

  @override
  void resume() {
    if (_pauseCount > 0) _pauseCount--;
  }

  @override
  bool get isPaused => _pauseCount > 0;

  @override
  Future<E> asFuture<E>([E? futureValue]) {
    if (_isCanceled) return Future<E>.value(futureValue);
    final completer = Completer<E>();
    final previousOnDone = _onDone;
    _onDone = () {
      previousOnDone?.call();
      if (completer.isCompleted) return;
      _completeFuture(completer, futureValue);
    };
    return completer.future;
  }

  static void _completeFuture<E>(Completer<E> completer, E? value) {
    if (value case final E result) {
      completer.complete(result);
    } else {
      completer.completeError(ArgumentError.notNull('futureValue'));
    }
  }
}
