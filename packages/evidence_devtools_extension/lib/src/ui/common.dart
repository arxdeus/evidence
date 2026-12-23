import 'package:devtools_app_shared/ui.dart';
import 'package:evidence_devtools_extension/src/heap/snapshot.dart';
import 'package:evidence_devtools_extension/src/inspector_controller.dart';
import 'package:evidence_devtools_extension/src/ui/style.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// Rebuilds with every value of [source].
class Watch<T> extends StatelessWidget {
  /// Creates a widget that follows [source].
  const Watch(this.source, this.builder, {super.key});

  /// What to follow.
  final ValueListenable<T> source;

  /// Builds the widget for the current value.
  final Widget Function(BuildContext context, T value) builder;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: source,
    builder: (context, value, _) => builder(context, value),
  );
}

/// A sentence in the middle of an empty pane.
class Hint extends StatelessWidget {
  /// Creates a hint.
  const Hint(this.text, {this.icon = Icons.search_off, super.key});

  /// The sentence.
  final String text;

  /// The picture above it.
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = theme.colorScheme.primary;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(largeSpacing),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: defaultSpacing,
          children: [
            Container(
              padding: const EdgeInsets.all(defaultSpacing),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [
                    color.withValues(alpha: 0.25),
                    color.withValues(alpha: 0.04),
                  ],
                ),
              ),
              child: Icon(icon, size: 28, color: color),
            ),
            SelectableText(
              text,
              textAlign: TextAlign.center,
              style: theme.subtleTextStyle.copyWith(height: 1.5),
            ),
          ],
        ),
      ),
    );
  }
}

/// A raised area with round corners.
class Panel extends StatelessWidget {
  /// Creates a panel around [child].
  const Panel({required this.child, super.key});

  /// The content, clipped at the corners.
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: colors.panel,
        borderRadius: panelRadius,
        border: Border.all(color: colors.hairline),
      ),
      child: child,
    );
  }
}

/// A short text on a tinted background.
class Pill extends StatelessWidget {
  /// Creates a pill.
  const Pill(this.text, {required this.color, this.icon, super.key});

  /// The text.
  final String text;

  /// The color of the text. The background is a tint of it.
  final Color color;

  /// The picture before the text.
  final IconData? icon;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.14),
      borderRadius: BorderRadius.circular(20),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      spacing: densePadding,
      children: [
        if (icon case final icon?) Icon(icon, size: 11, color: color),
        Flexible(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).regularTextStyle.copyWith(
              color: color,
              fontSize: 11,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ],
    ),
  );
}

/// The picture of an object on a tinted square.
class KindBadge extends StatelessWidget {
  /// Creates a badge.
  const KindBadge(this.icon, {required this.color, this.size = 20, super.key});

  /// The picture.
  final IconData icon;

  /// The color of the picture. The background is a tint of it.
  final Color color;

  /// The width and the height.
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.18),
      borderRadius: BorderRadius.circular(size * 0.3),
    ),
    child: Icon(icon, size: size * 0.65, color: color),
  );
}

/// Tells facts, live rules, idle rules and failed rules apart.
class FactBadge extends StatelessWidget {
  /// Creates a badge for [fact].
  const FactBadge(this.fact, {this.size = 20, super.key});

  /// The described fact.
  final FactInfo fact;

  /// The width and the height.
  final double size;

  /// What the badge means.
  static String describe(FactInfo fact) => switch (fact.state) {
    null => 'Fact, written by the app',
    _ when fact.hasFailed => 'Rule, failed',
    final state when state.isSubscribed => 'Rule, kept up to date',
    final state when state.isComputed => 'Rule, computed on demand',
    _ => 'Rule, has not run yet',
  };

  @override
  Widget build(BuildContext context) => DevToolsTooltip(
    message: describe(fact),
    child: KindBadge(
      fact.hasFailed ? Icons.priority_high : ObjectKind.ofFact(fact).icon,
      color: Theme.of(context).colorScheme.ofFact(fact),
      size: size,
    ),
  );
}

/// The value of a fact in the color of its type.
class ValueText extends StatelessWidget {
  /// Creates the text.
  const ValueText(this.fact, {this.fontSize, this.maxLines = 1, super.key});

  /// The fact.
  final FactInfo fact;

  /// The size, if not the regular one.
  final double? fontSize;

