/// Lets the Evidence tab of DevTools show a timeline.
///
/// The tab itself needs no code in the app: depend on this package and open
/// DevTools. Only the timeline has to be enabled:
///
/// ```dart
/// void main() {
///   enableEvidenceTimeline();
///   runApp(const App());
/// }
/// ```
library;

export 'package:evidence_devtools/src/timeline.dart'
    show enableEvidenceTimeline;
