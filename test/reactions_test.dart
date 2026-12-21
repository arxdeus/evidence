import 'dart:async';

import 'package:evidence/evidence.dart';

void check(bool ok, String message) {
  if (!ok) throw StateError(message);
}

Future<void> main() async {
  Evidence.configure(diagnostics: const Diagnostics.full());
  await present();
  await gated();
  await errors();
}

Future<void> present() async {
  final scope = Scope(label: 'private');
  final key = Fact.absent<bool>(redactFromTrace: true);
  final log = <String>[];
  scope.effectWhilePresent(
    key,
    enter: (v) => log.add('+$v'),
    exit: (v) => log.add('-$v'),
  );
  final off = StreamController<int>.broadcast(sync: true);
  final on = StreamController<int>.broadcast(sync: true);
  scope.listenWhilePresent(
    key,
    (v) => v ? on.stream : off.stream,
    (v, n) => log.add('$v:$n'),
  );
  scope.delayWhilePresent(key, (_) => Duration.zero, (v) => log.add('tick:$v'));
  check(
    log.isEmpty && scope.subscriptionCount == 0,
    'Null activated a reaction',
  );

  key.value = false;
  off.add(1);
  key.value = true;
  check(
    !off.hasListener && on.hasListener && scope.subscriptionCount == 1,
    'Stream not replaced',
  );
  off.add(2);
  on.add(3);

  await Future<void>.delayed(Duration.zero);
  key.value = null;
  check(
    !on.hasListener && scope.timerCount == 0,
    'Null did not release resources',
  );
  check(
    log.join(',') == '+false,false:1,-false,+true,true:3,tick:true,-true',
    'Transitions: $log',
  );

  final entries = TraceLog.global.entries.where(
    (e) =>
        e.ownerLabel == 'private' && e.kind == TraceEntryKind.reactionEntered,
  );
  check(
    entries.length == 6 && entries.every((e) => e.detail == '<redacted>'),
    'Missing or unredacted reaction',
  );

  await scope.dispose();
  await off.close();
  await on.close();
  key.dispose();
}

Future<void> gated() async {
  final scope = Scope(label: 'gated');
  final active = Fact.source(false);
  final log = <String>[];
  scope.effectWhile(
    active,
    enter: () => log.add('+'),
    exit: () => log.add('-'),
  );
  final bus = StreamController<int>.broadcast(sync: true);
  scope.listenWhile(active, () => bus.stream, (n) => log.add('s$n'));
  final value = Fact.source(1);
  scope.listenValueWhile(
    active,
    value,
    (n) => log.add('v$n'),
    fireImmediately: true,
  );
  scope.periodicWhile(
    active,
    const Duration(days: 1),
    () => log.add('p'),
    fireImmediately: true,
  );
  scope.delayWhile(active, Duration.zero, () => log.add('d'));

  active.value = true;
  check(scope.timerCount == 2, 'Timers not armed');
  bus.add(1);
  value.value = 2;
  active.value = false;
  check(scope.timerCount == 0 && !bus.hasListener, 'Resources survived exit');

  value.value = 3;
  bus.add(2);

  active.value = true;

  await Future<void>.delayed(Duration.zero);
  check(scope.timerCount == 1, 'Delay did not release its timer');

  await scope.dispose();
  check(
    !bus.hasListener && scope.timerCount == 0,
    'Resources survived disposal',
  );
  check(log.join(',') == '+,v1,p,s1,v2,-,+,v3,p,d,-', 'Gated callbacks: $log');
  await bus.close();
  active.dispose();
  value.dispose();
}

Future<void> errors() async {
  final reports = <String>[];
  final scope = Scope(
    label: 'errors',
    errorReporter: (error, stack, {meta}) {
      final label = meta?['reaction'] ?? meta?['subscription'];
      reports.add('$label:${meta?['phase']}');
    },
  );

  final active = Fact.source(true);
  final key = Fact.source<bool?>(false);
  Never fail() => throw StateError('callback');
  scope.effectWhile(active, enter: fail, exit: fail, label: 'effect');
  scope.listenWhile<int>(active, fail, (_) {}, label: 'stream');
  scope.delayWhilePresent(key, (_) => fail(), (_) {}, label: 'timer');
  active.value = false;
  check(
    reports.join(',') == 'effect:enter,stream:null,timer:duration,effect:exit',
    'Error metadata: $reports',
  );

  await scope.dispose();
  active.dispose();
  key.dispose();
}
