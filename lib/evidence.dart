/// Reactive facts, scoped effects and events for Dart.
library;

export 'package:evidence/src/event.dart';
export 'package:evidence/src/inspector/diagnostics.dart'
    show Describable, Diagnostics;
export 'package:evidence/src/inspector/snapshots.dart' show ScopeBinding;
export 'package:evidence/src/pipeline/pipeline.dart';
export 'package:evidence/src/pipeline/transformers.dart';
export 'package:evidence/src/scope/scope.dart'
    hide FactInspector, ScopeInspector;

export 'package:listen/listen.dart' show Listenable, ValueListenable;
