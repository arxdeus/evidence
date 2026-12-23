import 'dart:async';
import 'dart:math';

import 'package:evidence/inspector.dart';
import 'package:evidence_flutter_inspector/src/controller.dart';
import 'package:evidence_flutter_inspector/src/inspection/element_inspector.dart';
import 'package:evidence_flutter_inspector/src/inspection/inspection.dart';
import 'package:evidence_flutter_inspector/src/ui/inspection_panel.dart';
import 'package:evidence_flutter_inspector/src/ui/selection_painter.dart';
import 'package:evidence_flutter_inspector/src/ui/style.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// Lets one tap a widget of the app and see the facts behind it.
///
/// Wrap the whole app, so that dialogs and other pages can be inspected too:
///
/// ```dart
/// MaterialApp(
///   builder: (context, child) =>
///       EvidenceInspector(inspector: inspector, child: child!),
/// )
/// ```
class EvidenceInspector extends StatefulWidget {
  /// Creates an inspector over [child].
  const EvidenceInspector({
    required this.inspector,
    required this.child,
    this.controller,
    this.showsButton = true,
    this.isEnabled = kDebugMode,
    super.key,
  });

  /// Describes the values and records the history.
  ///
  /// The values stay hidden unless [Inspector.describe] reveals them. The
  /// history and the readers of facts are known only after
  /// [Inspector.install].
  final Inspector inspector;

  /// Starts and stops the inspection from outside, for example from a menu.
  final EvidenceInspectorController? controller;

  /// Whether to show a button that starts the inspection.
  final bool showsButton;

  /// Whether the inspector exists at all. Must not change.
  final bool isEnabled;

  /// The app.
  final Widget child;

  @override
  State<EvidenceInspector> createState() => _EvidenceInspectorState();
}

class _EvidenceInspectorState extends State<EvidenceInspector> {
  final _appKey = GlobalKey();
  EvidenceInspectorController? _ownController;

  EvidenceInspectorController get _controller =>
      widget.controller ?? (_ownController ??= EvidenceInspectorController());

