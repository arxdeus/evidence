part of 'package:evidence/src/fact.dart';

base class _FactLabels {
  const _FactLabels(this.label, this.description, this.debugLabel);

  final String label;
  final String? description;
  final String? debugLabel;
}

/// A fact normally stores just its name, or null for an unnamed MutableFact.
/// Extra labels and inspector state share the same slot when needed.
extension type _FactMetadata._(Object? _data) {
  factory _FactMetadata(
    String? label,
    String? description,
    String? debugLabel,
  ) {
    final name = label ?? debugLabel;
    final observerName = debugLabel ?? label;
    if (description == null && identical(name, observerName)) {
      return _FactMetadata._(name);
    }
    return _FactMetadata._(
      _FactLabels(name ?? 'source', description, observerName),
    );
  }

  String get label => switch (_data) {
    final String name => name,
    final _FactLabels labels => labels.label,
    _ => 'source',
  };

  String? get description => switch (_data) {
    final _FactLabels labels => labels.description,
    _ => null,
  };

  String? get debugLabel => switch (_data) {
    final String name => name,
    final _FactLabels labels => labels.debugLabel,
    _ => null,
  };

  _FactDiagnostics? get diagnostics => switch (_data) {
    final _FactDiagnostics diagnostics => diagnostics,
    _ => null,
  };
}
