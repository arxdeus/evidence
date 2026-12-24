# evidence_flutter_inspector

Tap a widget in your running Flutter app to see which
[evidence](https://pub.dev/packages/evidence) facts it listens to and why their values changed.

- **Facts** that the widget, the widgets inside it and the ones above it listen
  to, with the reason for each value.
- **Inputs and readers** of each fact. Tap them to follow the graph.
- **History**: the last changes of a fact.
- **Other sources**: listenables, animations and streams from outside the graph.
- **Layers**: the way from the tapped widget up to the page.
- **Report**: all of this as text for a bug report.

For the whole graph, scopes and events see
[evidence_devtools](https://pub.dev/packages/evidence_devtools).

## Install

Add the inspector to your app's `pubspec.yaml`. The example uses Material UI:

```yaml
dependencies:
  evidence: ^1.0.0
  evidence_flutter_inspector: ^1.0.0
  material_ui: ^1.4.0
```

Run `flutter pub get`. The inspector uses internal APIs from `evidence`,
so this release requires `evidence` 1.0.x and was tested with 1.0.0.

## Use

Install the inspector before creating facts, then wrap your app's navigator
using `MaterialApp.builder`. Replace `HomeScreen` with your own screen.

```dart
import 'package:evidence/inspector.dart';
import 'package:evidence_flutter_inspector/evidence_flutter_inspector.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

final inspector = Inspector();

void main() {
  if (kDebugMode) inspector.install();
  runApp(
    MaterialApp(
      builder: (context, child) =>
          EvidenceInspector(inspector: inspector, child: child!),
      home: const HomeScreen(),
    ),
  );
}
```

A round button at the right edge starts the inspection. To start it from
elsewhere, pass a `controller` and `showsButton: false`.

The inspector exists only in debug builds, unless `isEnabled` says otherwise.
Values stay hidden, also in reports, unless `Inspector.describe` reveals them.
Hide personal data there. Labels of facts are always shown. Keys of widgets are
shown on the screen, but are not in reports.

## What it finds

- `ValueListenableBuilder`, `ListenableBuilder` and other `AnimatedWidget`s.
- `InheritedNotifier`.
- `StreamBuilder`. It recognizes `Fact.stream` if the inspector was installed
  before the fact was created.
- Facts that a widget or its state lists in `debugFillProperties`. Use this for
  widgets that call `addListener` themselves.

## Limits

- The history and the readers are known only for facts created after
  `Inspector.install`.
- The trace knows facts by label: facts with the same label share a history, and
  facts without one have none.
- During a pause, a fact that was not open before shows its newest value.
- An inspected rule is computed if nobody observes it.
- Without debug information the names of widgets, their inherited widgets and
  the difference between the widgets of the app and of Flutter are lost.
