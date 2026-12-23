import 'dart:io';

import 'package:test/test.dart';

import '../example/evidence_example.dart' as example;

void main() {
  test('the example prints what its comments promise', () async {
    final lines = <String>[];
    await example.run(lines.add);
    expect(lines, [
      'результаты показаны',
      'Аня открывает: кот 1',
      'результаты скрыты',
    ]);
  });

  test('concept.md shows the code of the example', () {
    final code = File('example/evidence_example.dart').readAsStringSync();
    final document = File('concept.md').readAsStringSync();
    final blocks = RegExp(
      r'```dart example\n(.*?)```',
      dotAll: true,
    ).allMatches(document).map((match) => match[1]!).toList();
    expect(blocks, isNotEmpty);
    for (final block in blocks) {
      expect(code, contains(block));
    }
  });
}
