import 'package:devtools_app_shared/ui.dart';
import 'package:evidence_devtools_extension/src/heap/snapshot.dart';
import 'package:evidence_devtools_extension/src/inspector_controller.dart';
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
  const Hint(this.text, {super.key});

  /// The sentence.
  final String text;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(largeSpacing),
      child: SelectableText(
        text,
        textAlign: TextAlign.center,
        style: Theme.of(context).subtleTextStyle,
      ),
    ),
  );
}

/// The background of a selected object. Subtle text stays readable on it, unlike
/// on the color that DevTools uses for its own rows.
Color selectedColor(ColorScheme colors) => Color.alphaBlend(
  colors.primary.withValues(alpha: 0.2),
  colors.surface,
);

/// Tells facts, live rules, idle rules and failed rules apart.
class FactIcon extends StatelessWidget {
  /// Creates an icon for [fact].
  const FactIcon(this.fact, {super.key});

  /// The described fact.
  final FactInfo fact;

  /// What the icon means.
  static String describe(FactInfo fact) => switch (fact.state) {
    null => 'Fact, written by the app',
    _ when fact.hasFailed => 'Rule, failed',
    final state when state.isSubscribed => 'Rule, kept up to date',
    final state when state.isComputed => 'Rule, computed on demand',
    _ => 'Rule, has not run yet',
  };

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return DevToolsTooltip(
      message: describe(fact),
      child: Icon(
        switch (fact) {
          FactInfo(hasFailed: true) => Icons.error_outline,
          FactInfo(isDerived: true) => Icons.functions,
          _ => Icons.edit_outlined,
        },
        size: defaultIconSize,
        color: switch (fact) {
          FactInfo(hasFailed: true) => colors.error,
          FactInfo(isLive: true) => colors.primary,
          _ => colors.subtleTextColor,
        },
      ),
    );
  }
}

/// The name of an object. Leads to its details.
class NameLink extends StatelessWidget {
  /// Creates a link to the object [id].
  const NameLink(this.inspector, this.id, {this.fallback = '?', super.key});

  /// The state of the tab.
  final InspectorController inspector;

  /// The identity of the object.
  final int id;

  /// The text for an object that the snapshot does not know.
  final String fallback;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final name = inspector.snapshot.value?.nameOf(id);
    if (name == null) {
      return Text(
        fallback,
        style: theme.subtleTextStyle,
        overflow: TextOverflow.ellipsis,
      );
    }
    return InkWell(
      onTap: () => inspector.selectAny(id),
      child: Text(
        name,
        style: theme.linkTextStyle,
        overflow: TextOverflow.ellipsis,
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
    required this.children,
    this.index = 0,
    this.indent = 0,
    super.key,
  });

  /// Whether the details pane shows this object.
  final bool isSelected;

  /// Selects the object.
  final VoidCallback? onTap;

  /// The cells.
  final List<Widget> children;

  /// The position, for alternating colors.
  final int index;

  /// The depth in a tree.
  final int indent;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: switch (index) {
        _ when isSelected => selectedColor(colors),
        int(isEven: true) => colors.alternatingBackgroundColor1,
        _ => colors.alternatingBackgroundColor2,
      },
      child: InkWell(
        onTap: onTap,
        child: Container(
          height: defaultRowHeight,
          padding: EdgeInsets.only(
            left: denseSpacing + indent * largeSpacing,
            right: denseSpacing,
          ),
          child: Row(spacing: denseSpacing, children: children),
        ),
      ),
    );
  }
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
