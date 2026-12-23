import 'dart:async';
import 'dart:collection';

import 'package:evidence/evidence.dart';
// The packages are released together, and exporting the hooks only for this one
// would widen the interface of evidence.
// ignore: implementation_imports
import 'package:evidence/src/fact/fact.dart' show FactNode;
// ignore: implementation_imports
import 'package:evidence/src/observer.dart';
import 'package:evidence_devtools/src/describe.dart';

/// Records changes and events, but only while somebody reads them.
///
/// Every [read] keeps it installed as the [Observer] for another [patience].
/// Without readers it uninstalls itself and forgets everything, so an app pays
/// nothing until its timeline is open.
final class Recorder extends Observer {
  /// Creates a recorder that keeps the last [capacity] entries.
  Recorder({
    this.capacity = 1000,
    this.patience = const Duration(seconds: 5),
  });

  /// The maximum number of entries that wait for a reader.
  final int capacity;

  /// How long to wait for the next [read].
  final Duration patience;

  final _entries = ListQueue<_Entry>();
  Timer? _abandoned;
  int _lastNumber = 0;
  int _createdCount = 0;
  bool _hasStacks = false;

  /// The observer that was there first. It still hears of everything.
  Observer? _previous;

  /// Whether changes are being recorded.
  bool get isRecording => _abandoned != null;

  /// Returns what has happened after the entry number [after].
  ///
  /// Starts to record if necessary. With [stacks] every entry also knows where
  /// it comes from, which makes writes much slower.
  Map<String, Object?> read({int after = 0, bool stacks = false}) {
    _hasStacks = stacks;
    // An inspector of the app may have taken the place since the last read.
    if (!identical(Observer.current, this)) {
      _previous = Observer.current;
      Observer.current = this;
    }
    _abandoned?.cancel();
    _abandoned = Timer(patience, stop);
    return {
      'last': _lastNumber,
      'created': _createdCount,
      'entries': [
        for (final entry in _entries)
          if (entry.number > after) entry.toJson(),
      ],
    };
  }

  /// Stops to record and forgets the entries.
  void stop() {
    _abandoned?.cancel();
    _abandoned = null;
    _entries.clear();
    if (identical(Observer.current, this)) Observer.current = _previous;
    _previous = null;
  }

  @override
  void created(Object source) {
    _previous?.created(source);
    _createdCount++;
  }

  @override
  void changed(Object fact, Object? before, Object? after) {
    _previous?.changed(fact, before, after);
    _add(fact, fact is Fact ? 'write' : 'rule', before: before, after: after);
  }

  @override
  void emitted(Object event, Object? payload) {
    _previous?.emitted(event, payload);
    _add(event, 'event', after: payload);
  }

  void _add(Object source, String kind, {Object? before, Object? after}) {
    if (_entries.length >= capacity) _entries.removeFirst();
    _entries.add(
      _Entry(
        number: ++_lastNumber,
        kind: kind,
        source: source,
        before: kind == 'event' ? null : describe(before),
        after: describe(after),
        stack: _hasStacks ? StackTrace.current : null,
      ),
    );
  }
}

/// One change or event, already turned into text.
///
/// Holds no values: they may be large, and they may change later.
final class _Entry {
  _Entry({
    required this.number,
    required this.kind,
    required Object source,
    required this.before,
    required this.after,
    required this.stack,
  }) : id = identityHashCode(source),
       type = '${source.runtimeType}',
       label = switch (source) {
         FactNode(:final label) || Event(:final label) => label,
         _ => null,
       };

  final int number;
  final DateTime time = DateTime.now();
  final String kind;
  final int id;
  final String type;
  final String? label;
  final String? before;
  final String after;
  final StackTrace? stack;

  Map<String, Object?> toJson() => {
    'number': number,
    'time': time.microsecondsSinceEpoch,
    'kind': kind,
    'id': id,
    'type': type,
    'label': ?label,
    'before': ?before,
    'after': after,
    if (stack != null) 'stack': '$stack',
  };
}
