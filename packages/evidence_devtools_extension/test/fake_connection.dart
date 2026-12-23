import 'dart:async';

import 'package:evidence_devtools_extension/src/connection/app_connection.dart';
import 'package:evidence_devtools_extension/src/connection/timeline.dart';
import 'package:evidence_devtools_extension/src/heap/collector.dart';
import 'package:evidence_devtools_extension/src/heap/inspection.dart';
import 'package:evidence_devtools_extension/src/heap/snapshot.dart';

/// An app that answers whatever a test needs.
final class FakeConnection implements AppConnection {
  Snapshot? snapshot = shop();
  Inspection? inspection = const Inspection(
    value: ObjectNode('value', 'tea'),
    rule: CodeLocation('<anonymous closure>', 'package:shop/cart.dart', 12),
    holders: ['Session.user'],
  );
  Object? failure;

  /// The recorded entries, or `null` if the timeline is not enabled.
  List<TimelineEntry>? entries;
  int created = 0;

  int snapshotReads = 0;
  final inspected = <int>[];
  bool isClosed = false;

  @override
  Future<Snapshot?> readSnapshot() async {
    snapshotReads++;
    if (failure case final failure?) throw Exception(failure);
    return snapshot;
  }

  @override
  Future<Inspection?> inspect(Collector collector, int id) async {
    inspected.add(id);
    return inspection;
  }

  @override
  Future<List<ObjectNode>> readParts(ObjectNode node) async => const [
    ObjectNode('name', 'Ann'),
  ];

  @override
  Future<String> readText(ObjectNode node) async => 'User(Ann)';

  @override
  Future<TimelinePage?> readTimeline({
    required int after,
    required bool stacks,
  }) async {
    final entries = this.entries;
    if (entries == null) return null;
    return TimelinePage(
      last: entries.isEmpty ? 0 : entries.last.number,
      created: created,
      entries: [
        for (final entry in entries)
          if (entry.number > after) entry,
      ],
    );
  }

  @override
  Future<void> close() async => isClosed = true;
}

/// A small shop: `items` -> `count` -> `isEmpty`, and a rule that has failed.
Snapshot shop({Duration duration = Duration.zero}) => Snapshot(
  duration: duration,
  facts: [
    newFact(1, 'items', type: 'List<String>', value: 'List<String> (2)'),
    newFact(2, null, state: 7, value: '2', inputs: [1]),
    newFact(3, 'isEmpty', type: 'bool', state: 7, value: 'false', inputs: [2]),
    newFact(4, 'broken', state: 7, value: 'Bad state: no', hasFailed: true),
    newFact(5, 'lazy', state: 0, value: '', inputs: [2]),
    newFact(11, 'unread', state: 1, value: '9'),
  ],
  events: [
    EventInfo(id: 6, label: 'checkedOut', type: 'int', subscriptions: [60]),
  ],
  scopes: [
    ScopeInfo(
      id: 7,
      type: 'Scope',
      isDisposed: false,
      links: const [
        LinkInfo(kind: LinkKind.owns, target: 8, type: 'Cart'),
        LinkInfo(kind: LinkKind.listens, target: 60, type: 'Subscription'),
        LinkInfo(kind: LinkKind.observes, target: 3, type: '_DerivedFact'),
        LinkInfo(kind: LinkKind.calls, target: 0, type: "Function 'cancel'"),
      ],
    ),
    ScopeInfo(
      id: 8,
      type: 'Cart',
      isDisposed: false,
      links: const [
        LinkInfo(kind: LinkKind.owns, target: 9, type: 'Pipeline'),
      ],
    ),
    ScopeInfo(id: 10, type: 'OldCart', isDisposed: true, links: const []),
  ],
  pipelines: [
    PipelineInfo(
      id: 9,
      isActive: true,
      isClosing: false,
      queued: 2,
      running: 1,
      canceled: 0,
    ),
  ],
  fields: const {2: 'Cart.count', 9: 'Cart.requests'},
);

FactInfo newFact(
  int id,
  String? label, {
  String type = 'int',
  int? state,
  String value = '0',
  bool hasFailed = false,
  List<int> inputs = const [],
}) => FactInfo(
  id: id,
  label: label,
  type: type,
  state: state == null ? null : RuleState(state),
  value: value,
  hasFailed: hasFailed,
  inputs: inputs,
  listenerCount: 0,
  hasCustomEquality: false,
);

TimelineEntry newEntry(
  int number, {
  int id = 1,
  EntryKind kind = EntryKind.write,
  String after = '1',
  List<String> frames = const [],
}) => TimelineEntry(
  number: number,
  time: DateTime(2026, 1, 1, 12, 0, number),
  kind: kind,
  id: id,
  type: 'Fact<int>',
  before: kind == EntryKind.event ? null : '0',
  after: after,
  frames: frames,
);
