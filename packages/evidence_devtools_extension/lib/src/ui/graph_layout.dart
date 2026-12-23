import 'dart:math';

/// Where the nodes of a directed graph go: sources on the left, and every rule
/// to the right of what it reads.
///
/// An edge to a distant layer gets a place in every layer between, so that it
/// does not run behind other nodes. Such places have negative numbers.
final class GraphLayout {
  GraphLayout._(this.layers, this._depths, this._bends);

  /// Places [nodes], where [inputsOf] tells what a node reads.
  factory GraphLayout.of(
    Iterable<int> nodes,
    Iterable<int> Function(int node) inputsOf,
  ) {
    final known = nodes.toSet();
    Iterable<int> inputs(int node) => inputsOf(node).where(known.contains);
    final depths = _measureDepths(known, inputs);
    final layers = [
      for (var i = 0; i <= depths.values.fold(-1, max); i++) <int>[],
    ];
    for (final node in known) {
      layers[depths[node]!].add(node);
    }
    final layout = GraphLayout._(layers, depths, {});
    layout._reduceCrossings(layout._bendLongEdges(inputs));
    return layout;
  }

  /// The places from left to right, each layer from top to bottom.
  final List<List<int>> layers;

  final Map<int, int> _depths;

  /// The place of the edges from an input in a layer.
  final Map<(int input, int layer), int> _bends;

  /// The places that the edge from [input] to [reader] passes, from the left.
  Iterable<int> bendsBetween(int input, int reader) => [
    for (var i = _depths[input]! + 1; i < _depths[reader]!; i++)
      _bends[(input, i)]!,
  ];

  static Map<int, int> _measureDepths(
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

    nodes.forEach(depthOf);
    return depths;
  }

  /// Adds the bends to [layers]. Returns what is to the left of every place.
  Map<int, List<int>> _bendLongEdges(
    Iterable<int> Function(int node) inputsOf,
  ) {
    final sources = <int, List<int>>{};
    for (final MapEntry(key: node, value: depth) in _depths.entries) {
      final nearest = sources[node] = [];
      for (final input in inputsOf(node)) {
        var previous = input;
        for (var i = _depths[input]! + 1; i < depth; i++) {
          // Edges from the same input share their way.
          previous = _bends.putIfAbsent((input, i), () {
            final bend = -_bends.length - 1;
            layers[i].add(bend);
            sources[bend] = [previous];
            return bend;
          });
        }
        nearest.add(previous);
      }
    }
    return sources;
  }

  /// Moves every place to the average height of its neighbors.
  void _reduceCrossings(Map<int, List<int>> sources) {
    final readers = <int, List<int>>{};
    for (final MapEntry(key: node, value: inputs) in sources.entries) {
      for (final input in inputs) {
        (readers[input] ??= []).add(node);
      }
    }
    for (var sweep = 0; sweep < 4; sweep++) {
      final heights = <int, double>{
        for (final layer in layers)
          for (final (index, node) in layer.indexed)
            node: (index + 0.5) / layer.length,
      };
      final neighbors = sweep.isEven ? sources : readers;
      for (final layer in layers) {
        final wanted = {
          for (final node in layer)
            node:
                _average(neighbors[node] ?? const [], heights) ??
                heights[node]!,
        };
        layer.sort((a, b) => wanted[a]!.compareTo(wanted[b]!));
      }
    }
  }

  static double? _average(List<int> nodes, Map<int, double> heights) {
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
