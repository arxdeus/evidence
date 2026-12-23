import 'package:devtools_app_shared/ui.dart';
import 'package:evidence_devtools_extension/src/heap/collector.dart';
import 'package:evidence_devtools_extension/src/heap/snapshot.dart';
import 'package:evidence_devtools_extension/src/inspector_controller.dart';
import 'package:evidence_devtools_extension/src/ui/common.dart';
import 'package:evidence_devtools_extension/src/ui/graph_layout.dart';
import 'package:material_ui/material_ui.dart';

const _nodeSize = Size(180, 40);
const _gap = Size(70, 14);

/// More nodes would be slow to draw and impossible to read.
const _maxNodes = 300;

/// What reads what: facts on the left, rules to the right of their inputs.
class GraphView extends StatelessWidget {
  /// Creates the graph.
  const GraphView(this.inspector, {super.key});

  /// The state of the tab.
  final InspectorController inspector;

  @override
  Widget build(BuildContext context) => Watch(
    inspector.snapshot,
    (context, snapshot) => Watch(
      inspector.selection,
      (context, selection) => snapshot == null
          ? const SizedBox()
          : _buildGraph(context, snapshot.facts, selection?.id),
    ),
  );

  Widget _buildGraph(
    BuildContext context,
    Map<int, FactInfo> facts,
    int? selected,
  ) {
    final nodes = _choose(facts, selected);
    if (nodes.isEmpty) {
      return const Hint(
        'No rule has read a fact yet, or the selected fact is not connected.',
      );
    }
    if (nodes.length > _maxNodes) {
      return Hint(
        '${nodes.length} connected facts are too many for one picture.\n'
        'Select one in the list of facts to see only what belongs to it.',
      );
    }
    final layout = GraphLayout.of(nodes, (node) => facts[node]!.inputs);
    return _Canvas(
      facts: facts,
      layout: layout,
      selected: selected,
      onSelect: (id) => inspector.select(Collector.facts, id),
    );
  }

  /// The relatives of the selected fact, or everything that is connected.
  static Set<int> _choose(Map<int, FactInfo> facts, int? selected) {
    Iterable<int> inputsOf(int id) => facts[id]?.inputs ?? const [];
    Iterable<int> readersOf(int id) => facts[id]?.readers ?? const [];
    final all = {
      for (final fact in facts.values)
        if (fact.inputs.isNotEmpty || fact.readers.isNotEmpty) fact.id,
    };
    if (selected == null || !all.contains(selected)) return all;
    return relatedTo(
      selected,
      inputsOf: inputsOf,
      readersOf: readersOf,
    ).where(facts.containsKey).toSet();
  }
}

class _Canvas extends StatelessWidget {
  _Canvas({
    required this.facts,
    required this.layout,
    required this.selected,
    required this.onSelect,
  });

  final Map<int, FactInfo> facts;
  final GraphLayout layout;
  final int? selected;
  final void Function(int id) onSelect;

  late final int _height = layout.layers.fold(
    0,
    (height, layer) => layer.length > height ? layer.length : height,
  );

  late final Size _size = Size(
    layout.layers.length * (_nodeSize.width + _gap.width) + _gap.width,
    _height * (_nodeSize.height + _gap.height) + _gap.height,
  );

  /// The places of the nodes. A short layer is in the middle.
  late final Map<int, Rect> _places = {
    for (final (column, layer) in layout.layers.indexed)
      for (final (row, node) in layer.indexed)
        node:
            Offset(
              _gap.width / 2 + column * (_nodeSize.width + _gap.width),
              _gap.height +
                  (row + (_height - layer.length) / 2) *
                      (_nodeSize.height + _gap.height),
            ) &
            _nodeSize,
  };

  @override
  Widget build(BuildContext context) => InteractiveViewer(
    constrained: false,
    minScale: 0.2,
    boundaryMargin: const EdgeInsets.all(400),
    child: SizedBox.fromSize(
      size: _size,
      child: CustomPaint(
        painter: _EdgePainter(
          facts: facts,
          places: _places,
          selected: selected,
          colors: Theme.of(context).colorScheme,
        ),
        child: Stack(
          children: [
            for (final MapEntry(key: id, value: place) in _places.entries)
              Positioned.fromRect(
                rect: place,
                child: _Node(
                  facts[id]!,
                  isSelected: id == selected,
                  onTap: () => onSelect(id),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

class _Node extends StatelessWidget {
  const _Node(this.fact, {required this.isSelected, required this.onTap});

  final FactInfo fact;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Material(
      color: isSelected ? colors.selectedRowBackgroundColor : colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(densePadding),
        side: BorderSide(
          color: switch (fact) {
            FactInfo(hasFailed: true) => colors.error,
            FactInfo(isLive: true) => colors.primary,
            _ => colors.subtleTextColor,
          },
        ),
      ),
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: denseSpacing),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                fact.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.regularTextStyle,
              ),
              Text(
                fact.value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.subtleFixedFontStyle,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EdgePainter extends CustomPainter {
  const _EdgePainter({
    required this.facts,
    required this.places,
    required this.selected,
    required this.colors,
  });

  final Map<int, FactInfo> facts;
  final Map<int, Rect> places;
  final int? selected;
  final ColorScheme colors;

  @override
  void paint(Canvas canvas, Size size) {
    for (final MapEntry(key: reader, value: place) in places.entries) {
      final fact = facts[reader]!;
      for (final input in fact.inputs) {
        final source = places[input];
        if (source == null) continue;
        final isMarked = input == selected || reader == selected;
        canvas.drawPath(
          _connect(source.centerRight, place.centerLeft),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = isMarked ? 2 : 1
            ..color = fact.isLive ? colors.primary : colors.subtleTextColor,
        );
      }
    }
  }

  static Path _connect(Offset from, Offset to) {
    final middle = (from.dx + to.dx) / 2;
    return Path()
      ..moveTo(from.dx, from.dy)
      ..cubicTo(middle, from.dy, middle, to.dy, to.dx, to.dy);
  }

  @override
  bool shouldRepaint(_EdgePainter old) =>
      old.facts != facts || old.selected != selected || old.colors != colors;
}
