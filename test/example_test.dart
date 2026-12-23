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
}
