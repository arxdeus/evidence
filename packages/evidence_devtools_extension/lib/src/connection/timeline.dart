/// What has happened since the last read.
final class TimelinePage {
  /// Creates a page.
  const TimelinePage({
    required this.last,
    required this.created,
    required this.entries,
  });

  /// Reads the answer of the recorder in `evidence_devtools`.
  factory TimelinePage.fromJson(Map<String, Object?> json) => TimelinePage(
    last: json['last']! as int,
    created: json['created']! as int,
    entries: [
      for (final entry in json['entries']! as List<Object?>)
        TimelineEntry.fromJson(entry! as Map<String, Object?>),
    ],
  );

  /// The number of the newest entry.
  final int last;

  /// How many facts and events were created while recording.
  final int created;

  /// The new entries, oldest first.
  final List<TimelineEntry> entries;
}

/// The cause of a [TimelineEntry].
enum EntryKind {
  /// The app has written a fact.
  write,

  /// A rule has got another result.
  rule,

  /// An event was emitted.
  event,
}

/// One change or event.
final class TimelineEntry {
  /// Creates an entry.
  const TimelineEntry({
    required this.number,
    required this.time,
    required this.kind,
    required this.id,
    required this.type,
    required this.after,
    this.label,
    this.before,
    this.frames = const [],
  });

  /// Reads one entry of the recorder.
  factory TimelineEntry.fromJson(Map<String, Object?> json) => TimelineEntry(
    number: json['number']! as int,
    time: DateTime.fromMicrosecondsSinceEpoch(json['time']! as int),
    kind: EntryKind.values.byName(json['kind']! as String),
    id: json['id']! as int,
    type: json['type']! as String,
    label: json['label'] as String?,
    before: json['before'] as String?,
    after: json['after']! as String,
    frames: _framesOf(json['stack'] as String? ?? ''),
  );

  /// The position in the timeline, starting with 1.
  final int number;

  /// When it happened.
  final DateTime time;

  /// What happened.
  final EntryKind kind;

  /// The identity of the fact or the event.
  final int id;

  /// The class of the fact or the event.
  final String type;

  /// The label that the app has given.
  final String? label;

  /// The previous value of a fact.
  final String? before;

  /// The new value of a fact or the payload of an event.
  final String after;

  /// The calls in the app that led here, the innermost first.
  final List<String> frames;

  static final _frame = RegExp(r'^#\d+\s+(.+)$', multiLine: true);

  /// Drops what belongs to evidence or to the SDK.
  static List<String> _framesOf(String stack) => [
    for (final match in _frame.allMatches(stack))
      if (!_internal.hasMatch(match[1]!)) match[1]!,
  ];

  static final _internal = RegExp(
    r'\((package:evidence/|package:evidence_devtools/|dart:|package:flutter/)',
  );
}
