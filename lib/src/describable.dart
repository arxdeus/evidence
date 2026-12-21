/// A common diagnostic description for Evidence objects, including facts,
/// event channels, scopes, graph nodes, and inspector snapshots.
abstract interface class EvidenceDescribable {
  /// The name used in the inspector and trace log.
  String get label;

  /// An optional plain-language summary of what the object does.
  String? get description;
}
