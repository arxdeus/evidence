import 'dart:math';

import 'package:devtools_app_shared/ui.dart';
import 'package:evidence_devtools_extension/src/heap/collector.dart';
import 'package:evidence_devtools_extension/src/heap/snapshot.dart';
import 'package:evidence_devtools_extension/src/inspector_controller.dart';
import 'package:evidence_devtools_extension/src/ui/common.dart';
import 'package:evidence_devtools_extension/src/ui/graph_edges.dart';
import 'package:evidence_devtools_extension/src/ui/graph_layout.dart';
import 'package:evidence_devtools_extension/src/ui/style.dart';
import 'package:material_ui/material_ui.dart';

const _nodeSize = Size(200, 52);
const _gap = Size(90, 22);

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
        'No rule has read a fact yet.',
        icon: Icons.hub_outlined,
      );
    }
    if (nodes.length > _maxNodes) {
      return Hint(
        '${nodes.length} connected facts are too many for one picture.\n'
        'Select one in the list of facts to see only what belongs to it.',
        icon: Icons.hub_outlined,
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

class _Canvas extends StatefulWidget {
  const _Canvas({
    required this.facts,
    required this.layout,
    required this.selected,
    required this.onSelect,
  });

  final Map<int, FactInfo> facts;
  final GraphLayout layout;
  final int? selected;
  final void Function(int id) onSelect;

  @override
  State<_Canvas> createState() => _CanvasState();
}

class _CanvasState extends State<_Canvas> with SingleTickerProviderStateMixin {
  /// Moves the lights along the edges to the rules that have changed.
  late final _flow = AnimationController(
    vsync: this,
    duration: flashDuration,
    value: 1,
  );
  Set<int> _changed = const {};

  @override
  void didUpdateWidget(_Canvas old) {
    super.didUpdateWidget(old);
    if (identical(old.facts, widget.facts)) return;
    _changed = {
      for (final fact in widget.facts.values)
        if (old.facts[fact.id] case final before? when _differ(before, fact))
          fact.id,
    };
    if (_changed.isEmpty || MediaQuery.disableAnimationsOf(context)) return;
    _flow.forward(from: 0).ignore();
  }

  static bool _differ(FactInfo before, FactInfo after) =>
      before.value != after.value;

  @override
  void dispose() {
    _flow.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      Positioned.fill(
        child: CustomPaint(
          painter: _GridPainter(Theme.of(context).colorScheme.hairline),
        ),
      ),
      LayoutBuilder(
        builder: (context, constraints) => InteractiveViewer(
          constrained: false,
          minScale: 0.2,
          boundaryMargin: const EdgeInsets.all(400),
          child: _buildNodes(context, constraints.biggest),
        ),
      ),
      const Positioned(left: defaultSpacing, bottom: 12, child: _Legend()),
    ],
  );

  Widget _buildNodes(BuildContext context, Size viewport) {
    final size = _sizeFor(viewport);
    final places = _placeIn(size);
    return SizedBox.fromSize(
      size: size,
      child: CustomPaint(
        painter: EdgePainter(
          facts: widget.facts,
          layout: widget.layout,
          places: places,
          selected: widget.selected,
          changed: _changed,
          flow: _flow,
          colors: Theme.of(context).colorScheme,
        ),
        child: Stack(
          children: [
            for (final MapEntry(key: id, value: place) in places.entries)
              if (widget.facts[id] case final fact?)
                Positioned.fromRect(
                  key: ValueKey(id),
                  rect: place,
                  child: _Node(
                    fact,
                    isSelected: id == widget.selected,
                    onTap: () => widget.onSelect(id),
                  ),
                ),
          ],
        ),
      ),
    );
  }

  List<List<int>> get _layers => widget.layout.layers;

  Size get _contentSize {
    final rows = _layers.map((layer) => layer.length).fold(0, max);
    return Size(
      _layers.length * (_nodeSize.width + _gap.width) - _gap.width,
      rows * (_nodeSize.height + _gap.height) - _gap.height,
    );
  }

  /// At least the visible area, so that a small graph is in the middle.
  Size _sizeFor(Size viewport) => Size(
    max(viewport.width, _contentSize.width + 2 * largeSpacing),
    max(viewport.height, _contentSize.height + 2 * largeSpacing),
  );

  /// The places of the nodes and the bends. Every layer is a column.
  Map<int, Rect> _placeIn(Size size) {
    final left = (size.width - _contentSize.width) / 2;
    return {
      for (final (column, layer) in _layers.indexed)
        for (final (row, node) in layer.indexed)
          node:
              Offset(
                left + column * (_nodeSize.width + _gap.width),
                size.height / 2 +
                    (row - layer.length / 2) *
                        (_nodeSize.height + _gap.height) +
                    _gap.height / 2,
              ) &
              _nodeSize,
    };
  }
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
    final color = colors.ofFact(fact);
    return Flash(
      trigger: fact.value,
      color: color,
      borderRadius: panelRadius,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: panelRadius,
          boxShadow: [
            BoxShadow(
              color: isSelected
                  ? color.withValues(alpha: 0.45)
                  : colors.shadow.withValues(alpha: 0.18),
              blurRadius: isSelected ? 18 : 8,
              offset: Offset(0, isSelected ? 0 : 2),
            ),
          ],
          gradient: LinearGradient(
            colors: [
              Color.alphaBlend(color.withValues(alpha: 0.24), colors.surface),
              Color.alphaBlend(color.withValues(alpha: 0.06), colors.surface),
            ],
          ),
          border: Border.all(
            color: color.withValues(alpha: isSelected ? 1 : 0.5),
            width: isSelected ? 2 : 1,
          ),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: panelRadius,
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: denseSpacing),
              child: Row(
                spacing: denseSpacing,
                children: [
                  FactBadge(fact, size: 26),
                  Expanded(child: _buildTexts(theme)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTexts(ThemeData theme) => Column(
    mainAxisAlignment: MainAxisAlignment.center,
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: borderPadding,
    children: [
      Text(
        fact.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.regularTextStyle.copyWith(fontWeight: FontWeight.w600),
      ),
      ValueText(fact),
    ],
  );
}

/// What the colors and the lines mean.
class _Legend extends StatelessWidget {
  const _Legend();

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Wrap(
      spacing: denseRowSpacing,
      children: [
        for (final kind in [ObjectKind.fact, ObjectKind.rule])
          Pill(kind.name, color: kind.colorIn(colors), icon: kind.icon),
        Pill('failed', color: colors.error, icon: Icons.priority_high),
        Pill(
          'dashed: computed on demand',
          color: colors.subtleTextColor,
          icon: Icons.more_horiz,
        ),
      ],
    );
  }
}

/// A grid of dots behind the graph.
class _GridPainter extends CustomPainter {
  const _GridPainter(this.color);

  final Color color;

  static const _step = 22.0;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    for (var x = _step / 2; x < size.width; x += _step) {
      for (var y = _step / 2; y < size.height; y += _step) {
        canvas.drawCircle(Offset(x, y), 1, paint);
      }
    }
  }

  @override
  bool shouldRepaint(_GridPainter old) => old.color != color;
}
