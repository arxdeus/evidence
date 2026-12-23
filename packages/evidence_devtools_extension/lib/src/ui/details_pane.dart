import 'package:devtools_app_shared/ui.dart';
import 'package:evidence_devtools_extension/src/heap/inspection.dart';
import 'package:evidence_devtools_extension/src/heap/snapshot.dart';
import 'package:evidence_devtools_extension/src/inspector_controller.dart';
import 'package:evidence_devtools_extension/src/ui/common.dart';
import 'package:evidence_devtools_extension/src/ui/events_view.dart';
import 'package:evidence_devtools_extension/src/ui/object_tree.dart';
import 'package:evidence_devtools_extension/src/ui/style.dart';
import 'package:material_ui/material_ui.dart';

/// Everything about the selected object.
class DetailsPane extends StatelessWidget {
  /// Creates the pane.
  const DetailsPane(this.inspector, {super.key});

  /// The state of the tab.
  final InspectorController inspector;

  @override
  Widget build(BuildContext context) => Panel(
    child: Watch(inspector.selection, (context, selection) {
      if (selection == null) {
        return const Hint(
          'Select something to see its details.',
          icon: Icons.ads_click,
        );
      }
      return Watch(
        inspector.snapshot,
        (context, snapshot) => snapshot == null
            ? const SizedBox()
            : _buildDetails(snapshot, selection.id),
      );
    }),
  );

  Widget _buildDetails(Snapshot snapshot, int id) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _Header(inspector, snapshot, id),
      Expanded(
        child: ListView(
          // Another object starts at the top.
          key: ValueKey(id),
          padding: const EdgeInsets.all(defaultSpacing),
          children: [
            ..._describe(snapshot, id),
            Watch(
              inspector.isGone,
              (context, isGone) => isGone
                  ? const Text('The object is no longer in memory.')
                  : const SizedBox(),
            ),
            Watch(
              inspector.inspection,
              (context, inspection) => inspection == null
                  ? const SizedBox()
                  : _Inspected(
                      inspector,
                      inspection,
                      key: ObjectKey(inspection),
                    ),
            ),
          ],
        ),
      ),
    ],
  );

  List<Widget> _describe(Snapshot snapshot, int id) {
    if (snapshot.facts[id] case final fact?) return _describeFact(fact);
    if (snapshot.events[id] case final event?) {
      return [
        _Property('Payload', event.type),
        _Property('Listeners', '${event.subscriptions.length}'),
        _links('Observed by scopes', event.observers),
      ];
    }
    if (snapshot.scopes[id] case final scope?) return _describeScope(scope);
    if (snapshot.pipelines[id] case final pipeline?) {
      return [
        _Property('State', EventsView.describeStage(pipeline)),
        _Property('Tasks', EventsView.describeTasks(pipeline)),
        _links('Disposed by', [?pipeline.owner]),
      ];
    }
    return const [];
  }

  List<Widget> _describeFact(FactInfo fact) => [
    _ValueCard(fact),
    _Property('Kind', FactBadge.describe(fact)),
    _Property('Type', fact.type),
    if (fact.label case final label?) _Property('Label', label),
    if (fact.field case final field?) _Property('Field', field),
    if (fact.hasCustomEquality)
      const _Property('Equality', 'decided by the app'),
    _Property('Listeners', '${fact.listenerCount}'),
    if (fact.isDerived) _links('Reads', fact.inputs),
    _links('Read by rules', fact.readers),
    _links('Observed by scopes', fact.observers),
  ];

  List<Widget> _describeScope(ScopeInfo scope) => [
    if (scope.isDisposed)
      const _Property(
        'Leak?',
        'This scope has ended, but something still holds it.',
      ),
    _links('Disposed by', [?scope.parent]),
    for (final kind in LinkKind.values)
      if (scope.links.where((link) => link.kind == kind).toList()
          case final links when links.isNotEmpty)
        _Section(_titleOf(kind), [
          _Chips([
            for (final link in links)
              ObjectChip(inspector, link.target, fallback: link.type),
          ]),
        ]),
  ];

  static String _titleOf(LinkKind kind) => switch (kind) {
    LinkKind.owns => 'Disposes',
    LinkKind.observes => 'Observes facts',
    LinkKind.listens => 'Listens to streams',
    LinkKind.calls => 'Calls in the end',
    LinkKind.other => 'Other',
  };

  Widget _links(String title, List<int> ids) => ids.isEmpty
      ? const SizedBox()
      : _Section(title, [
          _Chips([for (final id in ids) ObjectChip(inspector, id)]),
        ]);
}

