import 'package:evidence_flutter_inspector/src/inspection/fact_reading.dart';
import 'package:flutter/widgets.dart';

/// Where a widget is that listens to something.
enum Relation {
  /// The selected widget itself.
  self('this widget'),

  /// A widget below the selected one.
  inside('inside'),

  /// A widget above, which rebuilds the selected one.
  above('above');

  const Relation(this.label);

  /// The name in the panel.
  final String label;
}

/// Something that a widget listens to.
sealed class Source {
  const Source(this.relation, this.widgetName);

  /// Where the listening widget is.
  final Relation relation;

  /// The name of the listening widget.
  final String widgetName;
}

/// A fact that a widget listens to.
final class FactSource extends Source {
  /// Creates a source for the fact of [reading].
  const FactSource(super.relation, super.widgetName, this.reading);

  /// The state of the fact.
  final FactReading reading;

  /// Whether the rule of the fact has failed.
  bool get hasFailed => reading.status == FactStatus.failed;
}

/// A listenable or a stream from outside the graph.
final class OtherSource extends Source {
  /// Creates a source with a name and a value.
  const OtherSource(
    super.relation,
    super.widgetName, {
    required this.name,
    required this.value,
  });

  /// The type and the identity of the object.
  final String name;

  /// The current value, if the object has one.
  final String? value;
}

/// One widget on the way from the tapped point to the root.
final class TreeLayer {
  /// Describes the widget of [element].
  const TreeLayer(
    this.element, {
    required this.name,
    required this.isImportant,
    required this.isReactive,
  });

  /// The place of the widget in the tree.
  final Element element;

  /// The type of the widget.
  final String name;

  /// Whether the widget says more than the layout around it.
  final bool isImportant;

  /// Whether the widget listens to something.
  final bool isReactive;
}

/// Everything known about the selected widget at one moment.
final class Inspection {
  /// Creates an inspection of the widget `layers[index]`.
  const Inspection({
    required this.time,
    required this.layers,
    required this.index,
    required this.bounds,
    required this.keyLabel,
    required this.location,
    required this.facts,
    required this.others,
    required this.inherited,
    required this.isTruncated,
  });

  /// When the state was read.
  final DateTime time;

  /// The widgets from the tapped one up to the root.
  final List<TreeLayer> layers;

  /// The position of the selected widget in [layers].
  final int index;

  /// The place of the widget on the screen, if it has one.
  final Rect? bounds;

  /// The key of the widget.
  final String? keyLabel;

  /// The line of code that has created the widget, known in debug builds.
  final String? location;

  /// The facts that the widget depends on, the closest first.
  final List<FactSource> facts;

  /// Other things that the widget depends on.
  final List<OtherSource> others;

  /// The inherited widgets that the widget depends on.
  final List<String> inherited;

  /// Whether the widget contains too many others to look at all of them.
  final bool isTruncated;

  /// The selected widget.
  TreeLayer get selected => layers[index];

  /// The closest important widget above the selected one, or else the next.
  TreeLayer? get parent {
    final above = layers.skip(index + 1);
    return above.where((layer) => layer.isImportant).firstOrNull ??
        above.firstOrNull;
  }

  /// Whether one of the rules has failed.
  bool get hasFailure => facts.any((it) => it.hasFailed);

  /// One sentence for somebody who does not know the code.
  String get summary {
    if (facts.where((it) => it.hasFailed).firstOrNull case FactSource(
      :final reading,
    )) {
      return '${reading.label}: ${reading.reason}';
    }
    if (facts.isNotEmpty) return 'Depends on ${_count(facts.length, 'fact')}';
    if (others.isNotEmpty) {
      return 'Depends on no facts, but on '
          '${_count(others.length, 'other source')}';
    }
    return 'Listens to nothing. Look at a widget above it.';
  }

  static String _count(int count, String noun) =>
      '$count $noun${count == 1 ? '' : 's'}';

  /// A text for a bug report.
  String toReport() {
    final out = StringBuffer()
      ..writeln('Widget: ${selected.name}')
      ..writeln('Time: ${time.toUtc().toIso8601String()}');
    if (keyLabel case final key?) out.writeln('Key: $key');
    if (location case final location?) out.writeln('Created at: $location');
    if (bounds case final bounds?) out.writeln('Bounds: $bounds');
    final above = layers.skip(index + 1).where((it) => it.isImportant);
    out
      ..writeln('Above: ${above.map((it) => it.name).join(' < ')}')
      ..writeln('Summary: $summary');
    if (facts.isNotEmpty) out.writeln('\nFacts');
    for (final FactSource(:reading, :relation, :widgetName) in facts) {
      out
        ..writeln('- ${reading.label} = ${reading.value}')
        ..writeln('  ${reading.reason}')
        ..writeln('  Read by $widgetName (${relation.label})');
      for (final input in reading.inputs) {
        out.writeln('  < ${input.label} = ${input.value} (${input.reason})');
      }
      for (final entry in reading.history) {
        out.writeln('  ${entry.at.toUtc().toIso8601String()} ${entry.detail}');
      }
    }
    if (others.isNotEmpty) out.writeln('\nOther sources');
    for (final other in others) {
      final value = other.value == null ? '' : ' = ${other.value}';
      out.writeln('- ${other.name}$value (${other.relation.label})');
    }
    return out.toString();
  }
}
