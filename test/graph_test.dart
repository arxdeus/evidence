// Run with `dart run test/graph_test.dart`. Checks also run in AOT builds.
import 'package:evidence/evidence.dart';
import 'package:meta/meta.dart';

void _check(bool ok, String message) {
  if (!ok) throw StateError(message);
}

void _throws<E extends Object>(void Function() action) {
  try {
    action();
  } on E {
    return;
  }
  throw StateError('Expected $E');
}

void main() {
  _notifications();
  _diamond();
  _switchInputs();
  _externalInputs();
  _errors();
  _diagnostics();
}

void _notifications() {
  final source = Fact.source(0);
  final calls = <String>[];
  void added() => calls.add('added');
  void second() => calls.add('second');
  void first() {
    calls.add('first');
    source.removeListener(second);
    source.addListener(added);
    if (source.value == 1) source.value = 2;
  }

  source
    ..addListener(first)
    ..addListener(second)
    ..addListener(second)
    ..value = 1;
  _check(calls.join() == 'firstsecondsecondfirstsecondadded', 'snapshot');
  _check(source.listenerCount == 3, 'remove one duplicate at a time');
  calls.clear();
  batch(() {
    source.value = 3;
    batch(() => source.value = 2);
  });
  _check(calls.isEmpty, 'net-zero batch');
  batch(() {
    source.value = 4;
    source
      ..removeListener(first)
      ..removeListener(added)
      ..removeListener(added)
      ..addListener(() {
        source.dispose();
        source.removeListener(second);
      })
      ..addListener(second);
  });
  _check(!source.isDisposed && calls.isEmpty, 'cancel pending publication');
  source.value = 5;
  _check(source.isDisposed && calls.isEmpty, 'stop delivery on disposal');

  final once = Fact.source(0);
  void head() {
    calls.add('head');
    once.removeListener(head);
    once.value++;
  }

  void tail() {
    calls.add('tail');
    if (calls.length == 3) once.removeListener(tail);
  }

  once
    ..addListener(head)
    ..addListener(tail)
    ..value = 1;
  _check(calls.join() == 'headtailtail' && !once.hasListeners, 'self removal');
}

void _diamond() {
  final source = Fact.source(1);
  final a = Fact.derived(() => source.value + 1);
  final b = Fact.derived(() => source.value * 2);
  var evaluations = 0;
  final sum = Fact.derived(() {
    evaluations++;
    return a.value + b.value;
  });
  _check(sum.value == 4 && sum.value == 4 && evaluations == 1, 'lazy cache');
  _check(!source.hasListeners, 'lazy reads must not subscribe');
  final values = <int>[];
  void listen() => values.add(sum.value);
  sum.addListener(listen);
  _check(source.listenerCount == 2, 'both branches live');
  batch(() {
    source.value = 2;
    _check(sum.value == 7, 'read while queued');
    source.value = 3;
    _check(values.isEmpty, 'defer delivery');
  });
  _check(values.single == 10 && evaluations == 3, 'consistent diamond');
  sum.removeListener(listen);
  _check(!source.hasListeners, 'recursive detach');
  sum
    ..keepAlive()
    ..keepAlive();
  source.value = 4;
  _check(evaluations == 5 && sum.value == 13, 'keep alive');
  sum.dispose();
  _check(!source.hasListeners && sum.value == 13, 'disposed cached result');
}

void _switchInputs() {
  final count = Fact.source(0);
  final inputs = List.generate(5, (i) => Fact.source(1 << i));
  final total = Fact.derived(() {
    var sum = 0;
    for (var i = 0; i < count.value; i++) {
      sum += inputs[i].value;
      inputs[i].value; // duplicate reads must not add edges
    }
    return sum;
  })..keepAlive();
  final other = Fact.derived(() => inputs.first.value)..keepAlive();
  for (final n in [1, 5, 2, 1, 0, 3]) {
    count.value = n;
    _check(total.value == (1 << n) - 1, 'switch to $n inputs');
    for (var i = 0; i < inputs.length; i++) {
      final expected = (i < n ? 1 : 0) + (i == 0 ? 1 : 0);
      _check(inputs[i].listenerCount == expected, 'edge $i with $n inputs');
    }
  }
  other.dispose();
  inputs[2].value = 100;
  _check(total.value == 103, 'later input changed');
  total.dispose();
  _check(inputs.every((input) => !input.hasListeners), 'detach all edges');
}

