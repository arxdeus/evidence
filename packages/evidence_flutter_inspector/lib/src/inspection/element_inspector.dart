import 'dart:developer' show CreationLocation;

import 'package:evidence/evidence.dart';
import 'package:evidence/inspector.dart';
// The packages are released together, see fact_reading.dart.
// ignore: implementation_imports
import 'package:evidence/src/fact/fact.dart' show FactNode;
import 'package:evidence_flutter_inspector/src/inspection/fact_reading.dart';
import 'package:evidence_flutter_inspector/src/inspection/inspection.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Finds widgets on the screen and what they listen to.
final class ElementInspector {
  /// Creates an inspector for the widgets below [root].
  const ElementInspector(this.inspector, this.root);

  /// Reads the facts.
  final Inspector inspector;

  /// The widget that contains the whole app.
  final Element root;

  /// How many widgets inside the selected one are searched for sources.
  static const _maxSearched = 1500;

  /// Widgets that only arrange or decorate others.
  static final _layoutNames = {
    ...'AbsorbPointer Actions Align AnnotatedRegion AspectRatio Builder Center '
            'ClipOval ClipPath ClipRRect ClipRect ColoredBox Column ConstrainedBox '
            'Container CustomPaint DecoratedBox DefaultTextStyle Directionality '
            'Expanded ExcludeSemantics FittedBox Flexible Focus FocusScope '
            'FractionallySizedBox GestureDetector Icon IconTheme IgnorePointer '
            'Image Ink InkResponse InkWell KeyedSubtree LayoutBuilder LimitedBox '
            'Listener Material MediaQuery MergeSemantics MetaData Offstage Opacity '
            'Padding PhysicalModel PhysicalShape Positioned RawGestureDetector '
            'RawImage RepaintBoundary RichText Row SafeArea Scrollable Semantics '
            'Shortcuts ShrinkWrappingViewport SingleChildScrollView SizedBox '
            'SliverGrid SliverList SliverPadding SliverToBoxAdapter Spacer Stack '
            'Text Transform Viewport Visibility Wrap'
        .split(' '),
  };

  /// Finds the deepest visible widget at [position].
  Element? hitTest(Offset position) {
    final target = _hitRenderObject(position);
    return _smallestAt(target ?? root, position) ?? target;
  }

  /// The widget to select after a tap on [leaf].
  ///
  /// That is the closest one that tells more than the layout.
  Element defaultSelection(Element leaf) {
    for (final element in _chainFrom(leaf)) {
      if (_isImportant(element)) return element;
    }
    return leaf;
  }

  /// Reads the state of [selected].
  ///
  /// The layers start at [leaf], so that one can also go back down.
  Inspection inspect(Element selected, {Element? leaf}) {
    var chain = _chainFrom(leaf != null && leaf.mounted ? leaf : selected);
    // A widget with a global key may have moved away from the leaf.
    if (!chain.contains(selected)) chain = _chainFrom(selected);
    final index = chain.indexOf(selected);

    final sources = _Sources(inspector)..add(selected, Relation.self);
    final inherited = _dependenciesOf(selected);
    for (final dependency in inherited) {
      sources.add(dependency, Relation.self, reader: selected);
    }
    final isTruncated = _searchInside(selected, sources);
    for (final ancestor in chain.skip(index + 1)) {
      sources.add(ancestor, Relation.above);
    }

    return Inspection(
      time: DateTime.now(),
      layers: [
        for (final element in chain)
          TreeLayer(
            element,
            name: _nameOf(element),
            isImportant: _isImportant(element),
            isReactive: _listenedBy(element).isNotEmpty,
          ),
      ],
      index: index,
      bounds: _boundsOf(selected),
      keyLabel: selected.widget.key?.toString(),
      location: switch (CreationLocation.of(selected.widget)) {
        CreationLocation(:final file, :final line) => '$file:$line',
        null => null,
      },
      facts: sources.facts,
      others: sources.others,
      inherited: [for (final it in inherited) _nameOf(it)],
      isTruncated: isTruncated,
    );
  }

  // Looking for the tapped widget.

  Element? _hitRenderObject(Offset position) {
    final box = root.renderObject;
    if (box is! RenderBox || !box.hasSize) return null;
    final result = BoxHitTestResult();
    box.hitTest(result, position: box.globalToLocal(position));
    final elements = Map<Object, Element>.identity();
    _index(root, elements);
    for (final entry in result.path) {
      if (elements[entry.target] case final element?) return element;
    }
    return null;
  }

  static void _index(Element element, Map<Object, Element> elements) {
    if (element.renderObject case final object?) {
      elements.putIfAbsent(object, () => element);
    }
    _visitVisible(element, (child) => _index(child, elements));
  }

  /// Also finds widgets that ignore pointers, unlike a normal hit test.
  static Element? _smallestAt(Element start, Offset position) {
    Element? best;
    var bestArea = double.infinity;
    void visit(Element element) {
      final bounds = _boundsOf(element);
      final isHit = bounds != null && bounds.contains(position);
      if (bounds != null && !isHit && _clips(element.widget)) return;
      if (isHit && bounds.width * bounds.height <= bestArea) {
        best = element;
        bestArea = bounds.width * bounds.height;
      }
      _visitVisible(element, visit);
    }

    visit(start);
    return best;
  }

  static bool _clips(Widget widget) => switch (widget) {
    ClipRect() || ClipRRect() || ClipOval() || ClipPath() || Viewport() => true,
    _ => false,
  };

