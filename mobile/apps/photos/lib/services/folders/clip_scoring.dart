import "dart:math" as math;

import "package:photos/db/device_files_db.dart";
import "package:photos/db/files_db.dart";

/// Shared helpers for the on-device CLIP classifiers (memes, smart folders).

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

/// Local asset ids of the files in every device folder called [name]
/// (case-insensitive). Read from the MediaStore bucket mapping, so it is
/// correct right after a move.
Future<Set<String>> localIdsInDeviceFolder(String name) async {
  final lower = name.toLowerCase();
  final collections = await FilesDB.instance.getDeviceCollections();
  final pathIds = {
    for (final c in collections)
      if (c.name.toLowerCase() == lower) c.id,
  };
  if (pathIds.isEmpty) return {};
  final map = await FilesDB.instance.getDevicePathIDToLocalIDMap();
  return {for (final id in pathIds) ...?map[id]};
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

  static ClipLogisticModel train(
    List<List<double>> xs,
    List<double> ys, {
    int iterations = 300,
    double learningRate = 0.5,
    double l2 = 1.0,
  }) {
    final dims = xs.first.length;
    final w = List<double>.filled(dims, 0);
    var b = 0.0;
    final n = xs.length;
    for (var it = 0; it < iterations; it++) {
      final grad = List<double>.filled(dims, 0);
      var gradB = 0.0;
      for (var i = 0; i < n; i++) {
        var z = b;
        final x = xs[i];
        for (var d = 0; d < dims; d++) {
          z += w[d] * x[d];
        }
        final err = sigmoid(z) - ys[i];
        for (var d = 0; d < dims; d++) {
          grad[d] += err * x[d];
        }
        gradB += err;
      }
      for (var d = 0; d < dims; d++) {
        w[d] -= learningRate * (grad[d] / n + l2 * w[d] / n);
      }
      b -= learningRate * gradB / n;
    }
    return ClipLogisticModel(w.sublist(0, dims - 1), w[dims - 1], b, n);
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
