/// Pick any widget of a running app and see the facts behind it.
///
/// ```dart
/// final inspector = Inspector(describe: (_, value) => '$value');
///
/// void main() {
///   inspector.install();
///   runApp(
///     MaterialApp(
///       builder: (context, child) =>
///           EvidenceInspector(inspector: inspector, child: child!),
///       home: const HomeScreen(),
///     ),
///   );
/// }
/// ```
library;

export 'package:evidence_flutter_inspector/src/controller.dart';
export 'package:evidence_flutter_inspector/src/ui/evidence_inspector.dart';
