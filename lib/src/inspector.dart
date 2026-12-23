import 'dart:collection';
import 'dart:math';

import 'package:evidence/src/event.dart';
import 'package:evidence/src/fact/fact.dart';
import 'package:evidence/src/observer.dart';
import 'package:listen/listen.dart';

/// Records changes and explains where values come from.
///
/// Costs nothing until it is installed, and then sees what is created from that
/// moment on. Values stay hidden unless [describe] reveals them.
///
/// ```dart
/// final inspector = Inspector(describe: (_, value) => '$value')..install();
/// print(inspector.explain(cart.total));
/// ```
final class Inspector extends Observer {
  /// Creates an inspector that keeps the last [capacity] changes and events.
  Inspector({this.capacity = 500, this.describe = shapeOf}) {
    RangeError.checkNotNegative(capacity, 'capacity');
  }

  static const _reportLimit = 128 * 1024;
  static final _identifier = RegExp(r'^[A-Za-z_]+(?:\.[a-z_]+)*$');

  /// The maximum length of [trace].
  final int capacity;

  /// Turns an outcome of a fact or a payload of an event into text.
  ///
  /// Receives the source, so that it can reveal some of them and hide others.
  final String Function(Object source, Object? value) describe;

  final _trace = ListQueue<TraceEntry>();
  final _facts = <WeakReference<FactNode<Object?>>>[];
  int _cleanupLength = 64;

  /// The shape of [value], which is safe to send in an error report.
  static String shapeOf(Object source, Object? value) => switch (value) {
    null => 'absent',
    final bool flag => '$flag',
    final Enum item => item.name,
    FactFailure() => 'failed',
    _ => 'present',
  };

  /// Starts to observe this isolate, in place of any other observer.
  void install() => Observer.current = this;

  /// Stops to observe. The recorded data stays available.
  void uninstall() {
    if (identical(Observer.current, this)) Observer.current = null;
  }

  /// The recent changes and events, oldest first.
  List<TraceEntry> get trace => [..._trace];

  /// Forgets [trace], for example when another user signs in.
  void clearTrace() => _trace.clear();

  /// The facts that have not been collected yet, oldest first.
  Iterable<ValueListenable<Object?>> get facts => _nodes;

  Iterable<FactNode<Object?>> get _nodes =>
      _facts.map((reference) => reference.target).nonNulls;

  /// The rules that have read [fact].
  Iterable<ValueListenable<Object?>> dependentsOf(
    ValueListenable<Object?> fact,
  ) => _nodes.where(
    (rule) => rule.inputs.any((input) => identical(input, fact)),
  );

  /// Traces the value of [fact] back to the facts that are written directly.
  ///
  /// Computes [fact] if necessary. Needs no installation.
  /// Throws an [ArgumentError] for a listenable from outside the graph.
  Explanation explain(ValueListenable<Object?> fact) => switch (fact) {
    final FactNode<Object?> node => _explain(node, Set.identity()),
    _ => throw ArgumentError.value(fact, 'fact', 'Not a fact'),
  };

  // The path holds only the ancestors: a shared input is explained under each
  // of its readers.
  Explanation _explain(FactNode<Object?> fact, Set<Object> path) {
    final label = _labelOf(fact);
    final value = _describe(fact, fact.outcome);
    if (!path.add(fact)) {
      return Explanation(label, value: value, reason: 'cycle');
    }
    final causes = [for (final input in fact.inputs) _explain(input, path)];
    path.remove(fact);
    return Explanation(
      label,
      value: value,
      causes: causes,
      reason: _reasonOf(fact),
    );
  }

  static String _reasonOf(FactNode<Object?> fact) => switch (fact.lastOutcome) {
    FactFailure(error: MissingFactException(:final label)) =>
      'missing: ${label ?? 'an input'}',
    _ => fact.isDerived ? 'derived' : 'source',
  };

  /// Describes the last known state and [trace] without user data.
  ///
  /// Ignores [describe], shows only labels that cannot contain parameters and
  /// computes nothing.
  String report() {
    final out = StringBuffer('Evidence @ ${_format(DateTime.now())}\n');
    _reportFacts(out);
    _reportTrace(out);
    return out.toString();
  }

