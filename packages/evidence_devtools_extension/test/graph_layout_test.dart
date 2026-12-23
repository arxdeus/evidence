import 'package:evidence_devtools_extension/src/ui/graph_layout.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  GraphLayout layout(Map<int, List<int>> inputs) =>
      GraphLayout.of(inputs.keys, (node) => inputs[node]!);

  test('puts every rule to the right of its inputs', () {
    final layers = layout({
      1: [],
      2: [1],
      3: [2],
      4: [],
    }).layers;
    expect(layers.map((layer) => layer.toSet()), [
      {1, 4},
      {2},
      {3},
    ]);
  });

  test('gives a long edge its own place in every layer that it passes', () {
    final result = layout({
      1: [],
      2: [1],
      3: [2],
      4: [1, 3],
      5: [1, 3],
    });
    final bends = result.bendsBetween(1, 4);
    expect(bends, hasLength(2));
    expect(result.bendsBetween(1, 5), bends, reason: 'they share the way');
    expect(result.layers[1].toSet(), {2, bends.first});
    expect(result.layers[2].toSet(), {3, bends.last});
    expect(result.bendsBetween(1, 2), isEmpty);
  });

  test('an edge back to the left has no bends', () {
    final result = layout({
      1: [3],
      2: [1],
      3: [2],
    });
    expect(result.bendsBetween(3, 1), isEmpty);
  });

  test('ends on a cycle and keeps every node', () {
    final layers = layout({
      1: [2],
      2: [1],
      3: [3],
    }).layers;
    expect(layers.expand((layer) => layer).toSet(), {1, 2, 3});
  });

  test('ignores inputs that are not shown', () {
    expect(
      layout({
        2: [1],
      }).layers,
      [
        [2],
      ],
    );
  });

  test('avoids crossings', () {
    final layers = layout({
      1: [],
      2: [],
      3: [2],
      4: [1],
    }).layers;
    final top = layers[0].first;
    expect(layers[1].first, top == 1 ? 4 : 3);
  });

  test('finds what belongs to a node, but not its siblings', () {
    const inputs = {
      1: <int>[],
      2: [1],
      3: [1],
      4: [2],
    };
    expect(
      relatedTo(
        2,
        inputsOf: (node) => inputs[node]!,
        readersOf: (node) => [
          for (final MapEntry(:key, :value) in inputs.entries)
            if (value.contains(node)) key,
        ],
      ),
      {1, 2, 4},
    );
  });
}
