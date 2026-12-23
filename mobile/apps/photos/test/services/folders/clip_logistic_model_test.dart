import "dart:math" as math;

import "package:flutter_test/flutter_test.dart";
import "package:photos/services/folders/clip_logistic_model.dart";

/// CLIP-like data: every vector shares a large common direction, classes
/// overlap, as with the borderline pictures the user is asked about.
class _Data {
  final _random = math.Random(1);
  static const dims = 64;
  late final common = _gauss();
  late final shift = _gauss();

  List<double> _gauss() => normalizedVector([
    for (var i = 0; i < dims; i++)
      math.sqrt(-2 * math.log(1 - _random.nextDouble())) *
          math.cos(2 * math.pi * _random.nextDouble()),
  ]);

  List<double> sample(bool meme) {
    final noise = _gauss();
    return normalizedVector([
      for (var d = 0; d < dims; d++)
        common[d] + (meme ? 0.05 : -0.05) * shift[d] + 0.6 * noise[d],
    ]);
  }
}

double _score(ClipLogisticModel m, List<double> x) =>
    m.predict(dot(x, m.embeddingWeights) * ClipLogisticModel.featureScale, 0.5);

void main() {
  test("a few more answers barely change how many memes are found", () {
    final data = _Data();
    final gallery = [for (var i = 0; i < 1000; i++) data.sample(i < 300)];
    final xs = <List<double>>[];
    final ys = <double>[];
    void answer(bool meme) {
      xs.add(ClipLogisticModel.features(data.sample(meme), 0.5));
      ys.add(meme ? 1 : 0);
    }

    // Lopsided on purpose: most offered pictures are accepted.
    for (var i = 0; i < 120; i++) {
      answer(i % 6 != 0);
    }
    final counts = <int>[];
    for (var round = 0; round < 8; round++) {
      final model = ClipLogisticModel.train(xs, ys);
      counts.add(gallery.where((x) => _score(model, x) >= 0.5).length);
      for (var i = 0; i < 4; i++) {
        answer(i != 0);
      }
    }
    printOnFailure("$counts");
    for (var i = 1; i < counts.length; i++) {
      expect((counts[i] - counts[i - 1]).abs(), lessThan(50));
    }
  });
}
