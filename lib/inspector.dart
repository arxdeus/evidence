/// Traces, explanations and error reports for debugging.
///
/// ```dart
/// final inspector = Inspector(describe: (_, value) => '$value')..install();
/// print(inspector.explain(fact));
/// ```
library;

export 'package:evidence/src/inspector.dart';
