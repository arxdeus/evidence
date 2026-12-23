import 'package:evidence_devtools_extension/src/connection/timeline.dart';
import 'package:evidence_devtools_extension/src/heap/collector.dart';
import 'package:evidence_devtools_extension/src/heap/heap_session.dart';
import 'package:evidence_devtools_extension/src/heap/inspection.dart' as heap;
import 'package:evidence_devtools_extension/src/heap/snapshot.dart';
import 'package:evidence_devtools_extension/src/heap/snapshot_reader.dart'
    as heap;
import 'package:vm_service/vm_service.dart';

/// What the tab can ask an app.
abstract interface class AppConnection {
  /// Everything that evidence knows now, or `null` if the app does not use it.
  Future<Snapshot?> readSnapshot();

  /// Looks closely at one object. Returns `null` if it is gone.
  Future<heap.Inspection?> inspect(Collector collector, int id);

  /// The parts of an object from the last inspection.
  Future<List<heap.ObjectNode>> readParts(heap.ObjectNode node);

  /// The result of `toString` of an object from the last inspection.
  Future<String> readText(heap.ObjectNode node);

  /// The entries after the number [after], or `null` if the app has not enabled
  /// the timeline.
  Future<TimelinePage?> readTimeline({
    required int after,
    required bool stacks,
  });

  /// Lets go of the app.
  Future<void> close();
}

/// A connection to one isolate through the VM service.
final class VmConnection implements AppConnection {
  /// Connects to the isolate [_isolateId].
  VmConnection(this._service, this._isolateId);

  final VmService _service;
  final String _isolateId;

  /// Keeps the inspected object alive until the next inspection.
  HeapSession? _inspected;

  static const _timeline = 'ext.evidence.timeline';

  @override
  Future<Snapshot?> readSnapshot() async {
    final session = await HeapSession.open(_service, _isolateId);
    if (session == null) return null;
    try {
      return await heap.readSnapshot(session);
    } finally {
      await session.close();
    }
  }

  @override
  Future<heap.Inspection?> inspect(Collector collector, int id) async {
    await _release();
    final session = await HeapSession.open(_service, _isolateId);
    if (session == null) return null;
    _inspected = session;
    return await heap.inspect(session, collector, id);
  }

  @override
  Future<List<heap.ObjectNode>> readParts(heap.ObjectNode node) =>
      heap.readParts(_inspected!, node);

  @override
  Future<String> readText(heap.ObjectNode node) =>
      heap.readText(_inspected!, node);

  @override
  Future<TimelinePage?> readTimeline({
    required int after,
    required bool stacks,
  }) async {
    try {
      final response = await _service.callServiceExtension(
        _timeline,
        isolateId: _isolateId,
        args: {'after': '$after', 'stacks': '$stacks'},
      );
      return TimelinePage.fromJson(response.json!);
    } on RPCError catch (error) {
      if (error.code == RPCErrorKind.kMethodNotFound.code) return null;
      rethrow;
    }
  }

  @override
  Future<void> close() async {
    await _release();
    try {
      await _service.callServiceExtension(
        _timeline,
        isolateId: _isolateId,
        args: {'stop': 'true'},
      );
    } on RPCError {
      // The app has not enabled the timeline or is already gone.
    }
  }

  Future<void> _release() async {
    final session = _inspected;
    _inspected = null;
    await session?.close();
  }
}
