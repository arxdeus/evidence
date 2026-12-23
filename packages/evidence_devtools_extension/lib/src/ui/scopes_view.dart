import 'package:devtools_app_shared/ui.dart';
import 'package:evidence_devtools_extension/src/heap/collector.dart';
import 'package:evidence_devtools_extension/src/heap/snapshot.dart';
import 'package:evidence_devtools_extension/src/inspector_controller.dart';
import 'package:evidence_devtools_extension/src/ui/common.dart';
import 'package:evidence_devtools_extension/src/ui/style.dart';
import 'package:material_ui/material_ui.dart';

typedef _Line = ({ScopeInfo scope, int depth});

/// Which lifetime ends which.
class ScopesView extends StatelessWidget {
  /// Creates the tree.
  const ScopesView(this.inspector, {super.key});

  /// The state of the tab.
  final InspectorController inspector;

  @override
  Widget build(BuildContext context) => Watch(
    inspector.snapshot,
    (context, snapshot) => Watch(
      inspector.selection,
      (context, selection) => snapshot == null
          ? const SizedBox()
          : _buildLines(_flatten(snapshot), selection?.id),
    ),
  );

  Widget _buildLines(List<_Line> lines, int? selected) {
    if (lines.isEmpty) {
      return Hint('The app has no scopes.', icon: ObjectKind.scope.icon);
    }
    return ListView.builder(
      padding: const EdgeInsets.symmetric(vertical: denseSpacing),
      itemExtent: rowHeight,
      itemCount: lines.length,
      itemBuilder: (context, index) {
        final (:scope, :depth) = lines[index];
        return _ScopeRow(
          scope,
          depth: depth,
          isSelected: selected == scope.id,
          onTap: () => inspector.select(Collector.scopes, scope.id),
        );
      },
    );
  }

  /// The tree from top to bottom. Every scope appears once, even in a cycle.
  static List<_Line> _flatten(Snapshot snapshot) {
    final lines = <_Line>[];
    final shown = <int>{};
    void add(ScopeInfo scope, int depth) {
      if (!shown.add(scope.id)) return;
      lines.add((scope: scope, depth: depth));
      for (final link in scope.links) {
        if (link.kind != LinkKind.owns) continue;
        if (snapshot.scopes[link.target] case final child?) {
          add(child, depth + 1);
        }
      }
    }

    for (final scope in snapshot.rootScopes) {
      add(scope, 0);
    }
    for (final scope in snapshot.scopes.values) {
      add(scope, 0);
    }
    return lines;
  }
}

class _ScopeRow extends StatelessWidget {
  const _ScopeRow(
    this.scope, {
    required this.depth,
    required this.isSelected,
    required this.onTap,
  });

  final ScopeInfo scope;
  final int depth;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final color = scope.isDisposed
        ? colors.error
        : ObjectKind.scope.colorIn(colors);
    return SelectableRow(
      isSelected: isSelected,
      onTap: onTap,
      accent: color,
      children: [
        for (var i = 1; i <= depth; i++) _Guide(isLast: i == depth),
        KindBadge(
          scope.isDisposed ? Icons.warning_amber : ObjectKind.scope.icon,
          color: color,
        ),
        TextCell(
          scope.type,
          flex: 2,
          style: theme.regularTextStyle.copyWith(fontWeight: FontWeight.w500),
        ),
        Expanded(
          flex: 3,
          child: scope.isDisposed
              ? Align(
                  alignment: Alignment.centerLeft,
                  child: Pill('disposed, but still in memory', color: color),
                )
              : _Links(scope),
        ),
      ],
    );
  }
}

/// The branch from a parent to its child.
class _Guide extends StatelessWidget {
  const _Guide({required this.isLast});

  final bool isLast;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: largeSpacing,
    child: isLast
        ? Icon(
            Icons.subdirectory_arrow_right,
            size: defaultIconSize,
            color: Theme.of(context).colorScheme.subtleTextColor,
          )
        : null,
  );
}

/// How many things of each kind a scope will end.
class _Links extends StatelessWidget {
  const _Links(this.scope);

  final ScopeInfo scope;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Row(
      spacing: denseRowSpacing,
      children: [
        for (final kind in LinkKind.values)
          if (scope.links.where((link) => link.kind == kind).length
              case final count when count > 0)
            Flexible(
              child: Pill('${kind.name} $count', color: _colorOf(kind, colors)),
            ),
      ],
    );
  }

  static Color _colorOf(LinkKind kind, ColorScheme colors) => switch (kind) {
    LinkKind.owns => ObjectKind.scope.colorIn(colors),
    LinkKind.observes => ObjectKind.fact.colorIn(colors),
    LinkKind.listens => ObjectKind.event.colorIn(colors),
    LinkKind.calls || LinkKind.other => colors.subtleTextColor,
  };
}
