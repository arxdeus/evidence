/// Snapshots, explanations and traces for debugging a scope tree.
///
/// ```dart
/// print(scope.inspect());
/// print(fact.explain());
/// ```
library;

export 'package:evidence/src/inspector/diagnostics.dart' show FactId, ScopeId;
export 'package:evidence/src/inspector/snapshots.dart';
export 'package:evidence/src/inspector/trace.dart';
export 'package:evidence/src/scope/scope.dart'
    show FactInspector, ScopeInspector;