  static void _visitVisible(Element element, ElementVisitor visitor) {
    if (element.widget case Opacity(opacity: <= 0)) return;
    element.debugVisitOnstageChildren(visitor);
  }

  static Rect? _boundsOf(Element element) {
    final box = element.renderObject;
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    return MatrixUtils.transformRect(
      box.getTransformTo(null),
      Offset.zero & box.size,
    );
  }

  // Walking the tree.

  /// The widgets from [leaf] to the root of its page.
  List<Element> _chainFrom(Element leaf) {
    final chain = [leaf];
    if (identical(leaf, root)) return chain;
    leaf.visitAncestorElements((ancestor) {
      if (ancestor.widget is Overlay || ancestor.widget is Navigator) {
        return false;
      }
      chain.add(ancestor);
      return !identical(ancestor, root);
    });
    return chain;
  }

  /// Adds what the widgets below [start] listen to, level by level.
  ///
  /// Returns whether it gave up before the end.
  static bool _searchInside(Element start, _Sources sources) {
    final queue = <Element>[];
    _visitVisible(start, queue.add);
    // The queue grows during the loop.
    for (var i = 0; i < queue.length; i++) {
      if (i == _maxSearched) return true;
      sources.add(queue[i], Relation.inside);
      _visitVisible(queue[i], queue.add);
    }
    return false;
  }

  /// The inherited widgets that [element] depends on. Empty in release builds.
  static List<Element> _dependenciesOf(Element element) => [
    for (final property in _propertiesOf(element))
      if (property.name == 'dependencies')
        if (property.value case final Iterable<InheritedElement> found)
          ...found,
  ];

  /// Runs `debugFillProperties` of the app, which may fail.
  static List<DiagnosticsNode> _propertiesOf(Diagnosticable object) {
    try {
      return object.toDiagnosticsNode().getProperties();
    } on Object {
      return const [];
    }
  }

  // Describing a widget.

  static String _nameOf(Element element) =>
      objectRuntimeType(element.widget, 'Widget');

  static bool _isImportant(Element element) =>
      _isFromApp(element) || _listenedBy(element).isNotEmpty;

  /// Whether the app has created the widget, and not only for the layout.
  static bool _isFromApp(Element element) {
    final name = _nameOf(element).split('<').first;
    return !_layoutNames.contains(name) && _isCreatedByApp(element.widget);
  }

  /// Whether the code of the app has created [widget], and not Flutter or a
  /// published package.
  ///
  /// Without the locations of widgets, any of them may come from the app.
  static bool _isCreatedByApp(Widget widget) {
    final location = CreationLocation.of(widget);
    if (location != null) return !_libraryPath.hasMatch(location.file);
    return !WidgetInspectorService.instance.isWidgetCreationTracked();
  }

  static final _libraryPath = RegExp(
    '/packages/flutter/|/hosted/|[./]pub-cache/',
    caseSensitive: false,
  );

  /// The listenables and streams that rebuild the widget of [element].
  static List<Object> _listenedBy(Element element) => switch (element.widget) {
    ValueListenableBuilder<Object?>(:final valueListenable) => [
      valueListenable,
    ],
    AnimatedWidget(:final listenable) => _own(element, listenable),
    InheritedNotifier<Listenable>(:final notifier?) => _own(element, notifier),
    StreamBuilder<Object?>(:final stream?) => [stream],
    _ when _isFromApp(element) => _declaredFacts(element),
    _ => const [],
  };

  /// Leaves out the animations and focus nodes of Flutter itself.
  static List<Object> _own(Element element, Listenable listenable) =>
      listenable is FactNode<Object?> || _isCreatedByApp(element.widget)
      ? [listenable]
      : const [];

  /// The facts in `debugFillProperties` of a widget or its state.
  static List<Object> _declaredFacts(Element element) => [
    ..._factsIn(element.widget),
    if (element is StatefulElement) ..._factsIn(element.state),
  ];

  static Iterable<Object> _factsIn(Diagnosticable object) =>
      _propertiesOf(object)
          .map((property) => property.value)
          .whereType<FactNode<Object?>>();
}

/// Collects sources. The first relation of an object counts.
final class _Sources {
  _Sources(this._inspector);

  final Inspector _inspector;
  final _seen = Set<Object>.identity();

  final facts = <FactSource>[];
  final others = <OtherSource>[];

  /// Adds what [element] listens to, on behalf of [reader] if there is one.
  void add(Element element, Relation relation, {Element? reader}) {
    for (final object in ElementInspector._listenedBy(element)) {
      final source = _factOf(object) ?? object;
      if (!_seen.add(source)) continue;
      final own = ElementInspector._nameOf(element);
      final name = reader == null
          ? own
          : '${ElementInspector._nameOf(reader)} through $own';
      if (source is FactNode<Object?>) {
        final reading = FactReading(_inspector, source);
        facts.add(FactSource(relation, name, reading));
      } else {
        others.add(
          OtherSource(
            relation,
            name,
            name: describeIdentity(source),
            value: source is ValueListenable<Object?>
                ? describeWith(_inspector, source, () => source.value)
                : null,
          ),
        );
      }
    }
  }

  /// The fact behind a [Fact.stream], which is equal for the same fact.
  FactNode<Object?>? _factOf(Object object) {
    if (object is! Stream<Object?>) return null;
    for (final fact in _inspector.facts) {
      if (fact is Fact<Object?> && fact.stream == object) return fact;
    }
    return null;
  }
}
