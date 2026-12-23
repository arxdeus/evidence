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
| Write, 1 listener | 11.9 ns | 27.0 ns |
| Write, 8 listeners | 29.5 ns | 46.4 ns |
| Emit, 1 listener | 11.9 ns | 20.1 ns |
| Emit, 8 listeners | 55.6 ns | 129.3 ns |
| Open a scope, react to one write, close it | 258.4 ns | 275.9 ns |
| Lazy diamond, write and read | 88.9 ns | 101.0 ns |
| Live diamond, write and read | 97.6 ns | 150.9 ns |
| Switch active input | 46.6 ns | 77.5 ns |
| Update one of 8 inputs | 57.6 ns | 96.8 ns |
| 150,000 live rules with two sources each (`pairs`) | 95.3 MB RSS | 121 to 151 MB RSS |
| The same rules kept alive by one scope (`kept`) | 95.3 MB RSS | 159.5 MB RSS |
| 150,000 empty scopes | 24.4 MB RSS | 21.7 MB RSS |

In `6acf895` a rule was kept alive by a flag, so both memory rows share one
measurement. The memory of `6acf895` was measured once.

The `pairs` row is a range because the heap grows in large steps: three runs gave
121, 151 and 151 MB.

The core trades speed for size on purpose. It has no version counters: a rule
keeps the outcomes it has read and compares them by identity, and a rule without
subscribers checks all its inputs on every read. Events use the broadcast
controller of the platform.
