import 'package:devtools_app_shared/ui.dart';
import 'package:evidence_devtools_extension/src/heap/collector.dart';
import 'package:evidence_devtools_extension/src/heap/snapshot.dart';
import 'package:evidence_devtools_extension/src/inspector_controller.dart';
import 'package:evidence_devtools_extension/src/ui/common.dart';
import 'package:material_ui/material_ui.dart';

/// Which lifetime ends which.
class ScopesView extends StatelessWidget {
  /// Creates the tree.
  const ScopesView(this.inspector, {super.key});

  /// The state of the tab.
  final InspectorController inspector;

  @override
  Widget build(BuildContext context) =>
      Watch(inspector.snapshot, (context, snapshot) {
        if (snapshot == null) return const SizedBox();
        final lines = _flatten(snapshot);
        if (lines.isEmpty) return const Hint('The app has no scopes.');
        return Watch(
          inspector.selection,
          (context, selection) => ListView.builder(
            itemExtent: defaultRowHeight,
            itemCount: lines.length,
            itemBuilder: (context, index) => _ScopeRow(
              lines[index].scope,
              index: index,
              depth: lines[index].depth,
              isSelected: selection?.id == lines[index].scope.id,
              onTap: () =>
                  inspector.select(Collector.scopes, lines[index].scope.id),
            ),
          ),
        );
      });

  /// The tree from top to bottom. Every scope appears once, even in a cycle.
  static List<({ScopeInfo scope, int depth})> _flatten(Snapshot snapshot) {
    final lines = <({ScopeInfo scope, int depth})>[];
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
    required this.index,
    required this.depth,
    required this.isSelected,
    required this.onTap,
  });

  final ScopeInfo scope;
  final int index;
  final int depth;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SelectableRow(
      index: index,
      indent: depth,
      isSelected: isSelected,
      onTap: onTap,
      children: [
        Icon(
          scope.isDisposed ? Icons.warning_amber : Icons.data_object,
          size: defaultIconSize,
          color: scope.isDisposed ? theme.colorScheme.error : null,
        ),
        TextCell(scope.type, flex: 2),
        TextCell(
          scope.isDisposed
              ? 'disposed, but still in memory'
              : _describeLinks(scope),
          flex: 3,
          style: scope.isDisposed
              ? theme.errorTextStyle
              : theme.subtleTextStyle,
        ),
      ],
    );
  }

  static String _describeLinks(ScopeInfo scope) {
    final counts = <LinkKind, int>{};
    for (final link in scope.links) {
      counts.update(link.kind, (count) => count + 1, ifAbsent: () => 1);
    }
    return [
      for (final MapEntry(key: kind, value: count) in counts.entries)
        '${kind.name} $count',
    ].join(', ');
  }
}
