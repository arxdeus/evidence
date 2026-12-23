import 'package:evidence_devtools_extension/src/heap/snapshot.dart';
import 'package:evidence_devtools_extension/src/ui/graph_layout.dart';
import 'package:evidence_devtools_extension/src/ui/style.dart';
import 'package:material_ui/material_ui.dart';

/// Draws an arrow from every fact to the rules that read it.
class EdgePainter extends CustomPainter {
  /// Creates a painter. It paints again with every step of [flow].
  const EdgePainter({
    required this.facts,
    required this.layout,
    required this.places,
    required this.selected,
    required this.changed,
    required this.flow,
    required this.colors,
  }) : super(repaint: flow);

  /// The facts and rules by their identity.
  final Map<int, FactInfo> facts;

  /// Which way the edges take.
  final GraphLayout layout;

  /// Where the nodes and the bends of the edges are.
  final Map<int, Rect> places;

  /// The node whose edges stand out.
  final int? selected;

  /// The nodes with a new value. Lights run to the rules among them.
  final Set<int> changed;

  /// The position of the lights, from 0 to 1.
  final Animation<double> flow;

  /// The colors of the theme.
  final ColorScheme colors;

  @override
  void paint(Canvas canvas, Size size) {
    for (final reader in facts.values) {
      if (!places.containsKey(reader.id)) continue;
      for (final input in reader.inputs) {
        if (places.containsKey(input)) _drawEdge(canvas, facts[input]!, reader);
      }
    }
  }

  void _drawEdge(Canvas canvas, FactInfo input, FactInfo reader) {
    final isMarked = input.id == selected || reader.id == selected;
    final opacity = isMarked ? 1.0 : 0.55;
    final start = colors.ofFact(input);
    final end = colors.ofFact(reader);
    final from = places[input.id]!.centerRight;
    final to = places[reader.id]!.centerLeft;
    final path = _connect(from, to - const Offset(_arrowLength, 0), [
      for (final bend in layout.bendsBetween(input.id, reader.id))
        places[bend]!,
    ]);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = isMarked ? 2.5 : 1.5
      ..shader = LinearGradient(
        colors: [
          start.withValues(alpha: opacity),
          end.withValues(alpha: opacity),
        ],
      ).createShader(Rect.fromPoints(from, to).inflate(1));
    canvas
      ..drawPath(reader.isLive ? path : _dash(path), paint)
      ..drawPath(
        _arrowAt(to),
        Paint()..color = end.withValues(alpha: opacity),
      );
    if (changed.contains(reader.id) && flow.value < 1) {
      _drawLight(canvas, path, end);
    }
  }

  void _drawLight(Canvas canvas, Path path, Color color) {
    final metric = path.computeMetrics().first;
    final progress = Curves.easeInOut.transform(flow.value);
    final position = metric
        .getTangentForOffset(metric.length * progress)!
        .position;
    canvas
      ..drawCircle(
        position,
        9,
        Paint()
          ..color = color.withValues(alpha: 0.5)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
      )
      ..drawCircle(position, 3.5, Paint()..color = color);
  }

  static const _arrowLength = 8.0;

  static Path _arrowAt(Offset tip) => Path()
    ..moveTo(tip.dx, tip.dy)
    ..relativeLineTo(-_arrowLength, -4)
    ..relativeLineTo(0, 8)
    ..close();

  /// A smooth line through [bends], straight inside of them.
  static Path _connect(Offset from, Offset to, List<Rect> bends) {
    final path = Path()..moveTo(from.dx, from.dy);
    var last = from;
    void curveTo(Offset next) {
      final middle = (last.dx + next.dx) / 2;
      path.cubicTo(middle, last.dy, middle, next.dy, next.dx, next.dy);
      last = next;
    }

    for (final bend in bends) {
      curveTo(bend.centerLeft);
      curveTo(bend.centerRight);
    }
    curveTo(to);
    return path;
  }

  static Path _dash(Path path) {
    final dashes = Path();
    for (final metric in path.computeMetrics()) {
      for (var start = 0.0; start < metric.length; start += 9) {
        dashes.addPath(metric.extractPath(start, start + 5), Offset.zero);
      }
    }
    return dashes;
  }

  @override
  bool shouldRepaint(EdgePainter old) =>
      old.facts != facts || old.selected != selected || old.colors != colors;
}