  /// How many lines to show before the text is cut.
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Text(
      fact.valueNote,
      maxLines: maxLines,
      overflow: TextOverflow.ellipsis,
      style: theme.fixedFontStyle.copyWith(
        fontSize: fontSize,
        color: switch (fact) {
          FactInfo(hasFailed: true) => colors.error,
          FactInfo(isLive: false) => colors.subtleTextColor,
          _ => colors.ofValue(fact.value),
        },
      ),
    );
  }
}

/// Lights up for a moment when [trigger] changes.
class Flash extends StatefulWidget {
  /// Creates a widget that lights up over [child].
  const Flash({
    required this.trigger,
    required this.color,
    required this.child,
    this.borderRadius = smallRadius,
    super.key,
  });

  /// The watched value.
  final Object? trigger;

  /// The color of the light.
  final Color color;

  /// The corners of the light.
  final BorderRadius borderRadius;

  /// What to light up.
  final Widget child;

  @override
  State<Flash> createState() => _FlashState();
}

class _FlashState extends State<Flash> with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: flashDuration,
    value: 1,
  );

  @override
  void didUpdateWidget(Flash old) {
    super.didUpdateWidget(old);
    if (widget.trigger == old.trigger) return;
    if (MediaQuery.disableAnimationsOf(context)) return;
    _controller.forward(from: 0).ignore();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _controller,
    builder: (context, child) => DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        color: widget.color.withValues(
          alpha: 0.3 * (1 - Curves.easeOut.transform(_controller.value)),
        ),
        borderRadius: widget.borderRadius,
      ),
      child: child,
    ),
    child: widget.child,
  );
}

/// The name of an object in the color of its kind. Leads to its details.
class ObjectChip extends StatelessWidget {
  /// Creates a link to the object [id].
  const ObjectChip(this.inspector, this.id, {this.fallback = '?', super.key});

  /// The state of the tab.
  final InspectorController inspector;

  /// The identity of the object.
  final int id;

  /// The text for an object that the snapshot does not know.
  final String fallback;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final snapshot = inspector.snapshot.value;
    final kind = ObjectKind.of(snapshot, id);
    if (kind == null) return Pill(fallback, color: colors.subtleTextColor);
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: () => inspector.selectAny(id),
        child: Pill(
          snapshot!.nameOf(id)!,
          color: kind.colorIn(colors),
          icon: kind.icon,
        ),
      ),
    );
  }
}

/// One line of a list that can be selected.
class SelectableRow extends StatelessWidget {
  /// Creates a line.
  const SelectableRow({
    required this.isSelected,
    required this.onTap,
    required this.accent,
    required this.children,
    super.key,
  });

  /// Whether the details pane shows this object.
  final bool isSelected;

  /// Selects the object.
  final VoidCallback onTap;

  /// The color of a selected line.
  final Color accent;

  /// The cells.
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: densePadding, vertical: 1),
    child: Material(
      clipBehavior: Clip.antiAlias,
      borderRadius: smallRadius,
      color: isSelected ? accent.withValues(alpha: 0.16) : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        hoverColor: accent.withValues(alpha: 0.08),
        child: Container(
          height: rowHeight - 2,
          padding: const EdgeInsets.symmetric(horizontal: denseSpacing),
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(
                width: 3,
                color: isSelected ? accent : Colors.transparent,
              ),
            ),
          ),
          child: Row(spacing: denseSpacing, children: children),
        ),
      ),
    ),
  );
}

/// A cell that takes a share of the free width.
class TextCell extends StatelessWidget {
  /// Creates a cell.
  const TextCell(this.text, {this.flex = 1, this.style, super.key});

  /// The text, cut at the end if there is not enough space.
  final String text;

  /// The share of the width.
  final int flex;

  /// The style, if not the regular one.
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => Expanded(
    flex: flex,
    child: Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: style ?? Theme.of(context).regularTextStyle,
    ),
  );
}

/// A small title above a list or a section.
class Caption extends StatelessWidget {
  /// Creates a title.
  const Caption(this.text, {super.key});

  /// The title.
  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: Theme.of(context).subtleTextStyle.copyWith(
      fontSize: 11,
      fontWeight: FontWeight.w600,
      letterSpacing: 0.3,
    ),
  );
}
