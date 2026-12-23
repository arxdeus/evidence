// Compile with `dart compile exe benchmark/graph.dart -o build/graph`.
// Run without arguments for throughput, or with `pairs`, `kept` or `scopes` in
// a fresh process for a coarse resident-memory comparison on the same host.
import 'dart:io';

import 'package:evidence/evidence.dart';

void main(List<String> args) {
  if (args.isNotEmpty) {
    _memory(args.single);
    return;
  }
  _writes();
  _events();
  _lifetimes();
  _diamonds();
  _inputs();
}

void _writes() {
  for (final count in [1, 8]) {
    final source = Fact(0);
    var calls = 0;
    for (var i = 0; i < count; i++) {
      source.addListener(() => calls++);
    }
    _measure('$count listeners', () => ++source.value);
    if (calls != count * source.value) throw StateError('Lost notification');
  }
}

void _diamonds() {
  final input = Fact(0);
  final left = Fact.derived(() => input.value + 1);
  final right = Fact.derived(() => input.value * 2);
  final sum = Fact.derived(() => left.value + right.value);
  int step() {
    input.value++;
    return sum.value;
  }

  _measure('lazy diamond', step);
  sum.addListener(_ignore);
  _measure('live diamond', step);
}

void _inputs() {
  final inputs = List.generate(8, Fact.new);
  final selector = Fact(0);
  final selected = Fact.derived(() => inputs[selector.value % 8].value)
    ..addListener(_ignore);
  _measure('switch input', () {
    selector.value++;
    return selected.value;
  });
  selected.removeListener(_ignore);

  final total = Fact.derived(() {
    var result = 0;
    for (final source in inputs) {
      result += source.value;
    }
    return result;
  })..addListener(_ignore);
  _measure('8 inputs', () {
    inputs.first.value++;
    return total.value;
  });
}

void _events() {
  for (final count in [1, 8]) {
    final event = Event<int>();
    var calls = 0;
    for (var i = 0; i < count; i++) {
      event.stream.listen((_) => calls++);
    }
    _measure('emit to $count', () {
      event.emit(1);
      return calls;
    });
  }
}

void _lifetimes() {
  final root = Scope();
  _measure('scope lifetime', () {
    final scope = root.own(Scope());
    final fact = Fact(0);
    scope.onChange(fact, (_, _) {});
    fact.value = 1;
    scope.dispose();
    return fact.value;
  });
}

void _measure(String name, int Function() step) {
  const iterations = 100000;
  final times = <int>[];
  var checksum = 0;
  for (var run = 0; run < 8; run++) {
    final watch = Stopwatch()..start();
    for (var i = 0; i < iterations; i++) {
      checksum += step();
    }
    watch.stop();
    if (run > 0) times.add(watch.elapsedMicroseconds);
  }
  times.sort();
  final ns = times[times.length ~/ 2] * 1000 / iterations;
  stdout.writeln('$name: ${ns.toStringAsFixed(1)} ns/op ($checksum)');
}

ValueListenable<int> _pair(int i) {
  final a = Fact(i);
  final b = Fact(1);
  return Fact.derived(() => a.value + b.value);
}

void _ignore() {}

void _memory(String kind) {
  const count = 150000;
  final scope = Scope();
  final objects = switch (kind) {
    'pairs' => List<Object>.generate(
      count,
      (i) => _pair(i)..addListener(_ignore),
    ),
    'kept' => List<Object>.generate(count, (i) {
      final sum = _pair(i);
      scope.keepAlive(sum);
      return sum;
    }),
    'scopes' => List<Object>.generate(count, (_) => Scope()),
    _ => throw ArgumentError.value(kind),
  };
  final rss = ProcessInfo.currentRss;
  // Use the entire graph after sampling to keep all objects reachable.
  final kept = objects.where((item) => !identical(item, scope)).length;
  stdout.writeln('$count $kind: $rss bytes RSS ($kept)');
}