// Deliberately equal but not identical. Tracking must use identity.
@immutable
final class _External implements ValueListenable<int> {
  _External(this._read);
  final int Function() _read;
  @override
  int get value => _read();
  final listeners = <void Function()>[];
  @override
  void addListener(void Function() listener) => listeners.add(listener);
  @override
  void removeListener(void Function() listener) => listeners.remove(listener);
  @override
  bool operator ==(Object other) => other is _External;
  @override
  int get hashCode => 0;
}

void _externalInputs() {
  var bValue = 2;
  var cValue = 3;
  final a = _External(() => 1);
  final b = _External(() => bValue);
  final c = _External(() => cValue);
  final more = Fact.source(false);
  late FactReader saved;
  final sum = Fact.explained((r) {
    saved = r;
    final pair = r.watch(a) + r.watch(b);
    return pair + (more.value ? r.watch(c) : 0);
  });
  _check(sum.value == 3, 'external input');
  bValue = 7;
  _check(sum.value == 8, 'poll unversioned inputs');
  final inactive = saved;
  sum.keepAlive();
  _throws<StateError>(() => inactive.watch(a));
  more.value = true;
  cValue = 5;
  c.listeners.single();
  _check(sum.value == 13, 'external invalidation');
  more.value = false;
  _check(c.listeners.isEmpty && b.listeners.length == 1, 'detach external');
  sum.dispose();
  _check(a.listeners.isEmpty && b.listeners.isEmpty, 'dispose external');
}

void _errors() {
  late DerivedFact<int> cycle;
  cycle = Fact.derived(() => cycle.value);
  _throws<CyclicDerivationError>(() => cycle.value);
  cycle.dispose();
  _throws<StateError>(() => cycle.value);
  final source = Fact.source(0);
  final invalid = Fact.derived(() => ++source.value);
  _throws<StateError>(() => invalid.value);
  final result = Fact.derived(() {
    if (source.value == 1) throw StateError('retry');
    return source.value;
  })..keepAlive();
  _throws<StateError>(() => source.value = 1);
  source.value = 2;
  _check(result.value == 2, 'failed evaluation must recover');
  void fail() => throw StateError('listener');
  var calls = 0;
  source
    ..addListener(fail)
    ..addListener(() => calls++);
  _throws<StateError>(() => source.value = 3);
  source.removeListener(fail);
  source.value = 4;
  _check(calls == 1, 'delivery after failure');
}

void _diagnostics() {
  Evidence.configure(diagnostics: const Diagnostics.full());
  final input = Fact.absent<int>(label: 'secret', redactFromTrace: true);
  final optional = Fact.optional<int>((r) {
    final value = r.require(input, label: 'required');
    return r.check('positive', value > 0) ? value : null;
  })..keepAlive();
  _check(optional.node.missingLabel == 'required', 'missing input label');
  final any = Fact.any();
  final withdraw = any.addDerivation(
    (r) => r.require(optional) > 0,
    reason: 'positive',
  );
  _check(!any.value, 'missing ground');
  input.value = 1;
  _check(any.value && any.activeHolders.single == 'positive', 'active ground');
  _check(optional.node.conditions.single.isSatisfied, 'check metadata');
  _check(
    optional.node.dependencies.single.valueDescription == '<redacted>',
    'redacted dependency',
  );
  _check(TraceLog.global.entries.first.detail == '<redacted>', 'trace');
  final snapshot = EvidenceRegistry.instance.snapshot();
  _check(snapshot.facts.length == 3, 'private ground not registered');
  withdraw();
  withdraw();
  _check(!any.value && !optional.hasListeners, 'withdraw ground');
  any.dispose();
  optional.dispose();
  input.dispose();
  _check(EvidenceRegistry.instance.snapshot().facts.isEmpty, 'unregister');
  Evidence.configure(diagnostics: const Diagnostics.disabled());
}
