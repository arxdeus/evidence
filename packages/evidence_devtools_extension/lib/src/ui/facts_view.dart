import 'package:devtools_app_shared/ui.dart';
import 'package:evidence_devtools_extension/src/heap/collector.dart';
import 'package:evidence_devtools_extension/src/heap/snapshot.dart';
import 'package:evidence_devtools_extension/src/inspector_controller.dart';
import 'package:evidence_devtools_extension/src/ui/common.dart';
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
        padding: const EdgeInsets.all(densePadding),
        child: Watch(inspector.filter, _buildFilters),
      ),
      const _Header(),
      Expanded(child: Watch(inspector.visibleFacts, _buildRows)),
    ],
  );

  Widget _buildFilters(BuildContext context, FactFilter filter) => Align(
    alignment: Alignment.centerLeft,
    child: DevToolsToggleButtonGroup(
      selectedStates: [
        for (final candidate in FactFilter.values) candidate == filter,
      ],
      onPressed: (index) => inspector.filter.value = FactFilter.values[index],
      children: [
        for (final candidate in FactFilter.values)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: denseSpacing),
            child: Text(candidate.title),
          ),
      ],
    ),
  );

  Widget _buildRows(BuildContext context, List<FactInfo> facts) {
    if (facts.isEmpty) return const Hint('Nothing matches.');
    return Watch(
      inspector.selection,
      (context, selection) => ListView.builder(
        itemExtent: defaultRowHeight,
        itemCount: facts.length,
        itemBuilder: (context, index) => _FactRow(
          facts[index],
          index: index,
          isSelected: selection?.id == facts[index].id,
          onTap: () => inspector.select(Collector.facts, facts[index].id),
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header();

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).subtleTextStyle;
    return SelectableRow(
      isSelected: false,
      onTap: null,
      children: [
        const SizedBox(width: defaultIconSize),
        TextCell('Name', flex: 3, style: style),
        TextCell('Value', flex: 4, style: style),
        TextCell('Type', flex: 2, style: style),
        TextCell('Observed by', style: style),
      ],
    );
  }
}

class _FactRow extends StatelessWidget {
  const _FactRow(
    this.fact, {
    required this.index,
    required this.isSelected,
    required this.onTap,
  });

  final FactInfo fact;
  final int index;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SelectableRow(
      index: index,
      isSelected: isSelected,
      onTap: onTap,
      children: [
        FactIcon(fact),
        TextCell(fact.name, flex: 3),
        TextCell(
          fact.state?.isComputed ?? true ? fact.value : 'not computed',
          flex: 4,
          style: switch (fact) {
            FactInfo(hasFailed: true) => theme.errorTextStyle,
            FactInfo(state: RuleState(isComputed: false)) =>
              theme.subtleTextStyle,
            _ => theme.fixedFontStyle,
          },
        ),
        TextCell(fact.type, flex: 2, style: theme.subtleTextStyle),
        TextCell(_describeReaders(fact), style: theme.subtleTextStyle),
      ],
    );
  }

  static String _describeReaders(FactInfo fact) => [
    if (fact.listenerCount > 0) _count(fact.listenerCount, 'listener'),
    if (fact.readers.isNotEmpty) _count(fact.readers.length, 'rule'),
  ].join(', ');

  static String _count(int count, String noun) =>
      count == 1 ? '1 $noun' : '$count ${noun}s';
}
