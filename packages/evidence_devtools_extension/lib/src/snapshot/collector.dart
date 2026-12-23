/// Dart code that DevTools evaluates inside the inspected app.
///
/// Every expression runs in the scope of one library of evidence, so it sees
/// the private members of that library. This way the package itself needs no
/// code for DevTools. The expressions only read fields: they compute no rules,
/// call no getters of the app and subscribe to nothing.
///
/// Each one gets a list of instances and returns text: a [rowSeparator] after
/// every instance and a [columnSeparator] between its properties.
library;

/// Separates instances.
const rowSeparator = '\u001e';

/// Separates the properties of an instance.
const columnSeparator = '\u001f';

/// An expression for all instances of a class.
enum Collector {
  /// Facts and rules.
  facts(
    className: 'FactNode',
    type: 'FactNode<Object?>',
    classLibraryUri: 'package:evidence/src/fact/fact.dart',
    libraryUri: 'package:evidence/src/fact/fact.dart',
    columns: [
      'id(it)',
      "it.label ?? ''",
      'it.runtimeType',
      'it is _DerivedFact<Object?> ? it._state.value : -1',
      // A rule that has not run yet has no value to look at.
      """
it is _DerivedFact<Object?> && !it._state.isComputed ? ''
    : it._failure == null ? show(it._value) : show(it._failure!.error)""",
      'it._failure != null',
      """
[for (var edge = it._inputs; edge != null; edge = edge.nextInput)
  id(edge.source)].join(',')""",
      'it._listeners.length',
      'it._equality != null',
    ],
  ),

  /// Events.
  events(
    className: 'Event',
    type: 'Event<Object?>',
    classLibraryUri: 'package:evidence/src/event.dart',
    libraryUri: 'package:evidence/src/event.dart',
    columns: [
      'id(it)',
      "it.label ?? ''",
      'it.runtimeType',
      "[...?it._subscriptions].map(id).join(',')",
    ],
  ),

  /// Lifetimes with the places of what they own, newest first.
  scopes(
    className: 'Scope',
    type: 'Scope',
    classLibraryUri: 'package:evidence/src/scope.dart',
    libraryUri: 'package:evidence/src/scope.dart',
    columns: [
      'id(it)',
      'it.runtimeType',
      'it._isDisposed',
      """
[for (var link = it._newest; link != null; link = link._older)
  id(link)].join(',')""",
    ],
  ),

  /// The places of owned items and callbacks.
  owned(
    className: 'Link',
    type: 'Link',
    classLibraryUri: 'package:evidence/src/scope.dart',
    libraryUri: 'package:evidence/src/scope.dart',
    columns: [
      'id(it)',
      "it is _Owned ? 'owns' : it is Release ? 'calls' : ''",
      'it is _Owned ? id(it.item) : 0',
      "it is _Owned ? it.item.runtimeType : it is Release ? it._callback : ''",
    ],
  ),

  /// The places of synchronizations.
  synchronizations(
    className: 'Link',
    type: 'Link',
    classLibraryUri: 'package:evidence/src/scope.dart',
    libraryUri: 'package:evidence/src/synchronizations.dart',
    columns: [
      'id(it)',
      "it is _Observed ? 'observes' : it is _Subscribed ? 'listens' : ''",
      'id(it is _Observed ? it._source : it is _Subscribed ? it.subscription : 0)',
      """
it is _Observed ? it._source.runtimeType
    : it is _Subscribed ? it.subscription.runtimeType : ''""",
    ],
  ),

  /// Pipelines.
  pipelines(
    className: 'Pipeline',
    type: 'Pipeline',
    classLibraryUri: 'package:evidence/src/pipeline/pipeline.dart',
    libraryUri: 'package:evidence/src/pipeline/pipeline.dart',
    columns: [
      'id(it)',
      'it._queue._isActive',
      'it._queue._isDisposeRequested',
      'it._queue._queued.length',
      'it._queue._running.length',
      'it._queue._running.where((task) => task._isCancelled).length',
    ],
  );

  const Collector({
    required this.className,
    required this.type,
    required this.classLibraryUri,
    required this.libraryUri,
    required this.columns,
  });

  /// The class whose instances are listed, together with its subtypes.
  final String className;

  /// What to cast the instances to.
  final String type;

  /// The library that declares the class.
  final String classLibraryUri;

  /// The library whose private members the expression reads.
  final String libraryUri;

  /// The properties of `it`, one Dart expression for each.
  final List<String> columns;

  /// Describes all `items`.
  String get expression =>
      '''
(() {
  $_helpers
  return [
    for (final item in items) if (item case final $type it)
      <Object?>[${columns.join(', ')}].map(text).join('\\u001f'),
  ].join('\\u001e');
})()''';

  // `show` prints only values whose text is short and calls no code of the app.
  static const _helpers = r'''
int id(Object? object) => identityHashCode(object);
String cut(String text) =>
    text.length <= 200 ? text : '${text.substring(0, 200)}…';
String text(Object? value) => '$value'
    .replaceAll('\u001e', ' ').replaceAll('\u001f', ' ');
String show(Object? value) => cut(switch (value) {
  null || num() || bool() || BigInt() || DateTime() || Duration() || Uri() ||
  Type() || Symbol() => '$value',
  String() => "'$value'",
  Enum() => '${value.runtimeType}.${value.name}',
  Error() || Exception() => '$value',
  List() || Set() => '${value.runtimeType} (${(value as Iterable).length})',
  Map() => '${value.runtimeType} (${value.length})',
  _ => '${value.runtimeType}',
});
''';
}
