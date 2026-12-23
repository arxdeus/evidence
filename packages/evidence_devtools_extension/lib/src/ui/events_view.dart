import 'dart:math';

import 'package:devtools_app_shared/ui.dart';
import 'package:evidence_devtools_extension/src/heap/collector.dart';
import 'package:evidence_devtools_extension/src/heap/snapshot.dart';
import 'package:evidence_devtools_extension/src/inspector_controller.dart';
import 'package:evidence_devtools_extension/src/ui/common.dart';
import 'package:evidence_devtools_extension/src/ui/style.dart';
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

  Widget _buildLists(BuildContext context, Snapshot snapshot, int? selected) =>
      ListView(
        padding: const EdgeInsets.only(bottom: denseSpacing),
        children: [
          _Title('Events', snapshot.events.length, ObjectKind.event),
          for (final event in snapshot.events.values)
            _EventRow(
              event,
              isSelected: event.id == selected,
              onTap: () => inspector.select(Collector.events, event.id),
            ),
          _Title('Pipelines', snapshot.pipelines.length, ObjectKind.pipeline),
          for (final pipeline in snapshot.pipelines.values)
            _PipelineRow(
              pipeline,
              isSelected: pipeline.id == selected,
              onTap: () => inspector.select(Collector.pipelines, pipeline.id),
            ),
        ],
      );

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
  const _Title(this.text, this.count, this.kind);

  final String text;
  final int count;
  final ObjectKind kind;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 14, 12, 6),
    child: Row(
      spacing: denseSpacing,
      children: [
        Caption(text),
        Pill('$count', color: kind.colorIn(Theme.of(context).colorScheme)),
      ],
    ),
  );
}

class _EventRow extends StatelessWidget {
  const _EventRow(this.event, {required this.isSelected, required this.onTap});

  final EventInfo event;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final color = ObjectKind.event.colorIn(colors);
    final count = event.subscriptions.length;
    return SelectableRow(
      isSelected: isSelected,
      onTap: onTap,
      accent: color,
      children: [
        KindBadge(ObjectKind.event.icon, color: color),
        TextCell(
          event.name,
          flex: 3,
          style: theme.regularTextStyle.copyWith(fontWeight: FontWeight.w500),
        ),
        TextCell(event.type, flex: 2, style: theme.subtleFixedFontStyle),
        Expanded(
          flex: 3,
          child: Align(
            alignment: Alignment.centerLeft,
            child: count == 0
                ? Pill('nobody listens', color: colors.subtleTextColor)
                : Pill(
                    'listeners: $count',
                    color: colors.live,
                    icon: Icons.hearing,
                  ),
          ),
        ),
      ],
    );
  }
}

class _PipelineRow extends StatelessWidget {
  const _PipelineRow(
    this.pipeline, {
    required this.isSelected,
    required this.onTap,
  });

  final PipelineInfo pipeline;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final color = ObjectKind.pipeline.colorIn(colors);
    final isActive = pipeline.isActive && !pipeline.isClosing;
    return SelectableRow(
      isSelected: isSelected,
      onTap: onTap,
      accent: color,
      children: [
        KindBadge(ObjectKind.pipeline.icon, color: color),
        TextCell(
          pipeline.name,
          flex: 3,
          style: theme.regularTextStyle.copyWith(fontWeight: FontWeight.w500),
        ),
        Expanded(
          flex: 2,
          child: Align(
            alignment: Alignment.centerLeft,
            child: Pill(
              EventsView.describeStage(pipeline),
              color: isActive ? colors.live : colors.subtleTextColor,
            ),
          ),
        ),
        Expanded(flex: 3, child: _Tasks(pipeline, color: color)),
      ],
    );
  }
}

/// One dot for every task: full while it runs, empty while it waits.
class _Tasks extends StatelessWidget {
  const _Tasks(this.pipeline, {required this.color});

  final PipelineInfo pipeline;
  final Color color;

  static const _maxDots = 12;

  @override
  Widget build(BuildContext context) {
    final count = pipeline.running + pipeline.queued;
    return Row(
      spacing: densePadding,
      children: [
        for (var i = 0; i < min(count, _maxDots); i++)
          Container(
            width: 9,
            height: 9,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: i < pipeline.running ? color : null,
              border: Border.all(color: color, width: 1.5),
            ),
          ),
        Flexible(
          child: Text(
            EventsView.describeTasks(pipeline),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).subtleTextStyle,
          ),
        ),
      ],
    );
  }
}
