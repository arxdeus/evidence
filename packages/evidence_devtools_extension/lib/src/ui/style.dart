import 'package:devtools_app_shared/ui.dart';
import 'package:evidence_devtools_extension/src/heap/snapshot.dart';
import 'package:material_ui/material_ui.dart';

/// The height of one line in a list.
const rowHeight = 30.0;

/// The corners of panels and graph nodes.
const panelRadius = BorderRadius.all(Radius.circular(10));

/// The corners of rows, chips and small cards.
const smallRadius = BorderRadius.all(Radius.circular(6));

/// How long a change stays visible.
const flashDuration = Duration(milliseconds: 900);

/// What evidence consists of. Every kind has the same color in all views.
enum ObjectKind {
  /// A value that the app writes.
  fact(Icons.edit_outlined, Color(0xFF7FB0FF), Color(0xFF1D5FD1)),

  /// A value that is computed.
  rule(Icons.functions, Color(0xFFC3A1FF), Color(0xFF7A3FD0)),

  /// Something that happens.
  event(Icons.bolt, Color(0xFFF2C063), Color(0xFF9A5B00)),

  /// A lifetime.
  scope(Icons.account_tree_outlined, Color(0xFF6FDCC6), Color(0xFF00796B)),

  /// A queue of tasks.
  pipeline(Icons.linear_scale, Color(0xFFFF9FCF), Color(0xFFB0307A));

  const ObjectKind(this.icon, this._onDark, this._onLight);

  /// The picture of this kind.
  final IconData icon;

  final Color _onDark;
  final Color _onLight;

  /// The color of this kind, readable as text on the surface of [colors].
  Color colorIn(ColorScheme colors) =>
      colors.brightness == Brightness.dark ? _onDark : _onLight;

  /// The kind of the object [id], if [snapshot] knows it.
  static ObjectKind? of(Snapshot? snapshot, int id) {
    if (snapshot == null) return null;
    if (snapshot.facts[id] case final fact?) return ofFact(fact);
    if (snapshot.events.containsKey(id)) return event;
    if (snapshot.scopes.containsKey(id)) return scope;
    if (snapshot.pipelines.containsKey(id)) return pipeline;
    return null;
  }

  /// Tells rules from facts.
  static ObjectKind ofFact(FactInfo info) => info.isDerived ? rule : fact;
}

/// Colors that DevTools itself does not have.
extension EvidenceColors on ColorScheme {
  /// Something is running or up to date.
  Color get live => brightness == Brightness.dark
      ? const Color(0xFF7EE2A0)
      : const Color(0xFF1B7F3B);

  /// The background of a panel, slightly raised above the surface.
  Color get panel => Color.alphaBlend(
    onSurface.withValues(alpha: 0.035),
    surface,
  );

  /// A line that separates without drawing attention.
  Color get hairline => onSurface.withValues(alpha: 0.1);

  /// The color of a fact: its kind, an error, or gray if it is not up to date.
  Color ofFact(FactInfo fact) => switch (fact) {
    FactInfo(hasFailed: true) => error,
    FactInfo(isLive: true) => ObjectKind.ofFact(fact).colorIn(this),
    _ => subtleTextColor,
  };

  /// Numbers, booleans and strings differ at a glance.
  Color ofValue(String text) => switch (text) {
    'null' || '' => subtleTextColor,
    'true' || 'false' => ObjectKind.rule.colorIn(this),
    _ when _number.hasMatch(text) => ObjectKind.event.colorIn(this),
    _ when _string.hasMatch(text) => live,
    _ => onSurface,
  };

  static final _number = RegExp(r'^-?\d[\d.e+-]*$');
  static final _string = RegExp('^["\']');
}
