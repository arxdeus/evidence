import 'dart:math';

import 'package:evidence/evidence.dart';

import 'support.dart';

/// A value, or `null` for a rule that has failed.
typedef _Outcome = int?;

/// Drives a random graph and compares it with a plain recursive evaluation.
final class _Fuzzer {
  _Fuzzer(int seed, {required this.hasCycles}) : _random = Random(seed) {
    for (var i = 0; i < _sourceCount; i++) {
      final source = MutableFact(i);
      _state.add(i);
      _sources.add(source);
      _facts.add(source);
    }
    for (var i = 0; i < 9; i++) {
      final reads = [
        for (var k = 0; k < 4; k++)
          _random.nextInt(hasCycles ? _sourceCount + 9 : _facts.length),
      ];
      final failure = _random.nextInt(12);
      int rule(int Function(int index) read) {
        final x = read(reads[0]);
        final y = x.isEven
            ? read(reads[1]) + 1
            : (read(reads[2]) * read(reads[3])) % 7;
        return y == failure ? throw const FormatException('rule') : y ~/ 2;
      }

      _rules.add(rule);
      _facts.add(DerivedFact(() => rule((index) => _facts[index].value)));
    }
  }

  static const _sourceCount = 4;

  final bool hasCycles;
  final Random _random;
  final _state = <int>[];
  final _sources = <MutableFact<int>>[];
  final _facts = <Fact<int>>[];
  final _rules = <int Function(int Function(int index) read)>[];
  final _listeners = <int, void Function()>{};
  final _calls = <int, List<int>>{};

  _Outcome _expected(int index) {
    final running = <int>{};
    int evaluate(int index) {
      if (index < _sourceCount) return _state[index];
      if (!running.add(index)) throw CyclicDerivationError(null);
      final value = _rules[index - _sourceCount](evaluate);
      running.remove(index);
      return value;
    }

    return _outcomeOf(() => evaluate(index));
  }

  _Outcome _actual(int index) => _outcomeOf(() => _facts[index].value);

  static _Outcome _outcomeOf(int Function() read) {
    try {
      return read();
    } on Object catch (error) {
      if (error is FormatException || error is CyclicDerivationError) {
        return null;
      }
      rethrow;
    }
  }

  void _write() {
    final index = _random.nextInt(_sourceCount);
    _sources[index].value = _state[index] = _random.nextInt(6);
  }

  void _compare(int index) =>
      expect(_actual(index), _expected(index), reason: 'value of $index');

  void _writeMany() => batch(() {
    for (var left = _random.nextInt(5); left >= 0; left--) {
      _write();
      if (_random.nextBool()) _compare(_random.nextInt(_facts.length));
    }
  });

  void _toggleListener() {
    final index = _random.nextInt(_facts.length);
    if (_listeners.remove(index) case final listener?) {
      _facts[index].removeListener(listener);
      return;
    }
    void listener() => (_calls[index] ??= []).add(_facts[index].value);
    _listeners[index] = listener;
    _facts[index].addListener(listener);
  }

  void _compareCalls(Map<int, _Outcome> before) {
    for (final MapEntry(key: index, value: old) in before.entries) {
      final now = _expected(index);
      final calls = _calls[index] ?? const <int>[];
      expect(
        calls,
        [if (now != null && now != old) now],
        reason: 'listener of $index, $old -> $now',
      );
    }
  }

  void run() {
    for (var step = 0; step < 120; step++) {
      _calls.clear();
      if (_random.nextInt(5) == 0) {
        _toggleListener();
        continue;
      }
      final before = {
        for (final index in _listeners.keys) index: _expected(index),
      };
      _random.nextBool() ? _write() : _writeMany();
      _compareCalls(before);
      if (_random.nextInt(4) == 0) {
        List.generate(_facts.length, (index) => index).forEach(_compare);
      }
    }
    _listeners.forEach((index, listener) {
      _facts[index].removeListener(listener);
    });
    // Subscribed members of a cycle keep each other.
    if (hasCycles) return;
    expect(_sources.where((source) => source.hasListeners), isEmpty);
  }
}

void main() {
  for (final hasCycles in [false, true]) {
    final kind = hasCycles ? 'cyclic' : 'acyclic';
    test('random $kind graphs agree with a plain evaluation', () {
      // 4121: a cycle that loses a subscriber while it is being subscribed.
      for (final seed in [for (var i = 0; i < 1000; i++) i, 4121]) {
        _Fuzzer(seed, hasCycles: hasCycles).run();
      }
    });
  }
}
