import 'package:evidence/evidence.dart';
import 'package:evidence/inspector.dart';
import 'package:evidence/src/observer.dart';
import 'package:evidence_devtools/src/describe.dart';
import 'package:evidence_devtools/src/recorder.dart';
import 'package:test/test.dart';

final class _Broken {
  @override
  String toString() => throw StateError('toString');
}

void main() {
  late Recorder recorder;
  setUp(() => recorder = Recorder());
  tearDown(() => recorder.stop());

  List<Map<String, Object?>> read({int after = 0, bool stacks = false}) =>
      (recorder.read(after: after, stacks: stacks)['entries']! as List).cast();

  String line(Map<String, Object?> entry) {
    final {'number': number, 'kind': kind, 'after': after} = entry;
    return '$number $kind ${entry['label']}: ${entry['before']} -> $after';
  }

  List<String> lines() => read().map(line).toList();

  test('observes nothing before the first read', () {
    expect(Observer.current, isNull);
    Fact(1).value = 2;
    expect(lines(), isEmpty);
    expect(Observer.current, same(recorder));
  });

  test('records writes, rules and events in order', () {
    read();
    final count = Fact(1, label: 'count');
    final next = Fact.derived(() => count.value + 1, label: 'next');
    Scope().keepAlive(next);
    count.value = 2;
    Event<String>(label: 'open').emit('door');
    expect(lines(), [
      '1 write count: 1 -> 2',
      '2 rule next: 2 -> 3',
      "3 event open: null -> 'door'",
    ]);
    expect(recorder.read()['created'], 3);
  });

  test('returns only what is new, but forgets nothing', () {
    read();
    final count = Fact(0)
      ..value = 1
      ..value = 2;
    expect(read(after: 1).single['number'], 2);
    expect(read(), hasLength(2));
    count.value = 3;
    expect(read(after: 2).single['after'], '3');
  });

  test('is bounded', () {
    recorder = Recorder(capacity: 2)..read();
    final count = Fact(0);
    for (var i = 1; i < 6; i++) {
      count.value = i;
    }
    expect([for (final entry in read()) entry['number']], [4, 5]);
    expect(recorder.read()['last'], 5);
  });

  test('knows where a write comes from, if asked', () {
    read();
    final count = Fact(0)..value = 1;
    expect(read().single, isNot(contains('stack')));
    read(stacks: true);
    count.value = 2;
    expect(read(after: 1).single['stack'], contains('recorder_test.dart'));
  });

  test('stops without readers and forgets everything', () async {
    recorder = Recorder(patience: const Duration(milliseconds: 20))..read();
    Fact(1).value = 2;
    expect(recorder.isRecording, isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect((recorder.isRecording, Observer.current), (false, null));
    expect(lines(), isEmpty);
  });

  group('beside an inspector of the app', () {
    late Inspector inspector;
    setUp(() => inspector = Inspector()..install());
    tearDown(() => inspector.uninstall());

    test('passes everything on and gives the place back', () {
      read();
      Fact(1).value = 2;
      expect((read().length, inspector.trace.length), (1, 1));
      recorder.stop();
      expect(Observer.current, same(inspector));
    });

    test('returns after an inspector has replaced it', () {
      read();
      final later = Inspector()..install();
      read();
      Fact(1).value = 2;
      expect((read().length, later.trace.length), (1, 1));
      recorder.stop();
      expect(Observer.current, same(later));
      later.uninstall();
    });
  });

  group('a description', () {
    test('is short', () {
      expect(describe([1, 2, 3]), '[1, 2, 3]');
      expect(describe(List.filled(9, 0)), '[0, 0, 0, 0, 0, and 4 more]');
      expect(describe({'a': 1}), '{a: 1}');
      expect(describe('x' * 1000).length, lessThan(310));
    });

    test('survives a broken toString', () {
      expect(describe(_Broken()), contains('toString failed'));
    });

    test('adds no inputs to the running rule', () {
      final hidden = Fact(1);
      final rule = Fact.derived(() => describe(_Reading(hidden)))..value;
      hidden.value = 2;
      expect(rule.value, '1', reason: 'the rule has not read the fact');
    });
  });
}

final class _Reading {
  _Reading(this.fact);

  final Fact<int> fact;

  @override
  String toString() => '${fact.value}';
}
