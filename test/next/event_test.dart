import 'dart:async';

import 'package:evidence/src/next/evidence.dart';

import 'support.dart';

void main() {
  late Event<int> event;
  late List<String> log;
  setUp(() {
    log = [];
    event = Event();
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

    test('canceling drops the held events', () async {
      final subscription = listen('a')..pause();
      event.emit(1);
      subscription.resume();
      await subscription.cancel();
      await turn();
      expect(log, isEmpty);
    });
  });
}
