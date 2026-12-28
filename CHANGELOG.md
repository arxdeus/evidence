## Unreleased

- Add `Fact.dispose`, which is optional. It turns the fact into a constant that
  has no listeners. `Scope.own` accepts facts now.
- **Changed:** a fact created with `scope.fact` is disposed with the scope. A
  later write fails an assertion in debug builds and is ignored in release
  builds. Use `Fact(...)` for a fact that has to outlive the scope. The fact
  returned by `scope.watch` is disposed too.
- Fix `onChange` and `watch`: a change that is being delivered while the scope
  ends no longer reaches them.
- Fix a leak in `Pipeline`: a task canceled by `restartable` or `droppable` no
  longer stays in memory with everything it has captured if it never ends.
- Fix a leak in `Scope`: a pipeline that was disposed by hand no longer stays in
  the scope that owns it.

## 1.0.0

First stable release of `evidence` for Dart 3.11 and later in the 3.x series.

- Store state in `Fact` and compute read-only values with `Fact.derived`.
- Emit events and connect independent components with scoped subscriptions,
  conditional effects and stream bindings.
- Manage asynchronous work with sequential, concurrent, restartable and
  droppable pipelines.
- Inspect dependencies, traces and failures through the optional
  `package:evidence/inspector.dart` library.
