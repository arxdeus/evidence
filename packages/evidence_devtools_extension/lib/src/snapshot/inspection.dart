import 'package:evidence_devtools_extension/src/snapshot/collector.dart';
import 'package:evidence_devtools_extension/src/snapshot/heap_session.dart';
import 'package:vm_service/vm_service.dart';

/// What only a look at the object itself can tell.
final class Inspection {
  /// Creates the result of one look.
  const Inspection({
    this.value,
    this.rule,
    this.listeners = const [],
    this.holders = const [],
  });

  /// The value or the error of a fact, or the scope itself.
  final ObjectNode? value;

  /// The function that computes the value.
  final CodeLocation? rule;

  /// The functions that listen, except those of evidence itself.
  final List<CodeLocation> listeners;

  /// The fields and variables of the app that hold the object.
  final List<String> holders;
}

/// A place in the code of the app.
final class CodeLocation {
  /// Creates a place of the function [name].
  const CodeLocation(this.name, this.uri, this.line);

  /// The name of the function, or `<anonymous closure>`.
  final String name;

  /// The library or the part.
  final String uri;

  /// The line, if it is known.
  final int? line;

  @override
  String toString() => line == null ? uri : '$uri:$line';
}

/// An object that can be opened to see its parts.
final class ObjectNode {
  /// Creates a node for [value], which is a reference or a sentinel.
  const ObjectNode(this.name, this.value);

  /// The field, the index or the key that leads here.
  final String name;

  /// The object. Not a reference if a field is not initialized, for example.
  final Object? value;

  /// The object as one short line.
  String get text => switch (value) {
    InstanceRef(kind: InstanceKind.kString, :final valueAsString) =>
      "'$valueAsString'",
    InstanceRef(:final valueAsString?) => valueAsString,
    InstanceRef(:final closureFunction?) => 'Function ${closureFunction.name}',
    // The class would be a private one, for example `_GrowableList`.
    InstanceRef(:final kind, :final length?) when _collections.contains(kind) =>
      '$kind ($length)',
    InstanceRef(:final classRef) => classRef!.name!,
    Sentinel(:final valueAsString?) => valueAsString,
    _ => '$value',
  };

  /// Whether the object has parts to show.
  bool get isExpandable => switch (value) {
    InstanceRef(:final kind) => !_plainKinds.contains(kind),
    _ => false,
  };

  static const _collections = {
    InstanceKind.kList,
    InstanceKind.kMap,
    InstanceKind.kSet,
  };

  static const _plainKinds = {
    InstanceKind.kNull,
    InstanceKind.kBool,
    InstanceKind.kInt,
    InstanceKind.kDouble,
    InstanceKind.kString,
    InstanceKind.kClosure,
    InstanceKind.kType,
  };
}

/// How many parts of one object are loaded.
const maxParts = 100;

/// Finds the object with the identity [id] and looks at it closely.
///
/// Returns `null` if it is no longer in memory.
Future<Inspection?> inspect(
  HeapSession session,
  Collector collector,
  int id,
) async {
  final ref = await session.evaluate(
    '[...items.where((item) => identityHashCode(item) == $id), null].first',
    libraryUri: collector.libraryUri,
    scope: {'items': (await session.instancesOf(collector)).id!},
  );
  if (ref.kind == InstanceKind.kNull) return null;

  final holders = _describeHolders(await session.holdersOf(ref));
  if (collector != Collector.facts) {
    return Inspection(value: ObjectNode('', ref), holders: holders);
  }
  final fields = _fieldsOf(await session.load(ref));
  final failure = fields['_failure'];
  return Inspection(
    value: failure is InstanceRef && failure.kind != InstanceKind.kNull
        ? ObjectNode('error', _fieldsOf(await session.load(failure))['error'])
        : ObjectNode('value', fields['_value']),
    rule: _locate(fields['_compute']),
    listeners: await _readListeners(session, fields['_listeners']),
    holders: holders,
  );
}

/// The parts of [node]: fields, elements or entries, at most [maxParts].
Future<List<ObjectNode>> readParts(HeapSession session, ObjectNode node) async {
  final ref = node.value! as InstanceRef;
  final object = await session.load(ref, offset: 0, count: maxParts);
  final parts = [
    for (final field in object.fields ?? const <BoundField>[])
      ObjectNode(_fieldName(field.name), field.value),
    for (final (index, element) in (object.elements ?? const []).indexed)
      ObjectNode('$index', element),
    for (final entry in object.associations ?? const <MapAssociation>[])
      ObjectNode(ObjectNode('', entry.key).text, entry.value),
  ];
  final rest = (ref.length ?? 0) - maxParts;
  return [
    ...parts,
    if (rest > 0 && object.fields == null) ObjectNode('…', 'and $rest more'),
  ];
}

/// Calls `toString`, which runs code of the app.
Future<String> readText(HeapSession session, ObjectNode node) async {
  final ref = node.value! as InstanceRef;
  return await session.textOf(await session.evaluateOn(ref.id!, 'toString()'));
}

/// A positional field of a record has only a number.
String _fieldName(Object? name) => name is int ? '\$$name' : '$name';

Map<Object?, Object?> _fieldsOf(Instance object) => {
  for (final field in object.fields ?? const <BoundField>[])
    field.name: field.value,
};

CodeLocation? _locate(Object? closure) {
  if (closure is! InstanceRef) return null;
  final function = closure.closureFunction;
  final location = function?.location;
  if (function == null || location == null) return null;
  return CodeLocation(function.name!, location.script!.uri!, location.line);
}

/// Follows the ring of listeners inside a fact.
Future<List<CodeLocation>> _readListeners(
  HeapSession session,
  Object? first,
) async {
  final result = <CodeLocation>[];
  var node = first;
  for (var i = 0; i < maxParts; i++) {
    if (node is! InstanceRef || node.kind == InstanceKind.kNull) break;
    final fields = _fieldsOf(await session.load(node));
    final location = _locate(fields['_callback']);
    if (location != null && !_isInternal(location.uri)) result.add(location);
    node = fields['_next'];
  }
  return result;
}

List<String> _describeHolders(List<InboundReference> references) =>
    {for (final reference in references) ?_describeHolder(reference)}.toList();

String? _describeHolder(InboundReference reference) {
  final field = switch (reference.parentField) {
    FieldRef(:final name) => name,
    final String name => name,
    _ => null,
  };
  return switch (reference.source) {
    InstanceRef(:final classRef?)
        when field != null && !_isInternal(classRef.library?.uri) =>
      '${classRef.name}.$field',
    FieldRef(:final name, owner: ClassRef(name: final owner)) => '$owner.$name',
    FieldRef(:final name) => name,
    _ => null,
  };
}

bool _isInternal(String? uri) =>
    uri == null || uri.startsWith('package:evidence/') || uri == 'dart:core';
