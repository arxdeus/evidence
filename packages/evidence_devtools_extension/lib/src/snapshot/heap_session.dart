import 'package:evidence_devtools_extension/src/snapshot/collector.dart';
import 'package:vm_service/vm_service.dart';

/// One look into the heap of an isolate.
///
/// An object id of the VM keeps its object alive. The ids of a session live in
/// a zone of their own, so that [close] lets go of everything at once.
final class HeapSession {
  HeapSession._(this._service, this._isolateId, this._zoneId, this._libraries);

  /// Opens a session, or returns `null` if the app does not use evidence.
  static Future<HeapSession?> open(
    VmService service,
    String isolateId, {
    int capacity = 4096,
  }) async {
    final isolate = await service.getIsolate(isolateId);
    final libraries = {
      for (final library in isolate.libraries ?? const <LibraryRef>[])
        library.uri!: library.id!,
    };
    if (!libraries.containsKey(Collector.facts.libraryUri)) return null;
    final zone = await service.createIdZone(
      isolateId,
      IdZoneBackingBufferKind.kRing,
      IdAssignmentPolicy.kReuseExisting,
      capacity: capacity,
    );
    return HeapSession._(service, isolateId, zone.id!, libraries);
  }

  final VmService _service;
  final String _isolateId;
  final String _zoneId;
  final Map<String, String> _libraries;
  final _instances = <String, Future<InstanceRef>>{};

  /// Releases all objects.
  Future<void> close() => _service.deleteIdZone(_isolateId, _zoneId);

  /// Describes all instances of the class of [collector], a list for each.
  Future<List<List<String>>> collect(Collector collector) async {
    final result = await evaluate(
      collector.expression,
      libraryUri: collector.libraryUri,
      scope: {'items': (await instancesOf(collector)).id!},
    );
    final text = await textOf(result);
    return [
      if (text.isNotEmpty)
        for (final row in text.split(rowSeparator)) row.split(columnSeparator),
    ];
  }

  /// A list with all reachable instances of the class of [collector].
  ///
  /// The VM walks through the whole heap for it, so the list is kept.
  Future<InstanceRef> instancesOf(Collector collector) =>
      _instances[collector.className] ??= _findInstances(collector);

  Future<InstanceRef> _findInstances(Collector collector) async {
    final library = await _service.getObject(
      _isolateId,
      _libraries[collector.classLibraryUri]!,
    );
    final type = (library as Library).classes!.firstWhere(
      (candidate) => candidate.name == collector.className,
    );
    return await _service.getInstancesAsList(
      _isolateId,
      type.id!,
      includeSubclasses: true,
      includeImplementers: true,
      idZoneId: _zoneId,
    );
  }

  /// Runs [expression] inside a library of the app.
  Future<InstanceRef> evaluate(
    String expression, {
    required String libraryUri,
    Map<String, String> scope = const {},
  }) => evaluateOn(_libraries[libraryUri]!, expression, scope: scope);

  /// Runs [expression] as a member of the object or library [targetId].
  Future<InstanceRef> evaluateOn(
    String targetId,
    String expression, {
    Map<String, String> scope = const {},
  }) async {
    final result = await _service.evaluate(
      _isolateId,
      targetId,
      expression,
      scope: scope,
      disableBreakpoints: true,
      idZoneId: _zoneId,
    );
    return switch (result) {
      InstanceRef() => result,
      ErrorRef(:final message) => throw HeapException(message ?? 'Failed'),
      _ => throw HeapException(result.type),
    };
  }

  /// The fields or the elements of [ref].
  Future<Instance> load(InstanceRef ref, {int? offset, int? count}) async {
    final object = await _service.getObject(
      _isolateId,
      ref.id!,
      offset: offset,
      count: count,
      idZoneId: _zoneId,
    );
    return object as Instance;
  }

  /// The whole text of [ref]. The reference holds only its beginning.
  Future<String> textOf(InstanceRef ref) async {
    if (ref.valueAsStringIsTruncated != true) return ref.valueAsString!;
    return (await load(ref)).valueAsString!;
  }

  /// The objects and variables that refer to [ref] directly.
  Future<List<InboundReference>> holdersOf(InstanceRef ref) async {
    final result = await _service.getInboundReferences(
      _isolateId,
      ref.id!,
      100,
      idZoneId: _zoneId,
    );
    return result.references ?? const [];
  }
}

/// The app could not be read.
final class HeapException implements Exception {
  /// Creates an exception with the answer of the VM.
  const HeapException(this.message);

  /// The answer of the VM.
  final String message;

  @override
  String toString() => message;
}
