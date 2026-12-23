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

Median of five process runs, Dart 3.14.3 AOT on macOS arm64, no observer
installed. `6acf895` is the last revision whose facts belonged to a scope,
`35febd8` is the independent core before it was optimized, `953f0ca` is the
fastest version. After it the graph was split into small functions for
readability. These are measurements of these workloads, not thresholds.

| Workload | 6acf895 | 35febd8 | 953f0ca | Now |
| --- | ---: | ---: | ---: | ---: |
| Write, 1 listener | 11.9 ns | 27.0 ns | 13.8 ns | 16.4 ns |
| Write, 8 listeners | 28.9 ns | 46.4 ns | 29.1 ns | 39.7 ns |
| Emit, 1 listener | 11.9 ns | 20.1 ns | 10.3 ns | 10.4 ns |
| Emit, 8 listeners | 55.6 ns | 129.3 ns | 46.4 ns | 46.8 ns |
| Open a scope, react to one write, close it | 258.4 ns | 275.9 ns | 90.4 ns | 93.9 ns |
| Lazy diamond, write and read | 86.5 ns | 101.0 ns | 81.0 ns | 89.8 ns |
| Live diamond, write and read | 100.7 ns | 150.9 ns | 109.9 ns | 118.0 ns |
| Switch active input | 45.4 ns | 77.5 ns | 63.1 ns | 67.4 ns |
| Update one of 8 inputs | 58.6 ns | 96.8 ns | 70.5 ns | 75.7 ns |
| 150,000 live rules with two sources each (`pairs`) | 95.2 MB | 121 to 151 MB | 95.3 MB | 95.7 MB |
| The same rules kept alive by one scope (`kept`) | 95.2 MB | 159.5 MB | 121.5 MB | 129.7 MB |
| 150,000 empty scopes | 22.1 MB | 21.7 MB | 21.7 MB | not repeated |

The column `35febd8` and the rows for events and scopes in `6acf895` come from
three earlier runs. In `6acf895` a rule was kept alive by a flag, so both memory
rows share one measurement.

Live rules are still slower than in `6acf895`, because there are no version
counters: a rule keeps the outcomes it has read and compares them by identity.

## Streams

`Event.stream` and `Fact.stream` do not use `StreamController`. Three
synchronous broadcast sources with the same behavior were compared at `953f0ca`,
median of three process runs:

| Workload | `StreamController.broadcast(sync: true)` | Linked list | `Event` |
| --- | ---: | ---: | ---: |
| Emit, no listeners | 10.4 ns | 4.4 ns | 6.0 ns |
| Emit, 1 listener | 22.0 ns | 13.9 ns | 10.6 ns |
| Emit, 8 listeners | 136.3 ns | 61.5 ns | 45.7 ns |
| Emit, 64 listeners | 890.8 ns | 412.7 ns | 341.0 ns |
| Listen, emit, cancel | 57.3 ns | 32.3 ns | 32.2 ns |
| Listen and cancel beside 8 others | 40.1 ns | 23.1 ns | 26.5 ns |
| Source without listeners | 164 bytes | 67 bytes | 67 bytes |
| Source with one listener | 273 bytes | 203 bytes | 267 bytes |

Returning one shared completed future from `cancel` matters most for short
subscriptions: with a new future each time, the linked list took about 200 ns
for listen, emit and cancel.
