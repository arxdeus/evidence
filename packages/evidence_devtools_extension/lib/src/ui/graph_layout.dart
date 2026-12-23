import 'dart:math';

/// Where the nodes of a directed graph go: sources on the left, and every rule
/// to the right of what it reads.
final class GraphLayout {
  GraphLayout._(this.layers);

  /// Places [nodes], where [inputsOf] tells what a node reads.
  factory GraphLayout.of(
    Iterable<int> nodes,
    Iterable<int> Function(int node) inputsOf,
  ) {
    final known = nodes.toSet();
    Iterable<int> inputs(int node) => inputsOf(node).where(known.contains);
    final layers = _assignLayers(known, inputs);
    _reduceCrossings(layers, inputs);
    return GraphLayout._(layers);
  }

  /// The nodes from left to right, each layer from top to bottom.
  final List<List<int>> layers;

  static List<List<int>> _assignLayers(
    Set<int> nodes,
    Iterable<int> Function(int node) inputsOf,
  ) {
    final depths = <int, int>{};
    final path = <int>{};
    int depthOf(int node) {
      if (depths[node] case final depth?) return depth;
      // The edge that closes a cycle leads back to the left.
      if (!path.add(node)) return -1;
      final depth = inputsOf(node).map(depthOf).fold(-1, max) + 1;
      path.remove(node);
      return depths[node] = depth;
    }

    final layers = <List<int>>[];
    for (final node in nodes) {
      final depth = depthOf(node);
      while (layers.length <= depth) {
        layers.add([]);
      }
      layers[depth].add(node);
    }
    return layers;
  }

  /// Moves every node to the average height of its neighbors.
  static void _reduceCrossings(
    List<List<int>> layers,
    Iterable<int> Function(int node) inputsOf,
  ) {
    final readers = <int, List<int>>{};
    for (final node in layers.expand((layer) => layer)) {
      for (final input in inputsOf(node)) {
        (readers[input] ??= []).add(node);
      }
    }
    for (var sweep = 0; sweep < 4; sweep++) {
      final heights = <int, double>{
        for (final layer in layers)
          for (final (index, node) in layer.indexed)
            node: (index + 0.5) / layer.length,
      };
      final neighborsOf = sweep.isEven
          ? inputsOf
          : (int node) => readers[node] ?? const <int>[];
      for (final layer in layers) {
        final wanted = {
          for (final node in layer)
            node: _average(neighborsOf(node), heights) ?? heights[node]!,
        };
        layer.sort((a, b) => wanted[a]!.compareTo(wanted[b]!));
      }
    }
  }

  static double? _average(Iterable<int> nodes, Map<int, double> heights) {
    if (nodes.isEmpty) return null;
    final sum = nodes.fold(0.0, (sum, node) => sum + heights[node]!);
    return sum / nodes.length;
  }
}

/// Everything that [start] depends on and everything that depends on it.
Set<int> relatedTo(
  int start, {
  required Iterable<int> Function(int node) inputsOf,
  required Iterable<int> Function(int node) readersOf,
}) {
  Set<int> reach(Iterable<int> Function(int node) next) {
    final reached = <int>{};
    final queue = [start];
    while (queue.isNotEmpty) {
      final node = queue.removeLast();
      if (reached.add(node)) queue.addAll(next(node));
    }
    return reached;
  }

  return reach(inputsOf)..addAll(reach(readersOf));
}
