import 'package:evidence_devtools_extension/src/snapshot/collector.dart';
import 'package:evidence_devtools_extension/src/snapshot/heap_session.dart';
import 'package:evidence_devtools_extension/src/snapshot/snapshot.dart';
import 'package:vm_service/vm_service.dart';

/// Reads the state of evidence from [session].
///
/// The app needs no preparation. It pays only during the call: the VM stops it
/// while looking for the instances.
Future<Snapshot> readSnapshot(HeapSession session) async {
  final watch = Stopwatch()..start();
  final facts = await session.collect(Collector.facts);
  final events = await session.collect(Collector.events);
  final links = {
    for (final row in await session.collect(Collector.owned)) _id(row[0]): row,
    for (final row in await session.collect(Collector.synchronizations))
      if (row[1].isNotEmpty) _id(row[0]): row,
  };
  final scopes = await session.collect(Collector.scopes);
  final pipelines = await session.collect(Collector.pipelines);
  final fields = await _readFields(session);
  return Snapshot(
    facts: facts.map(_parseFact),
    events: events.map(_parseEvent),
    scopes: scopes.map((row) => _parseScope(row, links)),
    pipelines: pipelines.map(_parsePipeline),
    fields: fields,
    duration: watch.elapsed,
  );
}

/// Names what controllers hold after their fields, for example `Cart.items`.
Future<Map<int, String>> _readFields(HeapSession session) async {
  final controllers = await session.evaluate(
    '[for (final item in items) if (item.runtimeType != Scope) item]',
    libraryUri: Collector.scopes.libraryUri,
    scope: {'items': (await session.instancesOf(Collector.scopes)).id!},
  );
  final list = await session.load(controllers, count: _maxControllers);
  final instances = await Future.wait([
    for (final ref in list.elements ?? const <Object?>[])
      if (ref is InstanceRef) session.load(ref),
  ]);
  return {
    for (final instance in instances)
      for (final BoundField(:name, :value) in instance.fields ?? const [])
        if (value is InstanceRef && value.identityHashCode != 0)
          value.identityHashCode!: '${instance.classRef!.name}.$name',
  };
}

const _maxControllers = 200;

int _id(String text) => int.parse(text);

List<int> _ids(String text) => [
  if (text.isNotEmpty) ...text.split(',').map(_id),
];

String? _label(String text) => text.isEmpty ? null : text;

FactInfo _parseFact(List<String> row) => FactInfo(
  id: _id(row[0]),
  label: _label(row[1]),
  type: _argumentOf(row[2]),
  state: row[3] == '-1' ? null : RuleState(int.parse(row[3])),
  value: row[4],
  hasFailed: row[5] == 'true',
  inputs: _ids(row[6]),
  listenerCount: int.parse(row[7]),
  hasCustomEquality: row[8] == 'true',
);

EventInfo _parseEvent(List<String> row) => EventInfo(
  id: _id(row[0]),
  label: _label(row[1]),
  type: _argumentOf(row[2]),
  subscriptions: _ids(row[3]),
);

ScopeInfo _parseScope(List<String> row, Map<int, List<String>> links) =>
    ScopeInfo(
      id: _id(row[0]),
      type: row[1],
      isDisposed: row[2] == 'true',
      links: [
        for (final id in _ids(row[3]).reversed)
          if (links[id] case [_, final kind, final target, final type])
            LinkInfo(
              kind: LinkKind.values.asNameMap()[kind] ?? LinkKind.other,
              target: _id(target),
              type: type,
            ),
      ],
    );

PipelineInfo _parsePipeline(List<String> row) => PipelineInfo(
  id: _id(row[0]),
  isActive: row[1] == 'true',
  isClosing: row[2] == 'true',
  queued: int.parse(row[3]),
  running: int.parse(row[4]),
  canceled: int.parse(row[5]),
);

/// Returns `List<int>` for `Fact<List<int>>`.
String _argumentOf(String type) {
  final start = type.indexOf('<');
  return start < 0 ? type : type.substring(start + 1, type.length - 1);
}
