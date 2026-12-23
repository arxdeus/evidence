import 'package:evidence/evidence.dart';

const _maxLength = 300;
const _maxItems = 5;

/// Turns [value] into a short text.
///
/// Prints only the first items of a collection, because the whole one may be
/// huge. Any failure of a user-defined `toString` stays here, and the facts it
/// reads do not become inputs of the running rule.
String describe(Object? value) {
  try {
    return _truncate(untracked(() => _print(value)));
  } on Object catch (error) {
    return '<${value.runtimeType}: toString failed with ${error.runtimeType}>';
  }
}

String _print(Object? value) => switch (value) {
  String() => "'${_truncate(value)}'",
  Map() => _printItems(
    '{',
    value.entries.map((entry) => '${entry.key}: ${entry.value}'),
    value.length,
    '}',
  ),
  Set() => _printItems('{', value, value.length, '}'),
  List() => _printItems('[', value, value.length, ']'),
  _ => '$value',
};

String _printItems(
  String open,
  Iterable<Object?> items,
  int length,
  String close,
) {
  final shown = items.take(_maxItems).join(', ');
  final rest = length - _maxItems;
  return '$open$shown${rest > 0 ? ', and $rest more' : ''}$close';
}

String _truncate(String text) =>
    text.length <= _maxLength ? text : '${text.substring(0, _maxLength)}…';