/// The name of the object in the color of its kind.
class _Header extends StatelessWidget {
  const _Header(this.inspector, this.snapshot, this.id);

  final InspectorController inspector;
  final Snapshot snapshot;
  final int id;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final kind = ObjectKind.of(snapshot, id);
    final color = kind?.colorIn(colors) ?? colors.subtleTextColor;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            color.withValues(alpha: 0.22),
            color.withValues(alpha: 0.03),
          ],
        ),
        border: Border(bottom: BorderSide(color: colors.hairline)),
      ),
      child: Row(
        spacing: densePadding,
        children: [
          KindBadge(kind?.icon ?? Icons.help_outline, color: color, size: 30),
          const SizedBox(width: densePadding),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  snapshot.nameOf(id) ?? 'No longer in memory',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.headlineSmall,
                ),
                if (kind != null)
                  Text(
                    kind.name,
                    style: theme.regularTextStyleWithColor(color),
                  ),
              ],
            ),
          ),
          DevToolsButton.iconOnly(
            icon: Icons.refresh,
            tooltip: 'Look at the object again',
            outlined: false,
            onPressed: inspector.inspectAgain,
          ),
          DevToolsButton.iconOnly(
            icon: Icons.close,
            tooltip: 'Close',
            outlined: false,
            onPressed: () => inspector.selection.value = null,
          ),
        ],
      ),
    );
  }
}

/// The value in large letters. Lights up when it changes.
class _ValueCard extends StatelessWidget {
  const _ValueCard(this.fact);

  final FactInfo fact;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.ofFact(fact);
    return Padding(
      padding: const EdgeInsets.only(bottom: defaultSpacing),
      child: Flash(
        trigger: fact.value,
        color: color,
        borderRadius: panelRadius,
        child: Container(
          padding: const EdgeInsets.all(defaultSpacing),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.08),
            borderRadius: panelRadius,
            border: Border.all(color: color.withValues(alpha: 0.35)),
          ),
          child: ValueText(fact, fontSize: 18, maxLines: 4),
        ),
      ),
    );
  }
}

/// What only a closer look has told.
class _Inspected extends StatelessWidget {
  const _Inspected(this.inspector, this.inspection, {super.key});

  final InspectorController inspector;
  final Inspection inspection;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      // The snapshot already shows a value without parts, and a newer one.
      if (inspection.value case final value? when value.isExpandable)
        _Section('Content, as of the last look', [
          ObjectTree(inspector.connection, value),
        ]),
      if (inspection.rule case final rule?)
        _Section('Computed in', [_CodeText(rule)]),
      if (inspection.listeners.isNotEmpty)
        _Section('Listening functions', [
          for (final listener in inspection.listeners) _CodeText(listener),
        ]),
      if (inspection.holders.isNotEmpty)
        _Section('Held by', [
          for (final holder in inspection.holders)
            SelectableText(holder, style: Theme.of(context).fixedFontStyle),
        ]),
    ],
  );
}

class _CodeText extends StatelessWidget {
  const _CodeText(this.location);

  final CodeLocation location;

  @override
  Widget build(BuildContext context) => SelectableText(
    '${location.name}\n$location',
    style: Theme.of(context).fixedFontStyle.copyWith(height: 1.5),
  );
}

class _Property extends StatelessWidget {
  const _Property(this.name, this.value);

  final String name;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: denseRowSpacing),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 90,
          child: Text(name, style: Theme.of(context).subtleTextStyle),
        ),
        Expanded(
          child: SelectableText(
            value,
            style: Theme.of(context).regularTextStyle,
          ),
        ),
      ],
    ),
  );
}

class _Chips extends StatelessWidget {
  const _Chips(this.children);

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: denseRowSpacing,
    runSpacing: denseRowSpacing,
    children: children,
  );
}

class _Section extends StatelessWidget {
  const _Section(this.title, this.children);

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    margin: const EdgeInsets.only(top: denseSpacing),
    padding: const EdgeInsets.all(denseSpacing),
    decoration: BoxDecoration(
      borderRadius: smallRadius,
      border: Border.all(color: Theme.of(context).colorScheme.hairline),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: denseRowSpacing,
      children: [Caption(title), ...children],
    ),
  );
}
