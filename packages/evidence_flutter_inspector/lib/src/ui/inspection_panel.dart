import 'package:evidence/inspector.dart';
import 'package:evidence_flutter_inspector/src/inspection/inspection.dart';
import 'package:evidence_flutter_inspector/src/ui/fact_card.dart';
import 'package:evidence_flutter_inspector/src/ui/style.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Shows an [Inspection].
class InspectionPanel extends StatelessWidget {
  /// Creates the panel.
  const InspectionPanel({
    required this.inspector,
    required this.inspection,
    required this.isPaused,
    required this.isExpanded,
    required this.onDrag,
    required this.onSelect,
    required this.onPause,
    required this.onExpand,
    required this.onClose,
    super.key,
  });

  /// Reads the facts behind the listed ones.
  final Inspector inspector;

  /// What to show.
  final Inspection inspection;

  /// Whether [inspection] stays as it is.
  final bool isPaused;

  /// Whether the panel is large.
  final bool isExpanded;

  /// Moves the panel.
  final GestureDragUpdateCallback onDrag;

  /// Selects another widget.
  final ValueChanged<TreeLayer> onSelect;

  /// Changes [isPaused].
  final VoidCallback onPause;

  /// Changes [isExpanded].
  final VoidCallback onExpand;

  /// Ends the inspection.
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _buildHeader(),
      _Layers(inspection, onSelect: onSelect),
      Expanded(
        child: ListView(
          // Another widget starts at the top.
          key: ObjectKey(inspection.selected.element),
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
          children: [
            Text(
              inspection.summary,
              style: InspectorText.body.copyWith(color: _summaryColor),
            ),
            ..._buildSources(),
            ..._buildWidgetDetails(),
          ],
        ),
      ),
    ],
  );

  Color get _summaryColor => inspection.hasFailure
      ? InspectorColors.error
      : inspection.facts.isEmpty
      ? InspectorColors.subtle
      : InspectorColors.live;

  Widget _buildHeader() {
    final parent = inspection.parent;
    return GestureDetector(
      key: const ValueKey('evidence_inspector_handle'),
      behavior: HitTestBehavior.opaque,
      onPanUpdate: onDrag,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 4, 0),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    inspection.selected.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: InspectorText.title,
                  ),
                  Text(
                    '${isPaused ? 'Paused at ' : ''}'
                    '${formatTime(inspection.time)}',
                    style: InspectorText.caption,
                  ),
                ],
              ),
            ),
            ToolButton(
              Icons.arrow_upward,
              tooltip: 'Select the widget above',
              onPressed: parent == null ? null : () => onSelect(parent),
            ),
            ToolButton(
              isPaused ? Icons.play_arrow : Icons.pause,
              tooltip: isPaused ? 'Follow changes' : 'Pause',
              onPressed: onPause,
            ),
            _CopyButton(inspection),
            ToolButton(
              isExpanded ? Icons.unfold_less : Icons.unfold_more,
              tooltip: isExpanded ? 'Make smaller' : 'Make larger',
              onPressed: onExpand,
            ),
            ToolButton(
              Icons.close,
              tooltip: 'Close the inspector',
              onPressed: onClose,
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildSources() {
    final Inspection(:facts, :others) = inspection;
    // Open the failed one, or the only one.
    final opened =
        facts.where((it) => it.hasFailed).firstOrNull ??
        (facts.length == 1 ? facts.first : null);
    return [
      if (facts.isNotEmpty) SectionTitle('Facts (${facts.length})'),
      for (final source in facts)
        FactCard(
          key: ObjectKey(source.reading.fact),
          inspector: inspector,
          source: source,
          isInitiallyOpen: identical(source, opened),
        ),
      if (others.isNotEmpty) SectionTitle('Other sources (${others.length})'),
      for (final OtherSource(:name, :value, :relation, :widgetName) in others)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Text.rich(
            TextSpan(
              text: value == null ? name : '$name = $value',
              style: InspectorText.body,
              children: [
                TextSpan(
                  text: '\nRead by $widgetName (${relation.label})',
                  style: InspectorText.caption,
                ),
              ],
            ),
          ),
        ),
      if (inspection.isTruncated)
        const Text(
          'There are too many widgets inside to look at all of them. '
          'Select a smaller one.',
          style: InspectorText.caption,
        ),
    ];
  }

  List<Widget> _buildWidgetDetails() {
    final Inspection(:bounds, :keyLabel, :location, :inherited) = inspection;
    return [
      const SectionTitle('Widget'),
      if (bounds != null)
        Text(
          'Size: ${bounds.width.round()} × ${bounds.height.round()}',
          style: InspectorText.caption,
        ),
      if (keyLabel != null)
        Text('Key: $keyLabel', style: InspectorText.caption),
      if (location != null)
        Text('Created at: $location', style: InspectorText.caption),
      if (inherited.isNotEmpty)
        Text(
          'Inherits from: ${inherited.join(', ')}',
          style: InspectorText.caption,
        ),
    ];
  }
}

/// The way from the tapped widget to the root of the page.
class _Layers extends StatefulWidget {
  const _Layers(this.inspection, {required this.onSelect});

  final Inspection inspection;
  final ValueChanged<TreeLayer> onSelect;

  @override
  State<_Layers> createState() => _LayersState();
}

class _LayersState extends State<_Layers> {
  bool _showsAll = false;

  @override
  Widget build(BuildContext context) {
    final Inspection(:layers, :selected) = widget.inspection;
    return SizedBox(
      height: 34,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        children: [
          Pill(
            _showsAll ? 'Only important' : 'All ${layers.length}',
            color: InspectorColors.subtle,
            onTap: () => setState(() => _showsAll = !_showsAll),
          ),
          for (final layer in layers)
            if (_showsAll || layer.isImportant || identical(layer, selected))
              Padding(
                padding: const EdgeInsets.only(left: 4),
                child: Pill(
                  layer.name,
                  color: identical(layer, selected)
                      ? InspectorColors.text
                      : layer.isReactive
                      ? InspectorColors.live
                      : InspectorColors.subtle,
                  onTap: () => widget.onSelect(layer),
                ),
              ),
        ],
      ),
    );
  }
}

/// Copies a report and confirms it until another widget is selected.
class _CopyButton extends StatefulWidget {
  const _CopyButton(this.inspection);

  final Inspection inspection;

  @override
  State<_CopyButton> createState() => _CopyButtonState();
}

class _CopyButtonState extends State<_CopyButton> {
  Element? _copied;

  Future<void> _copy() async {
    final Inspection(:selected, :toReport) = widget.inspection;
    await Clipboard.setData(ClipboardData(text: toReport()));
    if (mounted) setState(() => _copied = selected.element);
  }

  @override
  Widget build(BuildContext context) {
    final isCopied = identical(_copied, widget.inspection.selected.element);
    return ToolButton(
      isCopied ? Icons.check : Icons.copy,
      tooltip: isCopied ? 'Copied' : 'Copy a report',
      onPressed: _copy,
    );
  }
}
