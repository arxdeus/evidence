# evidence_devtools

An Evidence tab for DevTools. It shows what a running app does with
[evidence](../..):

- **Facts**: every fact and rule with its value, type and readers. Failed rules
  and facts that nobody observes have their own filters.
- **Graph**: which rule reads what. Select a fact to see only its relatives.
- **Scopes**: which lifetime ends which, and disposed scopes that something
  still holds.
- **Events**: events with their listeners, pipelines with their tasks.
- **Timeline**: writes, new results and events, optionally with the calls that
  led to them.

Select anything to see its content, the code of a rule, and the fields that hold
it.

## Use

Add the package to `dev_dependencies`, run the app in debug mode, open DevTools
and enable the `evidence_devtools` tab. Everything except the timeline works
without code in the app.

For the timeline make it a normal dependency and enable it:

```dart
void main() {
  enableEvidenceTimeline();
  runApp(const App());
}
```

Try it with the example:

```sh
dart run --enable-vm-service example/evidence_devtools_example.dart
```

## Cost

The tab reads the memory of the app through the VM service, so evidence itself
has no code for it.

| State | Cost |
| --- | --- |
| Release build | None: the compiler drops the recorder. |
| Debug build, tab closed | None: one service extension waits for a call. |
| Timeline open | About 0.4 to 2 µs for each write or event. |
| Snapshot | Stops the app for a moment, at most about 5 % of the time. |

The recorder keeps the last 1000 entries as text. It removes itself 5 seconds
after the tab is closed. Recording the origins of changes costs much more.

Measure it with `dart run benchmark/cost.dart off`, `idle` or `recording`.

## Limits

- Only debug builds on the Dart VM. Profile builds cannot evaluate expressions,
  and web apps are not tested.
- The value of a rule that nobody observes is the one from its last read. The
  tab never runs a rule to get a newer one.
- The tab reads private members of evidence. Both packages must come from the
  same commit. The tests of `evidence_devtools_extension` fail if a name changes.

## Build the tab

The source is in `../evidence_devtools_extension`. The built tab is not in git,
because it takes 44 MB, so build it once after a checkout:

```sh
cd ../evidence_devtools_extension
flutter pub get
dart run devtools_extensions build_and_copy \
  --source=. --dest=../evidence_devtools/extension/devtools
dart run devtools_extensions validate --package=../evidence_devtools
```
