import 'dart:async';

import 'package:evidence/evidence.dart';
import 'package:evidence/inspector.dart';
import 'package:evidence/src/scope.dart' show OwnedItems;

import 'support.dart';

/// Whether nothing refers to the object from [create] any more.
Future<bool> _isCollected(Object Function() create) async {
  final reference = WeakReference(create());
  for (var i = 0; i < 100 && reference.target != null; i++) {
    // Fills the new space, which makes the collector run.
    List.generate(1000, (_) => List.filled(1000, i));
    await turn();
  }
  return reference.target == null;
}

/// Something heavy that callbacks capture and facts hold.
final class _Payload {
  void use(Object? _) {}
}

void main() {
  // Everything here outlives the objects under test.
  late Scope app;
  late Fact<Object?> source;
  late Event<Object?> event;
  late List<Object> kept;
  setUp(() {
    app = Scope();
    source = Fact(null, label: 'source');
    event = Event();
    kept = [];
  });
  tearDown(() => expect(kept, isNotNull));

  void collects(String name, Object Function() create) =>
      test(name, () async => expect(await _isCollected(create), isTrue));

  test('the check notices a reference', () async {
    final isCollected = await _isCollected(() {
      final payload = _Payload();
      source.addListener(() => payload.use(null));
      return payload;
    });
    expect(isCollected, isFalse);
    expect(source.hasListeners, isTrue);
  });

  group('a source forgets', () {
    collects('a rule that was only read', () {
      final rule = Fact.derived(() => source.value);
      expect(rule.value, isNull);
      return rule;
    });

    collects('a rule after its last listener', () {
      final rule = Fact.derived(() => source.value)
        ..addListener(event.hashCode.toString)
        ..removeListener(event.hashCode.toString);
      return rule;
    });

    collects('a rule that no longer reads it', () {
      final isUsed = Fact(true);
      final rule = Fact.derived(() => isUsed.value ? source.value : null)
        ..addListener(() {});
      isUsed.value = false;
      expect(source.hasListeners, isFalse);
      return rule;
    });

    collects('a rule that has failed', () {
      void ignore() {}
      final rule = Fact.derived<Object>(() {
        source.value;
        throw StateError('rule');
      })..addListener(ignore);
      source.value = 1;
      rule.removeListener(ignore);
      expect(errors, [isStateError, isStateError]);
      return rule;
    });
  });

  group('the inputs of a rule are forgotten if there are many', () {
    // The graph finds repeated reads of so many inputs with a shared set.
    List<Fact<int>> many() => [for (var i = 0; i < 100; i++) Fact(i)];
    int readTwice(List<Fact<int>> facts) =>
        [...facts, ...facts].fold(0, (sum, fact) => sum + fact.value);

    collects('after a read', () {
      final facts = many();
      expect(Fact.derived(() => readTwice(facts)).value, 9900);
      return facts.first;
    });

    collects('after the last listener', () {
      void ignore() {}
      final isWide = Fact(true);
      final facts = many();
      final rule = Fact.derived(() => isWide.value ? readTwice(facts) : 0)
        ..addListener(ignore);
      isWide.value = false;
      expect(facts.any((fact) => fact.hasListeners), isFalse);
      isWide.value = true;
      rule.removeListener(ignore);
      return facts.first;
    });

    collects('after a failure', () {
      final facts = many();
      final rule = Fact.derived<int>(
        () => throw StateError('${readTwice(facts)}'),
      );
      expect(() => rule.value, throwsStateError);
      return facts.first;
    });
  });

  collects('members of a cycle do not keep each other', () {
    void ignore() {}
    late final ValueListenable<Object?> second;
    final first = Fact.derived(() => [source.value, second.value]);
    second = Fact.derived(() => [source.value, first.value]);
    first
      ..addListener(ignore)
      ..removeListener(ignore);
    expect(errors, [isA<CyclicDerivationError>()]);
    expect(source.hasListeners, isFalse);
    return first;
  });

  collects('an inspector does not keep what it has seen', () {
    final inspector = Inspector()..install();
    addTearDown(inspector.uninstall);
    kept.add(inspector);
    final fact = Fact<Object?>(0)..value = _Payload();
    expect(inspector.trace, hasLength(1));
    return fact;
  });

  collects('a fact forgets its previous value', () {
    app
      ..keepAlive(Fact.derived(() => '${source.value}'.length))
      ..onChange(source, (_, _) {});
    return batch(() {
      final payload = _Payload();
      source
        ..value = payload
        ..value = 1;
      return payload;
    });
  });

  group('a scope that has ended leaves nothing', () {
    void leaves(String name, void Function(Scope scope, _Payload payload) use) {
      collects(name, () {
        final payload = _Payload();
        final scope = app.own(Scope());
        kept.add(scope);
        use(scope, payload);
        source.value = Object();
        event.emit(null);
        scope.dispose();
        expect([source.hasListeners, app.ownedCount], [false, 0]);
        return payload;
      });
    }

    leaves('of onChange', (scope, payload) {
      scope.onChange(source, (_, current) => payload.use(current));
    });
    leaves('of on', (scope, payload) => scope.on(event, payload.use));
    leaves('of listen', (scope, payload) {
      scope.listen(source.stream, payload.use);
    });
    leaves('of whenPresent', (scope, payload) {
      scope.whenPresent(source, (active, value) {
        active
          ..onDispose(() => payload.use(value))
          ..periodic(const Duration(hours: 1), () => payload.use(value))
          ..delay(const Duration(hours: 1), () => payload.use(value));
      });
    });
    leaves('of waitUntil', (scope, payload) {
      unawaited(
        scope.waitUntil(
          source,
          (value) => value == payload,
          timeout: const Duration(hours: 1),
        ),
      );
    });
    leaves('of a pipeline', (scope, payload) {
      for (final transformer in <EventTransformer<Object?, Object?>>[
        sequential(),
        concurrent(),
        droppable(),
        restartable(),
      ]) {
        final pipeline = scope.pipeline(transformer: transformer);
        kept.add(pipeline);
        for (var i = 0; i < 2; i++) {
          unawaited(pipeline.run<void>((_) async => payload.use(i)));
        }
      }
    });
  });

  collects('a finished task is forgotten by its pipeline', () {
    final payload = _Payload();
    final pipeline = app.pipeline(transformer: restartable());
    unawaited(pipeline.run<void>((_) async => payload.use(null)));
    return payload;
  });

  group('a pipeline forgets a canceled task that never ends', () {
    Future<void> hang(_Payload payload) async {
      await Completer<void>().future;
      payload.use(null);
    }

    // The caller that waits for the task must not stay either.
    void submit(Pipeline pipeline, _Payload payload) => unawaited(
      pipeline.run((_) => hang(payload)).then((_) => payload.use(null)),
    );

    collects('after its replacement', () {
      final payload = _Payload();
      final pipeline = app.pipeline(transformer: restartable());
      kept.add(pipeline);
      submit(pipeline, payload);
      submit(pipeline, _Payload());
      return payload;
    });

    collects('that was dropped', () {
      final payload = _Payload();
      final pipeline = app.pipeline(transformer: droppable());
      kept.add(pipeline);
      submit(pipeline, _Payload());
      submit(pipeline, payload);
      return payload;
    });
  });

  collects('a scope forgets a pipeline that was disposed by hand', () {
    final pipeline = app.pipeline(transformer: sequential());
    unawaited(pipeline.dispose());
    return pipeline;
  });

  collects('a scope forgets a fact that was disposed by hand', () {
    return app.own(Fact(0))..dispose();
  });

  group('a disposed fact that is still held forgets', () {
    Fact<Object?> held() {
      final fact = Fact<Object?>(0);
      kept.add(fact);
      return fact;
    }

    collects('its listener', () {
      final payload = _Payload();
      held()
        ..addListener(() => payload.use(null))
        ..value = 1
        ..dispose()
        ..addListener(() => payload.use(null));
      return payload;
    });

    collects('the listener of its stream', () {
      final payload = _Payload();
      final fact = held()..stream.listen(payload.use);
      fact.dispose();
      return payload;
    });

    collects('a rule with a listener', () {
      final fact = held();
      final rule = Fact.derived(() => fact.value)..addListener(() {});
      fact.dispose();
      return rule;
    });

    for (final (name, lost) in [('older', 0), ('newer', 2)]) {
      collects('a rule that is $name than one still in use', () {
        final fact = held();
        final rules = [
          for (var i = 0; i < 3; i++)
            Fact.derived(() => fact.value)..addListener(() {}),
        ];
        kept.add(rules[1]);
        fact.dispose();
        return rules[lost];
      });
    }

    collects('everything if its scope ends', () {
      final payload = _Payload();
      final screen = app.own(Scope());
      final fact = screen.fact(0)..addListener(() => payload.use(null));
      kept.add(fact);
      screen.dispose();
      return payload;
    });
  });

  group('a canceled subscription that is still held forgets', () {
    collects('its callback', () {
      final payload = _Payload();
      for (final stream in [source.stream, event.stream]) {
        final subscription = stream.listen(payload.use)..pause();
        source.value = Object();
        event.emit(payload);
        unawaited(subscription.cancel());
        kept.add(subscription);
      }
      return payload;
    });

    collects('its source', () {
      final fact = Fact(0);
      final subscription = fact.stream.listen(null);
      unawaited(subscription.cancel());
      kept.add(subscription);
      return fact;
    });
  });
}
