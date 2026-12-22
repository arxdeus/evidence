part of 'package:evidence/src/scope/scope.dart';

// Evaluation is synchronous, so one cursor serves every graph. Nested rules
// save these three variables on the call stack and restore them in finally.

/// The rule currently recording reads, or null outside an evaluation.
_Rule<Object?>? _activeRule;

/// Where [_activeRule] explains itself. Null without full diagnostics.
_Notes? _activeNotes;

/// The last input matched in order, or the append position after indexing.
_Dependency? _lastInput;

/// Reads values without adding dependencies to the current rule.
R untracked<R>(R Function() read) {
  final rule = _activeRule;
  final notes = _activeNotes;
  _activeRule = null;
  _activeNotes = null;
  try {
    return read();
  } finally {
    _activeNotes = notes;
    _activeRule = rule;
  }
}

/// An edge of the graph, linked into two lists at once: the dependents of
/// [source] and the inputs of [target].
final class _Dependency {
  _Dependency({
    required this.source,
    required this.target,
    required this.observed,
    required this.outerEdge,
  });

  /// The fact being read. A rule that switches its last input reuses the edge.
  Fact<Object?> source;

  /// The rule that reads [source].
  final _Rule<Object?> target;

  /// What [target] saw at its last read: the value, or a [_ChangeToken] for a
  /// fact with a custom comparator. Null is a valid value.
  Object? observed;

  bool get wasRead => !identical(observed, _ReadMarker.unread);
  void markUnread() => observed = _ReadMarker.unread;

  // Doubly linked, so a rule can leave the middle of the list in O(1).
  _Dependency? prev;
  _Dependency? next;
  bool get attached => prev != null || identical(source._firstDependent, this);

  /// The next input of [target], in read order.
  _Dependency? nextInput;

  /// The index entry of [source] that a nested evaluation has replaced.
  _Dependency? outerEdge;
}

// A private marker cannot be confused with a value supplied by the user.
enum _ReadMarker { unread }

/// Records reads of a fact as inputs of the rule being evaluated.
///
/// Most rules read the same inputs in the same order. While the order holds,
/// each read only advances a cursor along the existing edges. The first
/// unexpected read switches the rule to an index, which finds an edge through
/// its source, and the inputs that were not read again are dropped at the end.
extension _InputTracking on Fact<Object?> {
  @pragma('vm:prefer-inline')
  void _trackRead(_Rule<Object?> rule) {
    if (_activeNotes case final notes?) _describeInput(rule, notes);
    _trackInput(rule);
  }

  void _checkOwner(_Rule<Object?> rule) {
    if (!identical(_graph, rule._graph)) {
      throw StateError('A rule cannot depend on a different scope tree');
    }
  }

  void _describeInput(_Rule<Object?> target, _Notes notes) {
    _checkOwner(target);
    final edge = _indexedEdge;
    if (edge != null && identical(edge.target, target) && edge.wasRead) return;
    notes.inputs.add(
      InputSnapshot(
        id: id,
        label: label,
        description: description,
        value: untracked(describeCurrent),
        isPresent: _isPresent,
      ),
    );
  }

  @pragma('vm:prefer-inline')
  void _trackInput(_Rule<Object?> rule) {
    if (rule._status.hasFlag(_indexedBit)) return _trackIndexed(rule);
    final last = _lastInput;
    final next = last == null ? rule._firstInput : last.nextInput;
    if (next != null && identical(next.source, this)) {
      next.observed = _observation;
      _lastInput = next;
      return;
    }
    _trackChanged(rule, last, next);
  }

  @pragma('vm:never-inline')
  void _trackChanged(
    _Rule<Object?> rule,
    _Dependency? last,
    _Dependency? next,
  ) {
    if (next != null && next.nextInput == null && _replaceLast(rule, next)) {
      next.observed = _observation;
      _lastInput = next;
      return;
    }
    rule._indexInputs(last);
    _trackIndexed(rule);
  }

  // A selector often keeps its prefix and changes just the final input.
  // Never replace an edge with a duplicate of an earlier read.
  @pragma('vm:never-inline')
  bool _replaceLast(_Rule<Object?> target, _Dependency last) {
    if (_disposed) return false;
    for (var edge = target._firstInput; edge != null; edge = edge.nextInput) {
      if (identical(edge, last)) break;
      if (identical(edge.source, this)) return false;
    }
    _checkOwner(target);
    last.source._detachDependent(last);
    last.source = this;
    if (target._live) _attachDependent(last);
    return true;
  }

  @pragma('vm:never-inline')
  void _trackIndexed(_Rule<Object?> rule) {
    final edge = _indexedEdge;
    if (edge == null || !identical(edge.target, rule)) {
      return _linkInput(rule);
    }
    edge.observed = _observation;
  }

  @pragma('vm:never-inline')
  void _linkInput(_Rule<Object?> rule) {
    _checkOwner(rule);
    final edge = _Dependency(
      source: this,
      target: rule,
      observed: _observation,
      outerEdge: _indexedEdge,
    );
    rule._appendInput(edge);
    _indexedEdge = edge;

    // Detached rules remember their inputs without subscribing to them.
    if (rule._live) _attachDependent(edge);
  }
}

/// The ordered input edges of a rule.
extension _InputList on _Rule<Object?> {
  void _appendInput(_Dependency input) {
    final last = _lastInput;
    if (last == null) {
      _firstInput = input;
    } else {
      last.nextInput = input;
    }
    _lastInput = input;
  }

  // The prefix through lastRead was already consumed in order. Only the
  // rest of the inputs need to be marked as candidates for removal.
  @pragma('vm:never-inline')
  void _indexInputs(_Dependency? lastRead) {
    _status |= _indexedBit;
    var unread = lastRead == null;
    for (var node = _firstInput; node != null; node = node.nextInput) {
      final source = node.source;
      node.outerEdge = source._indexedEdge;
      source._indexedEdge = node;
      if (unread) node.markUnread();
      if (identical(node, lastRead)) unread = true;
      _lastInput = node;
    }
  }

  @pragma('vm:prefer-inline')
  void _finishTracking(_Dependency? last) {
    if (_status.hasFlag(_indexedBit)) {
      _status &= ~_indexedBit;
      return _pruneUnreadInputs();
    }
    final unused = last == null ? _firstInput : last.nextInput;
    if (unused != null) _dropSuffix(last, unused);
  }

  void _dropSuffix(_Dependency? last, _Dependency unused) {
    if (last == null) {
      _firstInput = null;
    } else {
      last.nextInput = null;
    }
    for (_Dependency? node = unused; node != null; node = node.nextInput) {
      node.source._detachDependent(node);
    }
  }

  // Restores the outer rule's index and unlinks the inputs not read again.
  void _pruneUnreadInputs() {
    _Dependency? previous;
    for (var node = _firstInput; node != null; node = node.nextInput) {
      previous = _finishInput(node, previous);
    }
  }

  // Returns the last retained input, after which the next removal splices.
  @pragma('vm:prefer-inline')
  _Dependency? _finishInput(
    _Dependency node,
    _Dependency? previous,
  ) {
    final source = node.source;
    source._indexedEdge = node.outerEdge;
    node.outerEdge = null;
    if (node.wasRead) return node;

    source._detachDependent(node);
    if (previous == null) {
      _firstInput = node.nextInput;
    } else {
      previous.nextInput = node.nextInput;
    }
    return previous;
  }

  void _detachInputs() {
    for (var node = _firstInput; node != null; node = node.nextInput) {
      node.source._detachDependent(node);
    }
    _firstInput = null;
  }
}
