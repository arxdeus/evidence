import 'package:evidence/inspector.dart';
// The packages are released together, see fact_reading.dart.
// ignore: implementation_imports
import 'package:evidence/src/fact/fact.dart' show FactNode;
import 'package:evidence_flutter_inspector/src/inspection/fact_reading.dart';
import 'package:evidence_flutter_inspector/src/inspection/inspection.dart';
import 'package:evidence_flutter_inspector/src/ui/style.dart';
import 'package:material_ui/material_ui.dart';

/// A fact that the selected widget depends on.
///
/// Opens to show the inputs, the readers and the history. Each input and reader
/// leads to its own inputs and readers.
class FactCard extends StatefulWidget {
  /// Creates a card for [source].
  const FactCard({
    required this.inspector,
    required this.source,
    this.isInitiallyOpen = false,
    super.key,
  });

  /// Reads the facts behind this one.
  final Inspector inspector;

  /// The fact and the widget that listens to it.
  final FactSource source;

  /// Whether to show the details at first.
  final bool isInitiallyOpen;

  @override
  State<FactCard> createState() => _FactCardState();
}

class _FactCardState extends State<FactCard> {
  late bool _isOpen = widget.isInitiallyOpen;

  /// The facts opened one after another, starting below the own one.
  final _path = <FactNode<Object?>>[];

  void _toggle() => setState(() {
    _isOpen = !_isOpen;
    _path.clear();
  });

  void _open(FactNode<Object?> fact) => setState(() => _path.add(fact));

  /// Goes back until [length] opened facts are left.
  void _backTo(int length) =>
      setState(() => _path.removeRange(length, _path.length));

  @override
  Widget build(BuildContext context) {
    final FactSource(:reading, :relation, :widgetName) = widget.source;
    final color = reading.status.color;
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: InspectorColors.card,
        borderRadius: cardRadius,
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _toggle,
            child: Row(
              children: [
                Expanded(child: _FactLine(reading)),
                Icon(_isOpen ? Icons.expand_less : Icons.expand_more, size: 18),
              ],
            ),
          ),
          Text(
            'Read by $widgetName (${relation.label})',
            style: InspectorText.caption,
          ),
          if (_isOpen) ..._buildDetails(reading),
        ],
      ),
    );
  }

  List<Widget> _buildDetails(FactReading own) {
    if (_path.isEmpty) return [_FactDetails(own, onOpen: _open)];
    final opened = FactReading(widget.inspector, _path.last);
    return [
      const SizedBox(height: 6),
      Row(
        children: [
          ToolButton(
            Icons.arrow_back,
            tooltip: 'Back',
            onPressed: () => _backTo(_path.length - 1),
          ),
          Expanded(
            child: Wrap(
              spacing: 4,
              runSpacing: 4,
              children: [
                Pill(
                  own.label,
                  color: InspectorColors.subtle,
                  onTap: () => _backTo(0),
                ),
                for (final (index, fact) in _path.indexed)
                  Pill(
                    FactReading.labelOf(fact),
                    color: index == _path.length - 1
                        ? InspectorColors.text
                        : InspectorColors.subtle,
                    onTap: () => _backTo(index + 1),
                  ),
              ],
            ),
          ),
        ],
      ),
      _FactLine(opened),
      _FactDetails(opened, onOpen: _open),
    ];
  }
}

/// The name and the value of a fact.
class _FactLine extends StatelessWidget {
  const _FactLine(this.reading);

  final FactReading reading;

  @override
  Widget build(BuildContext context) => Row(
    spacing: 6,
    children: [
      Icon(
        reading.isDerived ? Icons.functions : Icons.edit_outlined,
        size: 14,
        color: reading.isDerived ? InspectorColors.rule : InspectorColors.fact,
      ),
      Flexible(child: Text(reading.label, style: InspectorText.body)),
      Flexible(
        child: Text(
          reading.value,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: InspectorText.body.copyWith(
            color: reading.status.color,
          ),
        ),
      ),
    ],
  );
}

/// Why a fact has its value and who depends on it.
class _FactDetails extends StatelessWidget {
  const _FactDetails(this.reading, {required this.onOpen});

  final FactReading reading;
  final ValueChanged<FactNode<Object?>> onOpen;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const SizedBox(height: 6),
      Text(
        reading.reason,
        style: InspectorText.body.copyWith(
          color: reading.status.color,
        ),
      ),
      Text(
        'Listeners and rules: ${reading.listenerCount}',
        style: InspectorText.caption,
      ),
      if (reading.inputs.isNotEmpty) ...[
        const SectionTitle('Reads'),
        for (final input in reading.inputs)
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => onOpen(input.fact),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(
                children: [
                  Expanded(child: _FactLine(input)),
                  const Icon(Icons.chevron_right, size: 16),
                ],
              ),
            ),
          ),
      ],
      if (reading.dependents.isNotEmpty) ...[
        const SectionTitle('Read by rules'),
        Wrap(
          spacing: 4,
          runSpacing: 4,
          children: [
            for (final rule in reading.dependents)
              Pill(
                FactReading.labelOf(rule),
                color: InspectorColors.rule,
                onTap: () => onOpen(rule),
              ),
          ],
        ),
      ],
      if (reading.history.isNotEmpty) ...[
        const SectionTitle('Last changes'),
        for (final entry in reading.history)
          Text(
            '${formatTime(entry.at)}  ${entry.detail}',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: InspectorText.caption,
          ),
      ],
    ],
  );
}

/// The title of a part of the panel.
class SectionTitle extends StatelessWidget {
  /// Creates a title.
  const SectionTitle(this.text, {super.key});

  /// The title.
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8, bottom: 4),
    child: Text(
      text,
      style: InspectorText.caption.copyWith(fontWeight: FontWeight.w600),
    ),
  );
}

/// The local time of day of [time].
String formatTime(DateTime time) =>
    time.toLocal().toIso8601String().substring(11, 19);