  @override
  void dispose() {
    _ownController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.isEnabled) return widget.child;
    return Stack(
      fit: StackFit.expand,
      children: [
        KeyedSubtree(key: _appKey, child: widget.child),
        // Tooltips need an overlay, and the one of the app is below.
        Overlay.wrap(
          child: Theme(
            data: inspectorTheme,
            // The panel must leave room for the app.
            child: MediaQuery.withClampedTextScaling(
              maxScaleFactor: 1.3,
              child: ValueListenableBuilder(
                valueListenable: _controller.isActive,
                builder: (context, isActive, _) => isActive
                    ? _InspectorLayer(
                        inspector: widget.inspector,
                        appKey: _appKey,
                        onClose: _controller.deactivate,
                      )
                    : _buildButton(),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildButton() => widget.showsButton
      ? SafeArea(
          child: Align(
            alignment: Alignment.centerRight,
            child: Material(
              color: InspectorColors.surface,
              shape: const CircleBorder(),
              child: ToolButton(
                Icons.ads_click,
                tooltip: 'Inspect facts',
                onPressed: _controller.activate,
              ),
            ),
          ),
        )
      : const SizedBox.shrink();
}

/// Takes the taps of the app and shows the selected widget.
class _InspectorLayer extends StatefulWidget {
  const _InspectorLayer({
    required this.inspector,
    required this.appKey,
    required this.onClose,
  });

  final Inspector inspector;
  final GlobalKey appKey;
  final VoidCallback onClose;

  @override
  State<_InspectorLayer> createState() => _InspectorLayerState();
}

class _InspectorLayerState extends State<_InspectorLayer> {
  static const _refreshInterval = Duration(milliseconds: 600);
  static const _margin = 8.0;
  static const _minSize = Size(240, 160);

  late final Timer _refreshTimer;

  Inspection? _inspection;

  /// The tapped widget, at the bottom of the layers.
  Element? _leaf;
  bool _isPaused = false;
  bool _isExpanded = false;
  bool _isDockedAtTop = false;

  /// The place of the panel after it was dragged.
  Offset? _panelOffset;

  ElementInspector? get _elements => switch (widget.appKey.currentContext) {
    final Element root => ElementInspector(widget.inspector, root),
    _ => null,
  };

  @override
  void initState() {
    super.initState();
    _refreshTimer = Timer.periodic(_refreshInterval, (_) => _refresh());
  }

  @override
  void dispose() {
    _refreshTimer.cancel();
    super.dispose();
  }

  void _pick(TapUpDetails details) {
    final elements = _elements;
    final leaf = elements?.hitTest(details.globalPosition);
    if (elements == null || leaf == null) return;
    final height = MediaQuery.sizeOf(context).height;
    _isDockedAtTop = details.globalPosition.dy > height / 2;
    _leaf = leaf;
    _select(elements.defaultSelection(leaf));
  }

  void _select(Element element) {
    if (!element.mounted) return _refresh();
    setState(() {
      _inspection = _elements?.inspect(element, leaf: _leaf);
    });
  }

  /// Also runs during a pause, to let go of a widget that has disappeared.
  void _refresh() {
    final selected = _inspection?.selected.element;
    if (selected == null) return;
    if (!selected.mounted) {
      setState(() => _inspection = _leaf = null);
    } else if (!_isPaused) {
      _select(selected);
    }
  }

  void _togglePause() {
    setState(() => _isPaused = !_isPaused);
    _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final inspection = _inspection;
    return Stack(
      fit: StackFit.expand,
      children: [
        GestureDetector(
          key: const ValueKey('evidence_inspector_picker'),
          behavior: HitTestBehavior.opaque,
          onTapUp: _pick,
        ),
        if (inspection == null)
          _buildHint()
        else ...[
          if (inspection.bounds case final bounds?)
            IgnorePointer(
              child: CustomPaint(
                painter: SelectionPainter(
                  bounds: bounds,
                  label: inspection.selected.name,
                  color: inspection.facts.isEmpty
                      ? InspectorColors.fact
                      : InspectorColors.live,
                ),
              ),
            ),
          _buildPanel(inspection),
        ],
      ],
    );
  }

  Widget _buildHint() => SafeArea(
    minimum: const EdgeInsets.all(_margin),
    child: Align(
      alignment: Alignment.bottomCenter,
      child: _Surface(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 8,
            children: [
              const Flexible(
                child: Text(
                  'Tap a widget to see the facts behind it. '
                  'The app does not get the taps.',
                  style: InspectorText.body,
                ),
              ),
              ToolButton(
                Icons.close,
                tooltip: 'Close the inspector',
                onPressed: widget.onClose,
              ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _buildPanel(Inspection inspection) {
    final screen = MediaQuery.sizeOf(context);
    final padding = MediaQuery.paddingOf(context);
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final area = Rect.fromLTRB(
      padding.left + _margin,
      padding.top + _margin,
      screen.width - padding.right - _margin,
      screen.height - max(padding.bottom, keyboard) - _margin,
    );
    // A smaller window cuts the panel off.
    final size = Size(
      area.width.clamp(_minSize.width, 460),
      max(
        _minSize.height,
        min(area.height, screen.height * (_isExpanded ? 0.75 : 0.42)),
      ),
    );
    final docked = Offset(
      area.center.dx - size.width / 2,
      _isDockedAtTop ? area.top : area.bottom - size.height,
    );
    final offset = _keepIn(area, _panelOffset ?? docked, size);
    return Positioned.fromRect(
      rect: offset & size,
      child: _Surface(
        key: const ValueKey('evidence_inspector_panel'),
        child: InspectionPanel(
          inspector: widget.inspector,
          inspection: inspection,
          isPaused: _isPaused,
          isExpanded: _isExpanded,
          onDrag: (details) => setState(
            () => _panelOffset = _keepIn(area, offset + details.delta, size),
          ),
          onSelect: (layer) => _select(layer.element),
          onPause: _togglePause,
          onExpand: () => setState(() => _isExpanded = !_isExpanded),
          onClose: widget.onClose,
        ),
      ),
    );
  }

  static Offset _keepIn(Rect area, Offset offset, Size size) => Offset(
    max(area.left, min(offset.dx, area.right - size.width)),
    max(area.top, min(offset.dy, area.bottom - size.height)),
  );
}

/// The background of the panel and of the hint.
class _Surface extends StatelessWidget {
  const _Surface({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) => Material(
    color: InspectorColors.surface,
    clipBehavior: Clip.antiAlias,
    shape: const RoundedRectangleBorder(
      borderRadius: panelRadius,
      side: BorderSide(color: InspectorColors.hairline),
    ),
    child: child,
  );
}
