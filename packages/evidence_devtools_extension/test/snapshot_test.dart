import 'package:evidence_devtools_extension/src/heap/collector.dart';
import 'package:evidence_devtools_extension/src/heap/heap_session.dart';
import 'package:evidence_devtools_extension/src/heap/inspection.dart';
import 'package:evidence_devtools_extension/src/heap/snapshot.dart';
import 'package:evidence_devtools_extension/src/heap/snapshot_reader.dart';
import 'package:flutter_test/flutter_test.dart';

import 'running_app.dart';

/// Inspects `test/app/shop.dart`, a real program that knows nothing of it.
void main() {
  late RunningApp app;
  late HeapSession session;
  late Snapshot snapshot;
  setUpAll(() async {
    app = await RunningApp.start('test/app/shop.dart');
    session = (await HeapSession.open(app.service, app.isolateId))!;
    snapshot = await readSnapshot(session);
  });
  tearDownAll(() async {
    await session.close();
    await app.stop();
  });

  FactInfo fact(String name) =>
      snapshot.facts.values.firstWhere((fact) => fact.name == name);
  ScopeInfo scope(String type) =>
      snapshot.scopes.values.firstWhere((scope) => scope.type == type);
  List<String?> names(Iterable<int> ids) => [
    for (final id in ids) snapshot.nameOf(id),
  ];

  test('finds every fact with its value', () {
    expect(
      {for (final fact in snapshot.facts.values) fact.name: fact.value},
      containsPair('items', 'List<String> (2)'),
    );
    expect(fact('Cart.count').value, '2');
    expect(fact('Cart.isEmpty').value, 'false');
    expect(fact('items').type, 'List<String>');
    expect(snapshot.facts, hasLength(68));
  });

  test('tells facts from rules and live rules from idle ones', () {
    expect(fact('items').isDerived, isFalse);
    expect(
      (fact('Cart.count').isDerived, fact('Cart.count').isLive),
      (
        true,
        true,
      ),
    );
    final lazy = fact('lazy');
    expect(
      (lazy.isLive, lazy.state!.isComputed, lazy.value),
      (
        false,
        false,
        '',
      ),
    );
  });

  test('shows the error of a failed rule', () {
    expect(fact('broken').hasFailed, isTrue);
    expect(fact('broken').value, 'Bad state: no price');
  });

  test('links rules in both directions', () {
    expect(names(fact('Cart.count').inputs), ['items']);
    expect(
      names(fact('Cart.count').readers),
      unorderedEquals(['Cart.isEmpty', 'sum']),
    );
    expect(names(fact('sum').inputs), ['Cart.count', 'items']);
    expect(fact('total').inputs, hasLength(60));
  });

  test('never calls code of the app', () {
    // `User.toString` throws.
    final user = snapshot.facts.values.firstWhere((f) => f.type == 'User?');
    expect(user.value, 'User');
  });

  test('knows who listens', () {
    expect(names(fact('items').observers), ['Cart']);
    expect(names(fact('Cart.isEmpty').observers), ['Scope']);
    final event = snapshot.events.values.single;
    expect((event.name, event.type), ('checkedOut', 'int'));
    expect(names(event.observers), ['Scope']);
  });

  test('builds the tree of scopes', () {
    final root = snapshot.rootScopes.single;
    expect(scope('Cart').parent, root.id);
    expect(root.links.map((link) => link.kind), [
      LinkKind.owns,
      LinkKind.listens,
      LinkKind.observes,
      LinkKind.calls,
    ]);
    expect(root.links.last.type, contains("'cancel'"));
    expect(root.isDisposed, isFalse);
  });

  test('lists the facts that a scope disposes', () {
    final owned = [
      for (final link in scope('Cart').links)
        if (link.kind == LinkKind.owns) link.target,
    ];
    expect(owned, contains(fact('items').id));
  });

  test('counts the tasks of a pipeline', () {
    final pipeline = snapshot.pipelines.values.single;
    expect((pipeline.queued, pipeline.running), (2, 1));
    expect(
      (pipeline.name, snapshot.nameOf(pipeline.owner!)),
      (
        'Cart.requests',
        'Cart',
      ),
    );
  });

  group('a closer look', () {
    Future<Inspection> look(String name) async =>
        (await inspect(session, Collector.facts, fact(name).id))!;

    test('opens a value', () async {
      final value = (await look('items')).value!;
      expect(value.text, 'List (2)');
      final parts = await readParts(session, value);
      expect(parts.map((part) => '${part.name} ${part.text}'), [
        "0 'tea'",
        "1 'milk'",
      ]);
      expect(await readText(session, value), '[tea, milk]');
    });

    test('finds the code of a rule', () async {
      final rule = (await look('Cart.count')).rule!;
      expect(rule.uri, endsWith('test/app/shop.dart'));
      expect(rule.line, isNotNull);
    });

    test('finds a listener of the app', () async {
      final listeners = (await look('broken')).listeners;
      expect(listeners.single.uri, endsWith('test/app/shop.dart'));
    });

    test('shows the error of a failed rule', () async {
      expect((await look('broken')).value!.text, 'StateError');
    });

    test('names the holder of a fact without a label', () async {
      final user = snapshot.facts.values.firstWhere((f) => f.type == 'User?');
      final inspection = await inspect(session, Collector.facts, user.id);
      expect(inspection!.holders, ['Session.user']);
    });

    test('opens a controller', () async {
      final cart = await inspect(session, Collector.scopes, scope('Cart').id);
      final parts = await readParts(session, cart!.value!);
      expect(
        parts.map((part) => part.name),
        containsAll(['items', 'count', 'requests']),
      );
    });

    test('notices that an object is gone', () async {
      expect(await inspect(session, Collector.facts, 1), isNull);
    });
  });
}
