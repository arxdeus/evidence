import 'package:devtools_app_shared/ui.dart';
import 'package:evidence_devtools_extension/src/heap/collector.dart';
import 'package:evidence_devtools_extension/src/heap/snapshot.dart';
import 'package:evidence_devtools_extension/src/inspector_controller.dart';
import 'package:evidence_devtools_extension/src/ui/common.dart';
import 'package:material_ui/material_ui.dart';

/// Events with their listeners and pipelines with their tasks.
class EventsView extends StatelessWidget {
  /// Creates both lists.
  const EventsView(this.inspector, {super.key});

  /// The state of the tab.
  final InspectorController inspector;

  @override
  Widget build(BuildContext context) => Watch(
    inspector.snapshot,
    (context, snapshot) => Watch(
      inspector.selection,
      (context, selection) => snapshot == null
          ? const SizedBox()
          : _buildLists(context, snapshot, selection?.id),
    ),
  );

  Widget _buildLists(BuildContext context, Snapshot snapshot, int? selected) {
    final style = Theme.of(context).subtleTextStyle;
    return ListView(
      children: [
        _Title('Events (${snapshot.events.length})'),
        for (final (index, event) in snapshot.events.values.indexed)
          SelectableRow(
            index: index,
            isSelected: event.id == selected,
            onTap: () => inspector.select(Collector.events, event.id),
            children: [
              TextCell(event.name, flex: 3),
              TextCell(event.type, flex: 2, style: style),
              TextCell(
                'listeners: ${event.subscriptions.length}',
                flex: 3,
                style: style,
              ),
            ],
          ),
        _Title('Pipelines (${snapshot.pipelines.length})'),
        for (final (index, pipeline) in snapshot.pipelines.values.indexed)
          SelectableRow(
            index: index,
            isSelected: pipeline.id == selected,
            onTap: () => inspector.select(Collector.pipelines, pipeline.id),
            children: [
              TextCell(pipeline.name, flex: 3),
              TextCell(describeStage(pipeline), flex: 2, style: style),
              TextCell(describeTasks(pipeline), flex: 3, style: style),
            ],
          ),
      ],
    );
  }

  /// Whether [pipeline] accepts tasks.
  static String describeStage(PipelineInfo pipeline) => switch (pipeline) {
    PipelineInfo(isClosing: true) => 'disposed',
    PipelineInfo(isActive: true) => 'active',
    _ => 'not active',
  };

  /// What the tasks of [pipeline] are doing.
  static String describeTasks(PipelineInfo pipeline) => [
    'running: ${pipeline.running}',
    'waiting: ${pipeline.queued}',
    if (pipeline.canceled > 0) 'canceled: ${pipeline.canceled}',
  ].join(', ');
}

class _Title extends StatelessWidget {
  const _Title(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(denseSpacing),
    child: Text(text, style: Theme.of(context).boldTextStyle),
  );
}
