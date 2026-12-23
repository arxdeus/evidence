import 'dart:async';

import 'package:devtools_app_shared/ui.dart';
import 'package:evidence_devtools_extension/src/heap/snapshot.dart';
import 'package:evidence_devtools_extension/src/inspector_controller.dart';
import 'package:evidence_devtools_extension/src/ui/common.dart';
import 'package:evidence_devtools_extension/src/ui/details_pane.dart';
import 'package:evidence_devtools_extension/src/ui/events_view.dart';
import 'package:evidence_devtools_extension/src/ui/facts_view.dart';
import 'package:evidence_devtools_extension/src/ui/graph_view.dart';
import 'package:evidence_devtools_extension/src/ui/scopes_view.dart';
import 'package:evidence_devtools_extension/src/ui/style.dart';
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
        ? const Hint(
            'This isolate does not use evidence.',
            icon: Icons.visibility_off_outlined,
          )
        : Column(
            children: [
              _Toolbar(inspector),
              Watch(
                inspector.error,
                (context, error) =>
                    error == null ? const SizedBox() : _ErrorBanner(error),
              ),
              Expanded(
                child: SplitPane(
                  axis: Axis.horizontal,
                  initialFractions: const [0.7, 0.3],
                  minSizes: const [300, 200],
                  children: [_Views(inspector), DetailsPane(inspector)],
                ),
              ),
            ],
          ),
  );
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner(this.error);

  final String error;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: denseSpacing),
      padding: const EdgeInsets.all(denseSpacing),
      decoration: BoxDecoration(
        color: theme.colorScheme.error.withValues(alpha: 0.12),
        borderRadius: smallRadius,
      ),
      child: SelectableText(
        'Cannot read the app: $error',
        style: theme.errorTextStyle,
      ),
    );
  }
}

class _Toolbar extends StatelessWidget {
  const _Toolbar(this.inspector);

  final InspectorController inspector;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: denseSpacing),
    child: Row(
      spacing: denseSpacing,
      children: [
        Expanded(child: _SearchField(inspector)),
        Watch(
          inspector.isAutomatic,
          (context, isAutomatic) => _LiveButton(
            isLive: isAutomatic,
            onTap: () => inspector.isAutomatic.value = !isAutomatic,
          ),
        ),
        DevToolsTooltip(
          message: 'Read the app now',
          child: DevToolsButton(
            icon: Icons.refresh,
            label: 'Refresh',
            onPressed: () => unawaited(inspector.refresh()),
          ),
        ),
        Watch(
          inspector.snapshot,
          (context, snapshot) => Text(
            snapshot == null
                ? 'Reading…'
                : 'read in ${snapshot.duration.inMilliseconds} ms',
            style: Theme.of(context).subtleTextStyle,
          ),
        ),
      ],
    ),
  );
}

/// Shows whether the view follows the app, and switches it.
class _LiveButton extends StatelessWidget {
  const _LiveButton({required this.isLive, required this.onTap});

  final bool isLive;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final color = isLive ? colors.live : colors.subtleTextColor;
    return DevToolsTooltip(
      message: isLive ? 'Stop following the app' : 'Follow the app',
      child: Material(
        color: color.withValues(alpha: 0.12),
        shape: StadiumBorder(
          side: BorderSide(color: color.withValues(alpha: 0.5)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Container(
            height: defaultButtonHeight,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              spacing: denseSpacing,
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: color,
                    boxShadow: [
                      if (isLive)
                        BoxShadow(
                          color: color.withValues(alpha: 0.8),
                          blurRadius: 8,
                        ),
                    ],
                  ),
                ),
                Text(
                  isLive ? 'Live' : 'Paused',
                  style: theme.regularTextStyleWithColor(color),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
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
    roundedBorder: true,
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
    child: Panel(
      child: Column(
        children: [
          Watch(inspector.snapshot, _buildTabs),
          Divider(height: 1, color: Theme.of(context).colorScheme.hairline),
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
    ),
  );

  Widget _buildTabs(BuildContext context, Snapshot? snapshot) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.all(denseRowSpacing),
      child: TabBar(
        isScrollable: true,
        tabAlignment: TabAlignment.start,
        dividerColor: Colors.transparent,
        indicatorSize: TabBarIndicatorSize.tab,
        splashBorderRadius: smallRadius,
        labelStyle: theme.boldTextStyle,
        unselectedLabelStyle: theme.regularTextStyle,
        indicator: BoxDecoration(
          color: colors.primary.withValues(alpha: 0.16),
          borderRadius: smallRadius,
        ),
        tabs: [
          _buildTab('Facts', Icons.list_alt, snapshot?.facts.length),
          _buildTab('Graph', Icons.hub_outlined),
          _buildTab('Scopes', ObjectKind.scope.icon, snapshot?.scopes.length),
          _buildTab('Events', ObjectKind.event.icon, _countEvents(snapshot)),
          _buildTab('Timeline', Icons.timeline),
        ],
      ),
    );
  }

  static int? _countEvents(Snapshot? snapshot) => snapshot == null
      ? null
      : snapshot.events.length + snapshot.pipelines.length;

  static Widget _buildTab(String title, IconData icon, [int? count]) => Tab(
    height: defaultToolbarHeight,
    child: Row(
      spacing: denseRowSpacing,
      children: [
        Icon(icon, size: defaultIconSize),
        Text(title),
        if (count != null) Opacity(opacity: 0.6, child: Text('$count')),
      ],
    ),
  );
}
