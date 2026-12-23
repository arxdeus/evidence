# Graph performance checks

Run from the package root after `dart pub get`:

```sh
dart analyze
dart run test
mkdir -p build
dart compile exe benchmark/graph.dart -o build/graph
build/graph
build/graph pairs
build/graph kept
build/graph scopes
```

For comparisons, compile the benchmark of each checkout with the same SDK.
Alternate the order of the executables and compare checksums before comparing
times. The harness discards one warm-up round and reports the median of seven
rounds of 100,000 operations. Run each memory workload in a fresh process. RSS
includes the runtime and heap headroom, not just live Dart objects.

## Local baseline

Median of three process runs, Dart 3.14.3 AOT on macOS arm64, no observer
installed. `6acf895` is the last revision whose facts belonged to a scope. These
are measurements of these workloads, not thresholds.

| Workload | 6acf895 | Independent core |
| --- | ---: | ---: |
| Write, 1 listener | 11.9 ns | 27.5 ns |
| Write, 8 listeners | 29.5 ns | 45.8 ns |
| Emit, 1 listener | 11.9 ns | 20.3 ns |
| Emit, 8 listeners | 55.6 ns | 130.4 ns |
| Open a scope, react to one write, close it | 258.4 ns | 274.7 ns |
| Lazy diamond, write and read | 88.9 ns | 68.0 ns |
| Live diamond, write and read | 97.6 ns | 124.9 ns |
| Switch active input | 46.6 ns | 65.9 ns |
| Update one of 8 inputs | 57.6 ns | 77.5 ns |
| 150,000 live rules with two sources each (`pairs`) | 95.3 MB RSS | 126.2 MB RSS |
| The same rules kept alive by one scope (`kept`) | 95.3 MB RSS | 165.2 MB RSS |
| 150,000 empty scopes | 24.4 MB RSS | 22.1 MB RSS |

In `6acf895` a rule was kept alive by a flag, so both memory rows share one
measurement. The memory of `6acf895` was measured once.

The core trades speed for size on purpose. A fact keeps a version and compares it
with the epoch of the graph instead of caching what each reader has observed, and
events use the broadcast controller of the platform. The inlining hints in
`fact.dart` are worth about 8 to 25 percent of the
time of fact operations, so measure before removing them.
