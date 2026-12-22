part of 'package:evidence/src/fact.dart';

/// One edge in two lists: the source's dependents and the rule's inputs.
final class _DependencyNode {
  _DependencyNode({
    required this.source,
    required this.target,
    required this.revision,
    required this.rollback,
  });

  /// The source this dependency is attached to.
  final _FactSource<Object?> source;

  /// Target Computed that depends on the source.
  final _DependentSource<Object?> target;

  // Revisions are non-negative. A read during evaluation replaces this
  // sentinel with the current revision, so no separate active flag is needed.
  static const _unread = -1;
  int revision;
  bool get wasRead => revision != _unread;
  void markUnread() => revision = _unread;

  // A rule can detach from any position in its source's list in O(1).
  _DependencyNode? prev;
  _DependencyNode? next;
  bool get attached => prev != null || identical(source._dependencies, this);

  // Inputs are pruned in one forward pass, so a back link would be redundant.
  _DependencyNode? nextSource;

  /// Previous tracking node of [source] while evaluating a nested rule.
  _DependencyNode? rollback;
}
