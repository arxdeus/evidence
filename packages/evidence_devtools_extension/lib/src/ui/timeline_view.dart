import 'package:devtools_app_shared/ui.dart';
import 'package:evidence_devtools_extension/src/connection/timeline.dart';
import 'package:evidence_devtools_extension/src/inspector_controller.dart';
import 'package:evidence_devtools_extension/src/ui/common.dart';
import 'package:material_ui/material_ui.dart';

/// What has changed and which events were emitted, the newest first.
class TimelineView extends StatefulWidget {
  /// Creates the list.
  const TimelineView(this.inspector, {super.key});

  /// The state of the tab.
  final InspectorController inspector;

  @override
  State<TimelineView> createState() => _TimelineViewState();
}

class _TimelineViewState extends State<TimelineView> {
  TimelineEntry? _chosen;

  InspectorController get _inspector => widget.inspector;

  void _choose(TimelineEntry entry) {
    setState(() => _chosen = entry);
    _inspector.selectAny(entry.id);
  }

  @override
  Widget build(BuildContext context) => Watch(
    _inspector.timelineStatus,
    (context, status) => switch (status) {
      TimelineStatus.unknown => const Hint('Asking the app…'),
      TimelineStatus.unavailable => const Hint(
        'The app does not record changes.\n'
        'Call enableEvidenceTimeline() from package:evidence_devtools in main '
        'and restart the app.',
      ),
      TimelineStatus.recording || TimelineStatus.paused => Column(
        children: [
          _buildToolbar(isPaused: status == TimelineStatus.paused),
          Expanded(child: Watch(_inspector.visibleEntries, _buildRows)),
          if (_chosen case final entry?) _Origin(entry),
        ],
      ),
    },
  );

  Widget _buildToolbar({required bool isPaused}) => Padding(
    padding: const EdgeInsets.all(densePadding),
    child: Row(
      spacing: denseSpacing,
      children: [
        DevToolsButton(
          icon: isPaused ? Icons.play_arrow : Icons.pause,
          label: isPaused ? 'Resume' : 'Pause',
          onPressed: _inspector.toggleRecording,
        ),
        DevToolsButton(
          icon: Icons.block,
          label: 'Clear',
          onPressed: () {
            setState(() => _chosen = null);
            _inspector.clearTimeline();
          },
        ),
        Watch(
          _inspector.hasStacks,
          (context, hasStacks) => DevToolsToggleButton(
            icon: Icons.code,
            label: 'Record origins',
            message: 'Record the calls that lead to a change. Slows the app',
            isSelected: hasStacks,
            onPressed: () => _inspector.hasStacks.value = !hasStacks,
          ),
        ),
      ],
    ),
  );

  Widget _buildRows(BuildContext context, List<TimelineEntry> entries) {
    if (entries.isEmpty) return const Hint('Nothing has happened yet.');
    return ListView.builder(
      itemExtent: defaultRowHeight,
      itemCount: entries.length,
      itemBuilder: (context, index) {
        final entry = entries[entries.length - 1 - index];
        return _EntryRow(
          entry,
          name: _inspector.nameOf(entry),
          isSelected: identical(entry, _chosen),
          onTap: () => _choose(entry),
        );
      },
    );
  }
}

class _EntryRow extends StatelessWidget {
  const _EntryRow(
    this.entry, {
    required this.name,
    required this.isSelected,
    required this.onTap,
  });

  final TimelineEntry entry;
  final String name;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SelectableRow(
      // Keeps the color of a row while newer ones appear above it.
      index: entry.number,
      isSelected: isSelected,
      onTap: onTap,
      children: [
        SizedBox(
          width: 90,
          child: Text(
            formatTime(entry.time),
            style: theme.subtleFixedFontStyle,
          ),
        ),
        DevToolsTooltip(
          message: switch (entry.kind) {
            EntryKind.write => 'Written by the app',
            EntryKind.rule => 'New result of a rule',
            EntryKind.event => 'Event',
          },
          child: Icon(switch (entry.kind) {
            EntryKind.write => Icons.edit_outlined,
            EntryKind.rule => Icons.functions,
            EntryKind.event => Icons.bolt,
          }, size: defaultIconSize),
        ),
        TextCell(name, flex: 2),
        TextCell(
          entry.before == null
              ? entry.after
              : '${entry.before} → ${entry.after}',
          flex: 4,
          style: theme.fixedFontStyle,
        ),
      ],
    );
  }
}

/// The calls that led to an entry.
class _Origin extends StatelessWidget {
  const _Origin(this.entry);

  final TimelineEntry entry;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    constraints: const BoxConstraints(maxHeight: 160),
    padding: const EdgeInsets.all(denseSpacing),
    decoration: BoxDecoration(
      border: Border(top: defaultBorderSide(Theme.of(context))),
    ),
    child: SingleChildScrollView(
      child: SelectableText(
        entry.frames.isEmpty
            ? 'No origin. Turn on "Record origins" to see it for new entries.'
            : entry.frames.join('\n'),
        style: Theme.of(context).fixedFontStyle,
      ),
    ),
  );
}

/// The time of day with milliseconds.
String formatTime(DateTime time) {
  String pad(int number, [int width = 2]) => '$number'.padLeft(width, '0');
  return '${pad(time.hour)}:${pad(time.minute)}:${pad(time.second)}'
      '.${pad(time.millisecond, 3)}';
}
