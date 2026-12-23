import 'package:devtools_extensions/devtools_extensions.dart';
import 'package:evidence_devtools_extension/src/connection/app_connection.dart';
import 'package:evidence_devtools_extension/src/inspector_controller.dart';
import 'package:evidence_devtools_extension/src/ui/common.dart';
import 'package:evidence_devtools_extension/src/ui/inspector_screen.dart';
import 'package:material_ui/material_ui.dart';

void main() => runApp(const DevToolsExtension(child: ConnectedInspector()));

/// Follows the isolate that is selected in DevTools.
class ConnectedInspector extends StatefulWidget {
  /// Creates the root of the tab.
  const ConnectedInspector({super.key});

  @override
  State<ConnectedInspector> createState() => _ConnectedInspectorState();
}

class _ConnectedInspectorState extends State<ConnectedInspector> {
  late final _isolate = serviceManager.isolateManager.selectedIsolate;
  InspectorController? _inspector;
  String? _isolateId;

  @override
  void initState() {
    super.initState();
    _isolate.addListener(_reconnect);
    serviceManager.connectedState.addListener(_reconnect);
    _reconnect();
  }

  @override
  void dispose() {
    _isolate.removeListener(_reconnect);
    serviceManager.connectedState.removeListener(_reconnect);
    _inspector?.dispose();
    super.dispose();
  }

  void _reconnect() {
    final service = serviceManager.service;
    final isConnected = serviceManager.connectedState.value.connected;
    final id = isConnected && service != null ? _isolate.value?.id : null;
    if (id == _isolateId) return;
    _inspector?.dispose();
    setState(() {
      _isolateId = id;
      _inspector = id == null
          ? null
          : InspectorController(VmConnection(service!, id));
    });
  }

  @override
  Widget build(BuildContext context) => switch (_inspector) {
    null => const Hint('Waiting for a running app.'),
    final inspector => InspectorScreen(
      inspector,
      key: ObjectKey(inspector),
    ),
  };
}
