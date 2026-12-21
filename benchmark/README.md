# Graph performance checks

Run from the package root after `dart pub get`:

```sh
dart analyze
dart run test/graph_test.dart
dart run test/scope_test.dart
mkdir -p build
dart compile exe benchmark/graph.dart -o build/graph
build/graph
build/graph pairs
build/graph scopes
```

For comparisons, compile the same `graph.dart` against each checkout with the
same SDK. Alternate the order of the executables and compare checksums before
comparing times. The harness discards one warm-up round and reports the median
of seven rounds of 100,000 operations. Run each memory workload in a fresh
process. RSS includes the runtime and heap headroom, not just live Dart objects.

## Local baseline

Median of seven process runs per revision, Dart 3.14.3 AOT on macOS arm64,
diagnostics disabled. These are measurements of these workloads, not thresholds.

| Workload | 7b38621 | a074651 |
| --- | ---: | ---: |
| Write, 1 listener | 15.4 ns | 15.8 ns |
| Write, 8 listeners | 48.3 ns | 36.7 ns |
| Lazy diamond, write and read | 183.8 ns | 104.0 ns |
| Live diamond, write and read | 456.6 ns | 189.9 ns |
| Switch active input | 310.6 ns | 78.3 ns |
| Update one of 8 inputs | 671.1 ns | 522.5 ns |
| 150,000 live rules with two sources each | 243.4 MB RSS | 95.2 MB RSS |
| 150,000 empty scopes | 28.8 MB RSS | 21.7 MB RSS |

Single-listener timings overlapped (15.0 to 17.8 ns before, 15.0 to 16.8 ns
after). The main savings come from keeping small dependency sets inline,
copying listener lists only on edits during delivery, and allocating scope
resources on first use. Wider graphs still use identity collections. The
first two inputs retain read order when subscriptions change. Dirty and queued
flags remain independent so reading a rule in a batch cannot lose a later write.
