# Graph performance checks

Run from the package root after `dart pub get`:

```sh
dart analyze
dart run test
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

| Workload | 7b38621 | a074651 | Intrusive graph |
| --- | ---: | ---: | ---: |
| Write, 1 listener | 15.4 ns | 15.8 ns | 11.9 ns |
| Write, 8 listeners | 48.3 ns | 36.7 ns | 29.1 ns |
| Lazy diamond, write and read | 183.8 ns | 104.0 ns | 88.7 ns |
| Live diamond, write and read | 456.6 ns | 189.9 ns | 102.5 ns |
| Switch active input | 310.6 ns | 78.3 ns | 45.2 ns |
| Update one of 8 inputs | 671.1 ns | 522.5 ns | 59.8 ns |
| 150,000 live rules with two sources each | 243.4 MB RSS | 95.2 MB RSS | 95.2 MB RSS |
| 150,000 empty scopes | 28.8 MB RSS | 21.7 MB RSS | 22.1 MB RSS |

Single-listener timings vary by up to 25% between runs. The columns were
measured in separate sessions, so treat small differences between them as noise.

Listeners and dependencies are nodes of linked lists stored in the facts
themselves. A rule that reads the same inputs in the same order reuses its
edges, and a scope allocates its graph and resources on first use.
