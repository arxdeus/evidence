/// Everything that evidence knows at one moment.
final class Snapshot {
  /// Creates a snapshot and links its parts to each other.
  Snapshot({
    required Iterable<FactInfo> facts,
    required Iterable<EventInfo> events,
    required Iterable<ScopeInfo> scopes,
    required Iterable<PipelineInfo> pipelines,
    this.fields = const {},
    this.duration = Duration.zero,
  }) : facts = {for (final fact in facts) fact.id: fact},
       events = {for (final event in events) event.id: event},
       scopes = {for (final scope in scopes) scope.id: scope},
       pipelines = {for (final pipeline in pipelines) pipeline.id: pipeline} {
    for (final fact in this.facts.values) {
      fact.field = fields[fact.id];
      for (final input in fact.inputs) {
        this.facts[input]?.readers.add(fact.id);
      }
    }
    for (final event in this.events.values) {
      event.field = fields[event.id];
    }
    for (final pipeline in this.pipelines.values) {
      pipeline.field = fields[pipeline.id];
    }
    for (final scope in this.scopes.values) {
      for (final link in scope.links) {
        _connect(scope, link);
      }
    }
  }

  /// Facts and rules by their identity.
  final Map<int, FactInfo> facts;

  /// Events by their identity.
  final Map<int, EventInfo> events;

  /// Lifetimes by their identity.
  final Map<int, ScopeInfo> scopes;

  /// Pipelines by their identity.
  final Map<int, PipelineInfo> pipelines;

  /// The fields that hold facts, events and pipelines, by their identity.
  final Map<int, String> fields;

  /// How long the app and the connection needed.
  final Duration duration;

  void _connect(ScopeInfo scope, LinkInfo link) {
    switch (link.kind) {
      case LinkKind.owns:
        scopes[link.target]?.parent = scope.id;
        pipelines[link.target]?.owner = scope.id;
      case LinkKind.observes:
        facts[link.target]?.observers.add(scope.id);
      case LinkKind.listens:
        for (final event in events.values) {
          if (event.subscriptions.contains(link.target)) {
            event.observers.add(scope.id);
          }
        }
      case LinkKind.calls || LinkKind.other:
    }
  }

  /// The scopes that nothing owns, for example the one of the app.
  Iterable<ScopeInfo> get rootScopes =>
      scopes.values.where((scope) => scope.parent == null);

  /// The name of the fact, event, scope or pipeline [id].
  String? nameOf(int id) =>
      facts[id]?.name ??
      events[id]?.name ??
      scopes[id]?.type ??
      pipelines[id]?.name;
}

/// A fact or a rule.
final class FactInfo {
  /// Creates a description of one fact.
  FactInfo({
    required this.id,
    required this.label,
    required this.type,
    required this.state,
    required this.value,
    required this.hasFailed,
    required this.inputs,
    required this.listenerCount,
    required this.hasCustomEquality,
  });

  /// The identity hash code, which stays the same between snapshots.
  final int id;

  /// The label that the app has given.
  final String? label;

  /// The type of the value.
  final String type;

  /// What stage a rule is at, or `null` for a fact that is written directly.
  final RuleState? state;

  /// The value or the error as text. Objects show only their type.
  final String value;

  /// Whether the rule has thrown an error instead of computing a value.
  final bool hasFailed;

  /// The facts that the last evaluation has read, in order.
  final List<int> inputs;

  /// The number of listeners, not counting rules.
  final int listenerCount;

  /// Whether the app decides what counts as a change.
  final bool hasCustomEquality;

  /// The field that holds this fact, for example `Search.query`.
  String? field;

  /// The rules that have read this fact.
  final List<int> readers = [];

  /// The scopes that listen to this fact.
  final List<int> observers = [];

  /// Whether a rule computes the value.
  bool get isDerived => state != null;

  /// Whether the value is up to date without a read.
  bool get isLive => state?.isSubscribed ?? true;

  /// The best name that is known.
  String get name => label ?? field ?? '$type #${_shortId(id)}';

  /// The value with a note if the app would compute another one now.
  String get valueNote => switch (state) {
    RuleState(isComputed: false) => 'not computed',
    RuleState(isSubscribed: false) => '$value (when last read)',
    _ => value,
  };
}

/// The stage of a rule. Mirrors the flags inside evidence.
extension type const RuleState(int value) {
  /// The rule has run at least once.
  bool get isComputed => value & 1 != 0;

  /// The inputs report their changes to the rule.
  bool get isSubscribed => value & 2 != 0;

  /// The value needs no check.
  bool get isFresh => value & 4 != 0;

  /// The rule is running right now.
  bool get isRunning => value & 8 != 0;
}

/// An event.
final class EventInfo {
  /// Creates a description of one event.
  EventInfo({
    required this.id,
    required this.label,
    required this.type,
    required this.subscriptions,
  });

  /// The identity hash code.
  final int id;

  /// The label that the app has given.
  final String? label;

  /// The type of the payload.
  final String type;

  /// The identities of the subscriptions.
  final List<int> subscriptions;

  /// The field that holds this event.
  String? field;

  /// The scopes that listen to this event.
  final List<int> observers = [];

  /// The best name that is known.
  String get name => label ?? field ?? '$type #${_shortId(id)}';
}

/// A lifetime.
final class ScopeInfo {
  /// Creates a description of one scope.
  ScopeInfo({
    required this.id,
    required this.type,
    required this.isDisposed,
    required this.links,
  });

  /// The identity hash code.
  final int id;

  /// The class: `Scope` or a controller of the app.
  final String type;

  /// Whether the scope has ended. It is still in memory, so somebody holds it.
  final bool isDisposed;

  /// What the scope will end, oldest first.
  final List<LinkInfo> links;

  /// The scope that will end this one.
  int? parent;
}

/// What a scope does with the target of a link.
enum LinkKind {
  /// Ends another object together with itself.
  owns,

  /// Listens to a fact.
  observes,

  /// Listens to a stream, usually of an event.
  listens,

  /// Calls a function in the end, for example to cancel a timer.
  calls,

  /// Something that this version does not know.
  other,
}

/// One thing that a scope will end.
final class LinkInfo {
  /// Creates a description of one link.
  const LinkInfo({
    required this.kind,
    required this.target,
    required this.type,
  });

  /// What the scope does with [target].
  final LinkKind kind;

  /// The identity of the owned or observed object, or 0.
  final int target;

  /// The class of the target, or the function that will be called.
  final String type;
}

/// A pipeline.
final class PipelineInfo {
  /// Creates a description of one pipeline.
  PipelineInfo({
    required this.id,
    required this.isActive,
    required this.isClosing,
    required this.queued,
    required this.running,
    required this.canceled,
  });

  /// The identity hash code.
  final int id;

  /// Whether tasks may start.
  final bool isActive;

  /// Whether the pipeline was disposed. It may still wait for its tasks.
  final bool isClosing;

  /// How many tasks wait for their turn.
  final int queued;

  /// How many tasks have not returned yet.
  final int running;

  /// How many of the [running] ones should stop.
  final int canceled;

  /// The field that holds this pipeline.
  String? field;

  /// The scope that will dispose the pipeline.
  int? owner;

  /// The best name that is known.
  String get name => field ?? 'Pipeline #${_shortId(id)}';
}

String _shortId(int id) => id.toRadixString(16).padLeft(4, '0').substring(0, 4);
