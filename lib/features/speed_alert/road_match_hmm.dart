import 'dart:math' as math;

/// one road near the gps point, with how well it fits this point
class RoadCandidate {
  const RoadCandidate({
    required this.wayId,
    required this.fitScore,
    this.nodes = const {},
  });

  /// osm way id
  final int wayId;

  /// lower = better fit (metres from the road + heading penalty),
  /// same score the overpass service already uses
  final double fitScore;

  /// osm node ids of the road, roads sharing a node are connected
  final Set<int> nodes;
}

/// hmm map matching (hidden markov model), one gps point at a time.
///
/// hidden state = the road the bus is really on
///   emission   = how well the point fits each road (distance + heading)
///   transition = same road is most likely, a connected road is ok,
///                jumping to a road that isnt connected is very unlikely
/// so one bad gps point near the road beside the highway wont move the bus
/// off the highway, but a real exit through a slip road is followed.
class RoadMatchHmm {
  RoadMatchHmm({
    this.sigma = 10,
    this.stayProb = 1.0,
    this.connectedProb = 0.5,
    this.jumpProb = 0.02,
  });

  /// gps error in metres
  final double sigma;
  final double stayProb;
  final double connectedProb;
  final double jumpProb;

  Map<int, double> _prob = {};
  final Map<int, Set<int>> _nodes = {};

  /// start fresh (new trip)
  void reset() {
    _prob = {};
    _nodes.clear();
  }

  /// last matched road, null at the start
  int? get currentWayId => _prob.isEmpty
      ? null
      : _prob.entries.reduce((a, b) => a.value >= b.value ? a : b).key;

  /// picks the most likely road, returns its index in [candidates]
  int pick(List<RoadCandidate> candidates) {
    if (candidates.isEmpty) return -1;
    for (final c in candidates) {
      _nodes[c.wayId] = c.nodes;
    }

    final next = <int, double>{};
    for (final c in candidates) {
      final emission = math.exp(-0.5 * math.pow(c.fitScore / sigma, 2));
      var best = _prob.isEmpty ? 1.0 : 0.0;
      _prob.forEach((prevId, p) {
        final t = prevId == c.wayId
            ? stayProb
            : (_connected(prevId, c.wayId) ? connectedProb : jumpProb);
        best = math.max(best, p * t);
      });
      next[c.wayId] = math.max(next[c.wayId] ?? 0, emission * best);
    }

    final sum = next.values.fold(0.0, (a, b) => a + b);
    if (sum <= 0) {
      // nothing fits at all, start again from the closest road
      var bestIdx = 0;
      for (var i = 1; i < candidates.length; i++) {
        if (candidates[i].fitScore < candidates[bestIdx].fitScore) bestIdx = i;
      }
      _prob = {candidates[bestIdx].wayId: 1.0};
      return bestIdx;
    }
    _prob = next.map((k, v) => MapEntry(k, math.max(v / sum, 1e-9)));

    final bestId = currentWayId;
    return candidates.indexWhere((c) => c.wayId == bestId);
  }

  bool _connected(int a, int b) {
    final na = _nodes[a], nb = _nodes[b];
    if (na == null || nb == null) return false;
    return na.any(nb.contains);
  }
}