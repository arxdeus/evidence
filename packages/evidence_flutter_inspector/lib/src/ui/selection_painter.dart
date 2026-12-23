import 'package:evidence_flutter_inspector/src/ui/style.dart';
import 'package:material_ui/material_ui.dart';

/// Draws a frame with a name around the selected widget.
final class SelectionPainter extends CustomPainter {
  /// Creates a painter for a widget at [bounds].
  const SelectionPainter({
    required this.bounds,
    required this.label,
    required this.color,
  });

  /// The place of the widget on the screen.
  final Rect bounds;

  /// The name of the widget.
  final String label;

  /// The color of the frame.
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..drawRect(bounds, Paint()..color = color.withValues(alpha: 0.14))
      ..drawRect(
        bounds,
        Paint()
          ..color = color
          ..strokeWidth = 2
          ..style = PaintingStyle.stroke,
      );
    final text = TextPainter(
      text: TextSpan(
        text: label,
        style: InspectorText.caption.copyWith(color: Colors.black),
      ),
      maxLines: 1,
      ellipsis: '…',
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: (size.width - 16).clamp(0, double.infinity));
    _paintLabel(canvas, size, text);
    text.dispose();
  }

  void _paintLabel(Canvas canvas, Size size, TextPainter text) {
    final width = text.width + 8;
    final height = text.height + 4;
    final maxLeft = (size.width - width).clamp(0.0, double.infinity);
    // Above the widget, or inside it at the top of the screen.
    final top = bounds.top >= height ? bounds.top - height : bounds.top;
    final place = Offset(bounds.left.clamp(0.0, maxLeft), top);
    canvas.drawRect(place & Size(width, height), Paint()..color = color);
    text.paint(canvas, place + const Offset(4, 2));
  }

  @override
  bool shouldRepaint(SelectionPainter old) =>
      old.bounds != bounds || old.label != label || old.color != color;
}
