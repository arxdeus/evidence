import 'dart:async';

import 'package:devtools_app_shared/ui.dart';
import 'package:evidence_devtools_extension/src/inspector_controller.dart';
import 'package:evidence_devtools_extension/src/ui/common.dart';
import 'package:evidence_devtools_extension/src/ui/details_pane.dart';
import 'package:evidence_devtools_extension/src/ui/events_view.dart';
import 'package:evidence_devtools_extension/src/ui/facts_view.dart';
import 'package:evidence_devtools_extension/src/ui/graph_view.dart';
import 'package:evidence_devtools_extension/src/ui/scopes_view.dart';
import 'package:evidence_devtools_extension/src/ui/timeline_view.dart';
import 'package:material_ui/material_ui.dart';

/// The whole tab for one connected isolate.
class InspectorScreen extends StatelessWidget {
  /// Creates the screen.
  const InspectorScreen(this.inspector, {super.key});

  /// The state of the tab.
  final InspectorController inspector;

  @override
  Widget build(BuildContext context) => Watch(
    inspector.isMissing,
    (context, isMissing) => isMissing
        ? const Hint('This isolate does not use evidence.')
        : Column(
            children: [
              _Toolbar(inspector),
              Watch(
                inspector.error,
                (context, error) => error == null
                    ? const SizedBox()
                    : Padding(
                        padding: const EdgeInsets.all(denseSpacing),
                        child: SelectableText(
                          'Cannot read the app: $error',
                          style: Theme.of(context).errorTextStyle,
                        ),
                      ),
              ),
              Expanded(
                child: SplitPane(
                  axis: Axis.horizontal,
                  initialFractions: const [0.68, 0.32],
                  minSizes: const [300, 200],
                  children: [_Views(inspector), DetailsPane(inspector)],
                ),
              ),
            ],
          ),
  );
}

class _Toolbar extends StatelessWidget {
  const _Toolbar(this.inspector);

  final InspectorController inspector;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(densePadding),
    child: Row(
      spacing: denseSpacing,
      children: [
        DevToolsButton(
          icon: Icons.refresh,
          label: 'Refresh',
          onPressed: () => unawaited(inspector.refresh()),
        ),
        Watch(
          inspector.isAutomatic,
          (context, isAutomatic) => DevToolsToggleButton(
            icon: Icons.autorenew,
            label: 'Auto',
            message: 'Keep the view up to date',
            isSelected: isAutomatic,
            onPressed: () => inspector.isAutomatic.value = !isAutomatic,
          ),
        ),
        Expanded(child: _SearchField(inspector)),
        Watch(
          inspector.snapshot,
          (context, snapshot) => Text(
            snapshot == null
                ? 'Reading…'
                : 'Facts: ${snapshot.facts.length}, '
                      'scopes: ${snapshot.scopes.length}, '
                      'read in ${snapshot.duration.inMilliseconds} ms',
            style: Theme.of(context).subtleTextStyle,
          ),
        ),
      ],
    ),
  );
}

class _SearchField extends StatefulWidget {
  const _SearchField(this.inspector);

  final InspectorController inspector;

  @override
  State<_SearchField> createState() => _SearchFieldState();
}

class _SearchFieldState extends State<_SearchField> {
  late final _controller = TextEditingController(
    text: widget.inspector.query.value,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => DevToolsTextField(
    controller: _controller,
    hintText: 'Search facts and the timeline',
    prefixIcon: const Icon(Icons.search, size: defaultIconSize),
    onChanged: (text) => widget.inspector.query.value = text,
  );
}

class _Views extends StatelessWidget {
  const _Views(this.inspector);

  final InspectorController inspector;

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 5,
    child: Column(
      children: [
        const TabBar(
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          tabs: [
            Tab(text: 'Facts', height: defaultToolbarHeight),
            Tab(text: 'Graph', height: defaultToolbarHeight),
            Tab(text: 'Scopes', height: defaultToolbarHeight),
            Tab(text: 'Events', height: defaultToolbarHeight),
            Tab(text: 'Timeline', height: defaultToolbarHeight),
          ],
        ),
        Expanded(
          child: TabBarView(
            physics: defaultTabBarViewPhysics,
            children: [
              FactsView(inspector),
              GraphView(inspector),
              ScopesView(inspector),
              EventsView(inspector),
              TimelineView(inspector),
            ],
          ),
        ),
      ],
    ),
  );
}
