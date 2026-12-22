// Compile with `dart compile exe benchmark/graph.dart -o build/graph`.
// Run without arguments for throughput, or with `pairs` or `scopes` in a
// fresh process for a coarse resident-memory comparison on the same host.
import 'dart:io';

import 'package:evidence/evidence.dart';

void main(List<String> args) {
  if (args.isNotEmpty) {
    _memory(args.single);
    return;
  }
  final scope = Scope();
  for (final count in [1, 8]) {
    final source = scope.source(0);
    var calls = 0;
    for (var i = 0; i < count; i++) {
      source.addListener(() => calls++);
    }
    _measure('$count listeners', () => ++source.value);
    if (calls != count * source.value) throw StateError('Lost notification');
  }

  _events();
  _lifetimes();

  final input = scope.source(0);
  final left = scope.derived(() => input.value + 1);
  final right = scope.derived(() => input.value * 2);
  final sum = scope.derived(() => left.value + right.value);
  _measure('lazy diamond', () {
    input.value++;
    return sum.value;
  });
  sum.keepAlive();
  _measure('live diamond', () {
    input.value++;
    return sum.value;
  });

  final selector = scope.source(0);
  final inputs = List.generate(8, scope.source);
  final selected = scope.derived(() => inputs[selector.value % 8].value)
    ..keepAlive();
  _measure('switch input', () {
    selector.value++;
    return selected.value;
  });
  selected.dispose();
  final total = scope.derived(() {
    var result = 0;
    for (final source in inputs) {
      result += source.value;
    }
    return result;
  })..keepAlive();
  _measure('8 inputs', () {
    inputs.first.value++;
    return total.value;
  });
}

void _events() {
  for (final count in [1, 8]) {
    final event = Scope().event<int>();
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
    final scope = root.child();
    final fact = scope.source(0);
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

void _memory(String kind) {
  const count = 150000;
  late final scope = Scope();
  final objects = switch (kind) {
    'pairs' => List.generate(count, (i) {
      final a = scope.source(i);
      final b = scope.source(1);
      return scope.derived(() => a.value + b.value)..keepAlive();
    }),
    'scopes' => List.generate(count, (_) => Scope(label: 'empty')),
    _ => throw ArgumentError.value(kind),
  };
  final rss = ProcessInfo.currentRss;
  // Use the entire graph after sampling to keep all objects reachable.
  final checksum = objects.fold<int>(0, (n, item) => n + item.label.length);
  stdout.writeln('$count $kind: $rss bytes RSS ($checksum)');
}
