import 'dart:async';

import 'package:devtools_app_shared/ui.dart';
import 'package:evidence_devtools_extension/src/connection/app_connection.dart';
import 'package:evidence_devtools_extension/src/heap/inspection.dart';
import 'package:evidence_devtools_extension/src/ui/style.dart';
import 'package:material_ui/material_ui.dart';

/// An object of the app. Its parts are loaded when it is opened.
class ObjectTree extends StatefulWidget {
  /// Creates a closed node.
  const ObjectTree(this.connection, this.node, {super.key});

  /// Loads the parts.
  final AppConnection connection;

  /// The shown object.
  final ObjectNode node;

  @override
  State<ObjectTree> createState() => _ObjectTreeState();
}

class _ObjectTreeState extends State<ObjectTree> {
  bool _isOpen = false;
  List<ObjectNode>? _parts;
  String? _text;

  Future<void> _toggle() async {
    setState(() => _isOpen = !_isOpen);
    if (!_isOpen || _parts != null) return;
    List<ObjectNode> parts;
    try {
      parts = await widget.connection.readParts(widget.node);
    } on Object catch (error) {
      parts = [ObjectNode('error', '$error')];
    }
    if (mounted) setState(() => _parts = parts);
  }

  Future<void> _callToString() async {
    String text;
    try {
      text = await widget.connection.readText(widget.node);
    } on Object catch (error) {
      text = '$error';
    }
    if (mounted) setState(() => _text = text);
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _buildLine(context),
      if (_text case final text?)
        Padding(
          padding: const EdgeInsets.only(left: largeSpacing),
          child: SelectableText(text, style: Theme.of(context).fixedFontStyle),
        ),
      if (_isOpen)
        Padding(
          padding: const EdgeInsets.only(left: largeSpacing),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_parts == null) const Text('…'),
              for (final part in _parts ?? const <ObjectNode>[])
                ObjectTree(widget.connection, part),
            ],
          ),
        ),
    ],
  );

  Widget _buildLine(BuildContext context) {
    final theme = Theme.of(context);
    final node = widget.node;
    return Row(
      children: [
        Expanded(
          child: InkWell(
            onTap: node.isExpandable ? () => unawaited(_toggle()) : null,
            child: Row(
              children: [
                SizedBox(
                  width: actionsIconSize,
                  child: node.isExpandable
                      ? Icon(
                          _isOpen ? Icons.arrow_drop_down : Icons.arrow_right,
                          size: actionsIconSize,
                        )
                      : null,
                ),
                if (node.name.isNotEmpty)
                  Text('${node.name}: ', style: theme.subtleFixedFontStyle),
                Expanded(
                  child: Text(
                    node.text,
                    style: theme.fixedFontStyle.copyWith(
                      color: theme.colorScheme.ofValue(node.text),
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ),
        if (node.isExpandable)
          DevToolsButton.iconOnly(
            icon: Icons.short_text,
            tooltip: 'Call toString() in the app',
            outlined: false,
            onPressed: () => unawaited(_callToString()),
          ),
      ],
    );
  }
}
