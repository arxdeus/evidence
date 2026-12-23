// The benchmark of evidence itself, with the timeline in a given state:
//
//   off        the package is not used
//   idle       `enableEvidenceTimeline()` was called, DevTools is closed
//   recording  the timeline is open
//
// Run it with `dart run benchmark/cost.dart idle`: only a debug build can record.
// Further arguments go to the benchmark, for example `idle kept`.
import 'dart:async';

import 'package:evidence_devtools/evidence_devtools.dart';
import 'package:evidence_devtools/src/recorder.dart';

import '../../../benchmark/graph.dart' as graph;

void main(List<String> args) {
  switch (args.first) {
    case 'off':
      break;
    case 'idle':
      enableEvidenceTimeline();
    case 'recording':
      final recorder = Recorder()..read();
      // The benchmark is synchronous, so the recorder cannot lose patience.
      scheduleMicrotask(recorder.stop);
    default:
      throw ArgumentError.value(args.first, 'state');
  }
  graph.main(args.sublist(1));
}
