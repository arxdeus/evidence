import 'dart:async';

import 'package:evidence/evidence.dart';
import 'package:evidence/inspector.dart';
import 'package:test/test.dart';

import 'support.dart';

void main() {
  late Scope scope;
  late Event<int> event;
  late List<String> log;
  late List<Object> errors;
  setUp(() {
    log = [];
    errors = [];
    scope = Scope(errorReporter: (error, _, {meta}) => errors.add(error));
    event = scope.event<int>();
  });

  StreamSubscription<int> listen(String name, [void Function(int)? then]) =>
      event.stream.listen((n) {
        log.add('$name$n');
        then?.call(n);
      }, onDone: () => log.add('$name.'));

  test('emit is synchronous, ordered and keeps equal events', () {
    event.emit(0);
    listen('a');
    listen('b');
    event
      ..emit(1)
      ..emit(1);
    expect(log, ['a1', 'b1', 'a1', 'b1']);
  });

  group('during delivery', () {
    test('an added listener starts with the next event', () {
      var added = false;
      listen('a', (_) {
        if (!added) listen('b');
        added = true;
      });
      event.emit(1);
      expect(log, ['a1']);
      event.emit(2);
      expect(log, ['a1', 'a2', 'b2']);
    });

    test('a listener may cancel itself', () {
      late StreamSubscription<int> self;
      self = listen('a', (_) => self.cancel());
      listen('b');
      event
        ..emit(1)
        ..emit(2);
      expect(log, ['a1', 'b1', 'b2']);
    });

    test('a canceled listener is skipped wherever it stands', () {
      late StreamSubscription<int> next;
      late StreamSubscription<int> last;
      listen('a', (_) {
        next.cancel();
        last.cancel();
      });
      next = listen('b');
      listen('c');
      last = listen('d');
      event
        ..emit(1)
        ..emit(2);
      expect(log, ['a1', 'c1', 'a2', 'c2']);
    });

    test('a listener added after canceling the last one still waits', () {
      late StreamSubscription<int> last;
      var replaced = false;
      listen('a', (_) {
        if (replaced) return;
        replaced = true;
        last.cancel();
        listen('d');
      });
      listen('b');
      last = listen('c');
      event
        ..emit(1)
        ..emit(2);
      expect(log, ['a1', 'b1', 'a2', 'b2', 'd2']);
    });

    test('a paused listener gets the event after it resumes', () async {
      late StreamSubscription<int> second;
      listen('a', (n) {
        if (n == 1) second.pause();
      });
      second = listen('b');
      event
        ..emit(1)
        ..emit(2);
      expect(log, ['a1', 'a2']);

      second.resume();
      event.emit(3);
      await turn();
      expect(log.where((entry) => entry.startsWith('b')), ['b1', 'b2', 'b3']);
      await second.cancel();
    });

    test('dispose lets the event finish and then closes listeners', () {
      listen('a', (_) => event.dispose());
      listen('b');
      event
        ..emit(1)
        ..emit(2);
      expect(log, ['a1', 'b1', 'a.', 'b.']);
    });

    test('a nested emit throws and does not break delivery', () {
      listen('a', (n) {
        if (n > 1) return;
        expect(() => event.emit(9), throwsStateError);
      });
      listen('b');
      event
        ..emit(1)
        ..emit(2);
      expect(log, ['a1', 'b1', 'a2', 'b2']);
      expect(errors, isEmpty);
    });

    test('a failing listener is reported and others still run', () {
      listen('a', (_) => throw StateError('listener'));
      listen('b');
      event
        ..emit(1)
        ..emit(2);
      expect(log, ['a1', 'b1', 'a2', 'b2']);
      expect(errors, [isStateError, isStateError]);
    });
  });

  group('after a pause', () {
    test('a callback can pause again between held events', () async {
      late StreamSubscription<int> subscription;
      subscription = listen('a', (_) => subscription.pause());
      subscription.pause();
      event
        ..emit(1)
        ..emit(2);
      subscription.resume();
      await turn();
      expect(log, ['a1']);
      subscription.resume();
      await turn();
      expect(log, ['a1', 'a2']);
      await subscription.cancel();
    });

    test('held events arrive before the end of the stream', () async {
      final subscription = listen('a')..pause();
      event
        ..emit(1)
        ..dispose();
      expect(log, isEmpty);
      subscription.resume();
      await turn();
      expect(log, ['a1', 'a.']);
      await subscription.cancel();
    });

    test('canceling drops the held events', () async {
      final subscription = listen('a')..pause();
      event.emit(1);
      subscription.resume();
      await subscription.cancel();
      await turn();
      expect(log, isEmpty);
    });
  });

  test('a listener that arrives after disposal is closed', () async {
    event.dispose();
    listen('a');
    await turn();
    expect(log, ['a.']);
  });

  test('disposing the scope closes the event', () {
    listen('a');
    scope.dispose();
    event.emit(1);
    expect(log, ['a.']);
  });

  test('scope.on ends with the listening scope', () {
    final branch = scope.child()
      ..on(event, (n) {
        log.add('on$n');
        if (n == 2) throw StateError('handler');
      });
    event
      ..emit(1)
      ..emit(2);
    branch.dispose();
    event.emit(3);
    expect(log, ['on1', 'on2']);
    expect(errors, [isStateError]);
  });

  test('trace records the source and hides redacted payloads', () {
    final traced = Scope(diagnostics: const Diagnostics.full());
    traced.event<String>(label: 'open').emit('shown', source: 'button');
    traced
        .event<String>(label: 'secret', redactFromTrace: true)
        .emit('password');
    final entries = traced.trace.entries.where(
      (entry) => entry.kind == TraceEntryKind.eventEmitted,
    );
    expect(
      [for (final e in entries) (e.label, e.detail, e.ownerLabel)],
      [('open', 'shown', 'button'), ('secret', '<redacted>', null)],
    );
  });
}