  void _reportFacts(StringBuffer out) {
    final facts = _nodes.toList();
    out.writeln('Facts (${facts.length}); cached = last observed, not live');
    for (final fact in facts) {
      if (out.length >= _reportLimit) return out.writeln('[facts truncated]');
      out.writeln('${_safeLabelOf(fact)} = ${_stateOf(fact)}');
    }
  }

  static String _stateOf(FactNode<Object?> fact) {
    if (!fact.isComputed) return 'uncomputed [cached]';
    final shape = shapeOf(fact, fact.lastOutcome);
    return fact.isCurrent ? shape : '$shape [cached]';
  }

  void _reportTrace(StringBuffer out) {
    out.writeln('Recent changes (${_trace.length}, oldest first, UTC)');
    for (final entry in _trace) {
      out.writeln('${_format(entry.at)} ${entry._safeLabel}: ${entry._shape}');
    }
  }

  @override
  void created(Object source) {
    if (source is! FactNode<Object?>) return;
    if (_facts.length >= _cleanupLength) {
      _facts.removeWhere((reference) => reference.target == null);
      _cleanupLength = max(64, _facts.length * 2);
    }
    _facts.add(WeakReference(source));
  }

  @override
  void changed(Object fact, Object? before, Object? after) => _add(
    fact,
    TraceKind.changed,
    (describe) => '${describe(fact, before)} -> ${describe(fact, after)}',
  );

  @override
  void emitted(Object event, Object? payload) =>
      _add(event, TraceKind.emitted, (describe) => describe(event, payload));

  void _add(
    Object source,
    TraceKind kind,
    String Function(String Function(Object source, Object? value)) detail,
  ) {
    if (capacity == 0) return;
    final entry = TraceEntry._(
      DateTime.now(),
      kind,
      label: _labelOf(source),
      detail: detail(_describe),
      safeLabel: _safeLabelOf(source),
      shape: detail(shapeOf),
    );
    if (_trace.length >= capacity) _trace.removeFirst();
    _trace.add(entry);
  }

  // Runs inside writes and rules: it must not break the first or add inputs to
  // the second.
  String _describe(Object source, Object? value) {
    try {
      return untracked(() => describe(source, value));
    } on Object {
      return '<unavailable>';
    }
  }

  static String _labelOf(Object source) => switch (source) {
    FactNode(:final label?) || Event(:final label?) => label,
    Event() => 'event',
    _ => 'fact',
  };

  static String _safeLabelOf(Object source) {
    final label = _labelOf(source);
    return label.length <= 120 && _identifier.hasMatch(label)
        ? label
        : '<private>';
  }

  static String _format(DateTime time) => time.toUtc().toIso8601String();
}

/// What a [TraceEntry] records.
enum TraceKind {
  /// A fact has got another value, or its rule has failed.
  changed,

  /// An event was emitted.
  emitted,
}

/// One change or event.
final class TraceEntry {
  TraceEntry._(
    this.at,
    this.kind, {
    required this.label,
    required this.detail,
    required String safeLabel,
    required String shape,
  }) : _safeLabel = safeLabel,
       _shape = shape;

  /// When it happened.
  final DateTime at;

  /// What happened.
  final TraceKind kind;

  /// The label of the fact or the event.
  final String label;

  /// Both values or the payload, as [Inspector.describe] shows them.
  final String detail;

  final String _safeLabel;
  final String _shape;

  @override
  String toString() => '$label: $detail';
}

/// Why a fact has its value: a tree that ends at the facts written directly.
final class Explanation {
  /// Creates one node of the tree.
  const Explanation(
    this.label, {
    required this.value,
    required this.reason,
    this.causes = const [],
  });

  /// The label of the fact.
  final String label;

  /// The value, as [Inspector.describe] shows it.
  final String value;

  /// Where the value comes from: `source`, `derived`, `cycle` or the missing
  /// input.
  final String reason;

  /// The inputs that led to the value.
  final List<Explanation> causes;

  @override
  String toString() {
    final out = StringBuffer();
    _write(out, '');
    return out.toString();
  }

  void _write(StringBuffer out, String indent) {
    out.writeln('$indent$label = $value ($reason)');
    for (final cause in causes) {
      cause._write(out, '$indent  ');
    }
  }
}
