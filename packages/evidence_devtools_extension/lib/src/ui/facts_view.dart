import 'package:devtools_app_shared/ui.dart';
import 'package:evidence_devtools_extension/src/heap/collector.dart';
import 'package:evidence_devtools_extension/src/heap/snapshot.dart';
import 'package:evidence_devtools_extension/src/inspector_controller.dart';
import 'package:evidence_devtools_extension/src/ui/common.dart';
import 'package:evidence_devtools_extension/src/ui/style.dart';
import 'package:material_ui/material_ui.dart';

/// All facts and rules with their values.
class FactsView extends StatelessWidget {
  /// Creates the list.
  const FactsView(this.inspector, {super.key});

  /// The state of the tab.
  final InspectorController inspector;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Padding(
        padding: const EdgeInsets.all(denseSpacing),
        child: Watch(inspector.filter, _buildFilters),
      ),
      const _Header(),
      Expanded(child: Watch(inspector.visibleFacts, _buildRows)),
    ],
  );

  Widget _buildFilters(BuildContext context, FactFilter filter) => Align(
    alignment: Alignment.centerLeft,
    child: Wrap(
      spacing: denseRowSpacing,
      runSpacing: denseRowSpacing,
      children: [
        for (final candidate in FactFilter.values)
          _FilterChip(
            candidate.title,
            isSelected: candidate == filter,
            color: candidate == FactFilter.failed
                ? Theme.of(context).colorScheme.error
                : Theme.of(context).colorScheme.primary,
            onTap: () => inspector.filter.value = candidate,
          ),
      ],
    ),
  );

  Widget _buildRows(BuildContext context, List<FactInfo> facts) {
    if (facts.isEmpty) return const Hint('Nothing matches.');
    return Watch(
      inspector.selection,
      (context, selection) => ListView.builder(
        itemExtent: rowHeight,
        itemCount: facts.length,
        itemBuilder: (context, index) => _FactRow(
          facts[index],
          key: ValueKey(facts[index].id),
          isSelected: selection?.id == facts[index].id,
          onTap: () => inspector.select(Collector.facts, facts[index].id),
        ),
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip(
    this.title, {
    required this.isSelected,
    required this.color,
    required this.onTap,
  });

  final String title;
  final bool isSelected;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: isSelected ? color.withValues(alpha: 0.18) : Colors.transparent,
      shape: StadiumBorder(
        side: BorderSide(
          color: isSelected
              ? color.withValues(alpha: 0.6)
              : theme.colorScheme.hairline,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
          child: Text(
            title,
            style: theme.regularTextStyleWithColor(isSelected ? color : null),
          ),
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header();

  @override
  Widget build(BuildContext context) => Container(
    height: rowHeight - 4,
    padding: const EdgeInsets.symmetric(horizontal: defaultSpacing + 3),
    decoration: BoxDecoration(
      border: Border(
        bottom: BorderSide(color: Theme.of(context).colorScheme.hairline),
      ),
    ),
    child: const Row(
      spacing: denseSpacing,
      children: [
        SizedBox(width: 20),
        Expanded(flex: 3, child: Caption('Name')),
        Expanded(flex: 4, child: Caption('Value')),
        Expanded(flex: 2, child: Caption('Type')),
        SizedBox(width: _readersWidth, child: Caption('Observed by')),
      ],
    ),
  );
}

const _readersWidth = 90.0;

class _FactRow extends StatelessWidget {
  const _FactRow(
    this.fact, {
    required this.isSelected,
    required this.onTap,
    super.key,
  });

  final FactInfo fact;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = theme.colorScheme.ofFact(fact);
    return Flash(
      trigger: fact.value,
      color: color,
      child: SelectableRow(
        isSelected: isSelected,
        onTap: onTap,
        accent: color,
        children: [
          FactBadge(fact),
          TextCell(
            fact.name,
            flex: 3,
            style: theme.regularTextStyle.copyWith(fontWeight: FontWeight.w500),
          ),
          Expanded(flex: 4, child: ValueText(fact)),
          TextCell(fact.type, flex: 2, style: theme.subtleFixedFontStyle),
          SizedBox(width: _readersWidth, child: _Readers(fact)),
        ],
      ),
    );
  }
}

/// How many listeners and rules observe a fact.
class _Readers extends StatelessWidget {
  const _Readers(this.fact);

  final FactInfo fact;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Row(
      spacing: densePadding,
      children: [
        if (fact.listenerCount > 0)
          DevToolsTooltip(
            message: 'Listeners: ${fact.listenerCount}',
            child: Pill(
              '${fact.listenerCount}',
              color: colors.live,
              icon: Icons.hearing,
            ),
          ),
        if (fact.readers.isNotEmpty)
          DevToolsTooltip(
            message: 'Read by rules: ${fact.readers.length}',
            child: Pill(
              '${fact.readers.length}',
              color: ObjectKind.rule.colorIn(colors),
              icon: ObjectKind.rule.icon,
            ),
          ),
      ],
    );
  }
}
