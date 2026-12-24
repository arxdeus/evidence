## 1.0.0

First stable release of `evidence` for Dart 3.11 and later in the 3.x series.

- Store state in `Fact` and compute read-only values with `Fact.derived`.
- Emit events and connect independent components with scoped subscriptions,
  conditional effects and stream bindings.
- Manage asynchronous work with sequential, concurrent, restartable and
  droppable pipelines.
- Inspect dependencies, traces and failures through the optional
  `package:evidence/inspector.dart` library.
