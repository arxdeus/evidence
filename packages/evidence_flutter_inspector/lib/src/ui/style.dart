import 'package:evidence_flutter_inspector/src/inspection/fact_reading.dart';
import 'package:material_ui/material_ui.dart';

/// The colors of the inspector, the same as in the tab of DevTools.
///
/// They do not follow the theme of the app: the panel must stand out from it.
abstract final class InspectorColors {
  /// The background of the panel.
  static const surface = Color(0xF2151926);

  /// The background of a card.
  static const card = Color(0x14FFFFFF);

  /// The borders.
  static const hairline = Color(0x33FFFFFF);

  /// The main text.
  static const text = Color(0xFFFFFFFF);

  /// Less important text.
  static const subtle = Color(0xA6FFFFFF);

  /// A value that the app writes.
  static const fact = Color(0xFF7FB0FF);

  /// A value that is computed.
  static const rule = Color(0xFFC3A1FF);

  /// Something is there.
  static const live = Color(0xFF7EE2A0);

  /// Something is absent.
  static const absent = Color(0xFFF2C063);

  /// Something has failed.
  static const error = Color(0xFFFF7B7B);
}

/// The colors of values.
extension StatusColor on FactStatus {
  /// The color of a value in this state.
  Color get color => switch (this) {
    FactStatus.present => InspectorColors.live,
    FactStatus.absent => InspectorColors.absent,
    FactStatus.failed => InspectorColors.error,
  };
}

/// The text styles of the inspector.
abstract final class InspectorText {
  /// The name of the selected widget.
  static const title = TextStyle(
    fontSize: 14,
    fontWeight: FontWeight.w600,
    color: InspectorColors.text,
  );

  /// Names and sentences.
  static const body = TextStyle(fontSize: 13, color: InspectorColors.text);

  /// Explanations.
  static const caption = TextStyle(
    fontSize: 11,
    color: InspectorColors.subtle,
  );
}

/// The corners of cards.
const cardRadius = BorderRadius.all(Radius.circular(8));

/// The corners of the panel.
const panelRadius = BorderRadius.all(Radius.circular(16));

/// The look of the inspector, independent of the app.
final inspectorTheme = ThemeData(
  brightness: Brightness.dark,
  visualDensity: VisualDensity.standard,
  // The five buttons of the panel must leave room for the name.
  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
);

/// A small button with a picture.
class ToolButton extends StatelessWidget {
  /// Creates a button.
  const ToolButton(
    this.icon, {
    required this.tooltip,
    required this.onPressed,
    super.key,
  });

  /// The picture.
  final IconData icon;

  /// What the button does.
  final String tooltip;

  /// Does it, or `null` if it is impossible now.
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: tooltip,
    onPressed: onPressed,
    padding: EdgeInsets.zero,
    constraints: const BoxConstraints.tightFor(width: 36, height: 36),
    iconSize: 18,
    icon: Icon(icon),
  );
}

/// A short text on a tinted background.
class Pill extends StatelessWidget {
  /// Creates a pill.
  const Pill(this.text, {required this.color, this.onTap, super.key});

  /// The text.
  final String text;

  /// The color of the text. The background is a tint of it.
  final Color color;

  /// Called on a tap.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: onTap,
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(text, style: InspectorText.caption.copyWith(color: color)),
    ),
  );
}
