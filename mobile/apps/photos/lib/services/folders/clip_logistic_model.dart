import "dart:isolate";
import "dart:math" as math;

double sigmoid(double x) => 1 / (1 + math.exp(-x));

List<double> normalizedVector(List<double> v) {
  var norm = 0.0;
  for (final x in v) {
    norm += x * x;
  }
  norm = math.sqrt(norm);
  if (norm == 0) return List.of(v);
  return [for (final x in v) x / norm];
}

double dot(List<double> a, List<double> b) {
  var s = 0.0;
  for (var i = 0; i < a.length; i++) {
    s += a[i] * b[i];
  }
  return s;
}

/// p = σ(w·(10·x) + c·base + b), trained with L2-regularized gradient
/// descent on the user's answers. [embeddingWeights] are stored so that the
/// dot product with an embedding can be computed by the Rust CLIP scan.
class ClipLogisticModel {
  static const featureScale = 10.0;

  final List<double> embeddingWeights;
  final double baseWeight;
  final double bias;
  int sampleCount;

  ClipLogisticModel(
    this.embeddingWeights,
    this.baseWeight,
    this.bias,
    this.sampleCount,
  );

  /// [scaledDot] is `10 · (w·x)`.
  double predict(double scaledDot, double base) =>
      sigmoid(scaledDot + baseWeight * base + bias);

  /// Builds one training row from a normalized embedding and its base score.
  static List<double> features(List<double> x, double base) => [
    for (final v in x) v * featureScale,
    base,
  ];

  /// Trains off the UI isolate.
  static Future<ClipLogisticModel> trainInBackground(
    List<List<double>> xs,
    List<double> ys,
  ) => Isolate.run(() => train(xs, ys));

  /// Minimises the class-balanced logistic loss plus `λ/2·|w|²`.
  ///
  /// The problem is strongly convex, features are centred and the step is
  /// 1/L, so this converges to the one optimum. That matters: a fixed large
  /// step oscillates, and then each retraining flips the scores of the whole
  /// gallery. Balancing keeps the 0.5 threshold meaningful however lopsided
  /// the answers are.
  static ClipLogisticModel train(
    List<List<double>> xs,
    List<double> ys, {
    int iterations = 400,
    double lambda = 0.05,
  }) {
    final dims = xs.first.length;
    final n = xs.length;
    final positives = ys.where((y) => y > 0.5).length;
    final negatives = n - positives;
    final sampleWeights = [
      for (final y in ys) 0.5 / math.max(1, y > 0.5 ? positives : negatives),
    ];

    final mean = List<double>.filled(dims, 0);
    for (var i = 0; i < n; i++) {
      for (var d = 0; d < dims; d++) {
        mean[d] += sampleWeights[i] * xs[i][d];
      }
    }
    final centred = [
      for (final x in xs) [for (var d = 0; d < dims; d++) x[d] - mean[d]],
    ];

    // Upper bound of the loss curvature: ¼·E|x|² (+1 for the bias).
    var meanSquare = 0.0;
    for (var i = 0; i < n; i++) {
      meanSquare += sampleWeights[i] * dot(centred[i], centred[i]);
    }
    final step = 1 / (0.25 * (meanSquare + 1) + lambda);

    // Nesterov's accelerated gradient; the last entry is the bias.
    var w = List<double>.filled(dims + 1, 0);
    var look = List.of(w);
    var t = 1.0;
    for (var it = 0; it < iterations; it++) {
      final grad = List<double>.filled(dims + 1, 0);
      for (var i = 0; i < n; i++) {
        final x = centred[i];
        var z = look[dims];
        for (var d = 0; d < dims; d++) {
          z += look[d] * x[d];
        }
        final err = sampleWeights[i] * (sigmoid(z) - ys[i]);
        for (var d = 0; d < dims; d++) {
          grad[d] += err * x[d];
        }
        grad[dims] += err;
      }
      final next = List<double>.filled(dims + 1, 0);
      for (var d = 0; d < dims; d++) {
        next[d] = look[d] - step * (grad[d] + lambda * look[d]);
      }
      next[dims] = look[dims] - step * grad[dims];
      final tNext = (1 + math.sqrt(1 + 4 * t * t)) / 2;
      final momentum = (t - 1) / tNext;
      look = [
        for (var d = 0; d <= dims; d++) next[d] + momentum * (next[d] - w[d]),
      ];
      w = next;
      t = tNext;
    }
    final weights = w.sublist(0, dims);
    return ClipLogisticModel(
      weights.sublist(0, dims - 1),
      weights[dims - 1],
      w[dims] - dot(weights, mean),
      n,
    );
  }

  Map<String, dynamic> toJson() => {
    "w": embeddingWeights,
    "c": baseWeight,
    "b": bias,
    "n": sampleCount,
  };

  static ClipLogisticModel fromJson(Map<String, dynamic> json) =>
      ClipLogisticModel(
        (json["w"] as List).map((e) => (e as num).toDouble()).toList(),
        (json["c"] as num).toDouble(),
        (json["b"] as num).toDouble(),
        json["n"] as int,
      );
}
