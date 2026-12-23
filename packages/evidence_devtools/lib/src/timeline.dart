import 'dart:convert';
import 'dart:developer';

import 'package:evidence_devtools/src/recorder.dart';

/// The service extension that the tab reads the timeline from.
const timelineExtension = 'ext.evidence.timeline';

bool _isEnabled = false;

/// Allows the Evidence tab to record changes and events while it is open.
///
/// Call it once at the start of the app. It only registers a service extension:
/// nothing is observed until the tab asks for the timeline, and recording stops
/// a few seconds after the tab is closed. A release build contains none of it.
void enableEvidenceTimeline() {
  // dart2js drops the recorder only if this condition stands alone.
  // ignore: do_not_use_environment
  if (!const bool.fromEnvironment('dart.vm.product')) _register();
}

void _register() {
  if (_isEnabled) return;
  _isEnabled = true;
  final recorder = Recorder();
  registerExtension(timelineExtension, (_, parameters) async {
    if (parameters['stop'] == 'true') {
      recorder.stop();
      return ServiceExtensionResponse.result('{}');
    }
    final timeline = recorder.read(
      after: int.parse(parameters['after'] ?? '0'),
      stacks: parameters['stacks'] == 'true',
    );
    return ServiceExtensionResponse.result(jsonEncode(timeline));
  });
}
