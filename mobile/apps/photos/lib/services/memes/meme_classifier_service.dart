import "dart:convert";
import "dart:math" as math;
import "dart:typed_data" show Float32List;

import "package:flutter_rust_bridge/flutter_rust_bridge.dart" show Int64List;

import "package:logging/logging.dart";
import "package:photos/db/ml/db.dart";
import "package:photos/db/offline_files_db.dart";
import "package:photos/models/file/file.dart";
import "package:photos/models/file/file_type.dart";
import "package:photos/services/machine_learning/semantic_search/semantic_search_service.dart";
import "package:photos/services/search_service.dart";
import "package:photos/src/rust/api/ml_db_api.dart" as rust;
import "package:shared_preferences/shared_preferences.dart";

/// Name of the device folder memes are moved into (`Pictures/Memes`).
const kMemesFolderName = "Memes";

class MemeCandidate {
  final EnteFile file;
  final double score;

  const MemeCandidate(this.file, this.score);
}

/// Scores photos as memes from their CLIP embeddings.
///
/// The score blends a zero-shot classifier (meme vs. non-meme prompts in
/// Russian and English) with a logistic regression trained on the user's own
/// "meme" / "not a meme" answers. The regression weight grows with the number
/// of answers: `a = n / (n + 40)`. Everything stays on the device.
class MemeClassifierService {
  MemeClassifierService._();

  static final instance = MemeClassifierService._();

  final _logger = Logger("MemeClassifierService");

  static const positivePrompts = [
    "мем",
    "смешной мем с надписью",
    "интернет-мем",
    "картинка с подписью для смеха",
    "a meme",
    "a funny meme with caption text",
    "an internet meme image macro",
    "a comic strip meme",
  ];

  static const negativePrompts = [
    "фотография",
    "обычное фото с камеры телефона",
    "скриншот переписки в мессенджере",
    "скриншот приложения",
    "документ",
    "a photo taken with a phone camera",
    "a screenshot of a chat conversation",
    "a screenshot of an app or website",
    "a selfie",
    "a photo of an object",
  ];

  static const defaultThreshold = 0.5;
  static const _logitScale = 100.0;
  static const _featureScale = 10.0;
  static const _blendPrior = 40.0;

  static const _kThreshold = "memes.threshold";
  static const _kAutoAfterIndexing = "memes.auto_after_indexing";
  static const _kLabels = "memes.labels";
  static const _kModel = "memes.model";
  static const _kLastAutoRun = "memes.last_auto_run";
  static const _kNotifiedIds = "memes.notified_ids";

  MLDataDB get _mlDataDB => MLDataDB.localGalleryInstance;

  Future<SharedPreferences> get _prefs => SharedPreferences.getInstance();

  Future<double> getThreshold() async =>
      (await _prefs).getDouble(_kThreshold) ?? defaultThreshold;

  Future<void> setThreshold(double value) async =>
      (await _prefs).setDouble(_kThreshold, value);

  Future<bool> isAutoAfterIndexingEnabled() async =>
      (await _prefs).getBool(_kAutoAfterIndexing) ?? false;

  Future<void> setAutoAfterIndexing(bool enabled) async =>
      (await _prefs).setBool(_kAutoAfterIndexing, enabled);

  /// User answers: local asset id -> true (meme) / false (not a meme).
  Future<Map<String, bool>> getLabels() async {
    final raw = (await _prefs).getString(_kLabels);
    if (raw == null) return {};
    return (jsonDecode(raw) as Map<String, dynamic>).map(
      (key, value) => MapEntry(key, value as bool),
    );
  }

  Future<int> labelCount() async => (await getLabels()).length;

  Future<void> _saveLabels(Map<String, bool> labels) async =>
      (await _prefs).setString(_kLabels, jsonEncode(labels));

  Future<_LogisticModel?> _loadModel() async {
    final raw = (await _prefs).getString(_kModel);
    if (raw == null) return null;
    return _LogisticModel.fromJson(jsonDecode(raw) as Map<String, dynamic>);
  }

  /// Returns photos that look like memes, best first, excluding photos that
  /// are already in the memes folder and photos the user marked as not memes.
  Future<List<MemeCandidate>> findMemes({double? threshold}) async {
    final minScore = threshold ?? await getThreshold();
    final scores = await _scoreAllFiles();
    if (scores.isEmpty) return [];
    final labels = await getLabels();

    final localIds = await OfflineFilesDB.instance.getLocalIdsForIntIds(
      scores.keys,
    );
    final files = await SearchService.instance.getAllFilesForSearch();
    final localIdToFile = <String, EnteFile>{
      for (final file in files)
        if (file.localID != null) file.localID!: file,
    };

    final candidates = <MemeCandidate>[];
    scores.forEach((intId, score) {
      if (score < minScore) return;
      final localId = localIds[intId];
      if (localId == null || labels[localId] == false) return;
      final file = localIdToFile[localId];
      if (file == null || file.fileType != FileType.image) return;
      if (file.deviceFolder == kMemesFolderName) return;
      candidates.add(MemeCandidate(file, score));
    });
    candidates.sort((a, b) => b.score.compareTo(a.score));
    _logger.info("Found ${candidates.length} meme candidates");
    return candidates;
  }

  /// Stores the user's answers and retrains the personal classifier.
  Future<void> recordFeedback({
    Iterable<EnteFile> memes = const [],
    Iterable<EnteFile> notMemes = const [],
  }) async {
    final labels = await getLabels();
    for (final file in memes) {
      if (file.localID != null) labels[file.localID!] = true;
    }
    for (final file in notMemes) {
      if (file.localID != null) labels[file.localID!] = false;
    }
    await _saveLabels(labels);
    await retrain();
  }

  /// Adds answers keyed by MediaStore id (from the notification shade).
  Future<void> addLabels(Map<String, bool> answers) async {
    if (answers.isEmpty) return;
    final labels = await getLabels()..addAll(answers);
    await _saveLabels(labels);
    try {
      await retrain();
    } catch (e, s) {
      _logger.warning("Retraining after imported answers failed", e, s);
    }
  }

  /// Forgets all answers and the personal classifier.
  Future<void> resetTraining() async {
    final prefs = await _prefs;
    await prefs.remove(_kLabels);
    await prefs.remove(_kModel);
  }

  /// Trains the logistic regression on the stored answers (needs at least
  /// one meme and one non-meme).
  Future<void> retrain() async {
    final labels = await getLabels();
    final intIds = await OfflineFilesDB.instance.getLocalIntIdsForLocalIds(
      labels.keys,
    );
    if (intIds.isEmpty) return;
    final store = await _mlDataDB.store;
    final embeddings = await store.getClipEmbeddings(
      fileIds: Int64List.fromList(intIds.values.toList()),
    );
    final intToLocal = {for (final e in intIds.entries) e.value: e.key};
    final prompts = await _promptEmbeddings();

    final xs = <List<double>>[];
    final ys = <double>[];
    for (final embedding in embeddings) {
      final localId = intToLocal[embedding.fileId.toInt()];
      final label = localId != null ? labels[localId] : null;
      if (label == null) continue;
      final x = _normalized(embedding.embedding);
      xs.add([
        for (final v in x) v * _featureScale,
        _zeroShot(x, prompts),
      ]);
      ys.add(label ? 1.0 : 0.0);
    }
    if (!ys.contains(1.0) || !ys.contains(0.0)) {
      _logger.info("Not enough answers to train yet (${ys.length})");
      return;
    }
    final model = _LogisticModel.train(xs, ys)..sampleCount = ys.length;
    await (await _prefs).setString(_kModel, jsonEncode(model.toJson()));
    _logger.info("Trained meme classifier on ${ys.length} answers");
  }

  /// Runs after an indexing pass when the user enabled automatic detection.
  /// At most every 6 hours; notifies only when there are new candidates.
  Future<void> runAutoDetection({
    required Future<void> Function(int count) notify,
  }) async {
    if (!await isAutoAfterIndexingEnabled()) return;
    final prefs = await _prefs;
    final now = DateTime.now().millisecondsSinceEpoch;
    final lastRun = prefs.getInt(_kLastAutoRun) ?? 0;
    if (now - lastRun < const Duration(hours: 6).inMilliseconds) return;
    await prefs.setInt(_kLastAutoRun, now);
    try {
      final candidates = await findMemes();
      final ids = {for (final c in candidates) c.file.localID!};
      final notified = (prefs.getStringList(_kNotifiedIds) ?? []).toSet();
      final fresh = ids.difference(notified);
      if (fresh.isEmpty) return;
      await prefs.setStringList(_kNotifiedIds, ids.toList());
      await notify(candidates.length);
    } catch (e, s) {
      _logger.warning("Automatic meme detection failed", e, s);
    }
  }

  Future<Map<int, double>> _scoreAllFiles() async {
    final prompts = await _promptEmbeddings();
    final model = await _loadModel();
    final queries = <rust.ClipQuery>[
      for (final p in [...prompts.positive, ...prompts.negative])
        rust.ClipQuery(
          embedding: Float32List.fromList(p),
          minimumSimilarity: -2,
        ),
      if (model != null)
        rust.ClipQuery(
          embedding: Float32List.fromList(model.embeddingWeights),
          minimumSimilarity: double.negativeInfinity,
        ),
    ];
    final store = await _mlDataDB.store;
    final results = await store.scanClipSimilarities(queries: queries);

    final perFile = <int, List<double>>{};
    for (final (queryIndex, matches) in results.indexed) {
      for (final match in matches) {
        (perFile[match.fileId.toInt()] ??= List.filled(queries.length, 0))[
            queryIndex] = match.similarity;
      }
    }
    final posCount = prompts.positive.length;
    final negCount = prompts.negative.length;
    final blend = model == null
        ? 0.0
        : model.sampleCount / (model.sampleCount + _blendPrior);
    return perFile.map((fileId, sims) {
      final zeroShot = _zeroShotFromSims(
        sims.sublist(0, posCount),
        sims.sublist(posCount, posCount + negCount),
      );
      if (model == null) return MapEntry(fileId, zeroShot);
      final personal = model.predict(
        sims[posCount + negCount] * _featureScale,
        zeroShot,
      );
      return MapEntry(fileId, (1 - blend) * zeroShot + blend * personal);
    });
  }

  Future<_PromptEmbeddings> _promptEmbeddings() async {
    final search = SemanticSearchService.instance;
    return _PromptEmbeddings(
      [for (final p in positivePrompts) await search.embedText(p)],
      [for (final p in negativePrompts) await search.embedText(p)],
    );
  }

  static double _zeroShot(List<double> x, _PromptEmbeddings prompts) =>
      _zeroShotFromSims(
        [for (final p in prompts.positive) _dot(x, p)],
        [for (final p in prompts.negative) _dot(x, p)],
      );

  static double _zeroShotFromSims(List<double> pos, List<double> neg) {
    final logit = _logSumExp(pos) - _logSumExp(neg);
    return _sigmoid(logit);
  }

  static double _logSumExp(List<double> sims) {
    final scaled = [for (final s in sims) s * _logitScale];
    final m = scaled.reduce(math.max);
    var sum = 0.0;
    for (final s in scaled) {
      sum += math.exp(s - m);
    }
    return m + math.log(sum);
  }

  static List<double> _normalized(List<double> v) {
    var norm = 0.0;
    for (final x in v) {
      norm += x * x;
    }
    norm = math.sqrt(norm);
    return [for (final x in v) x / norm];
  }

  static double _dot(List<double> a, List<double> b) {
    var s = 0.0;
    for (var i = 0; i < a.length; i++) {
      s += a[i] * b[i];
    }
    return s;
  }
}

double _sigmoid(double x) => 1 / (1 + math.exp(-x));

class _PromptEmbeddings {
  final List<List<double>> positive;
  final List<List<double>> negative;

  const _PromptEmbeddings(this.positive, this.negative);
}

/// p = σ(w·(10·x) + c·zeroShot + b), trained with L2-regularized gradient
/// descent. [embeddingWeights] are stored so that the dot product with an
/// embedding can be computed by the Rust CLIP scan.
class _LogisticModel {
  final List<double> embeddingWeights;
  final double zeroShotWeight;
  final double bias;
  int sampleCount;

  _LogisticModel(
    this.embeddingWeights,
    this.zeroShotWeight,
    this.bias,
    this.sampleCount,
  );

  double predict(double scaledDot, double zeroShot) =>
      _sigmoid(scaledDot + zeroShotWeight * zeroShot + bias);

  static _LogisticModel train(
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
        final err = _sigmoid(z) - ys[i];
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
    // The first dims-1 weights multiply 10·x: at prediction time the Rust
    // scan computes w·x, which is multiplied by 10 before [predict].
    return _LogisticModel(w.sublist(0, dims - 1), w[dims - 1], b, n);
  }

  Map<String, dynamic> toJson() => {
    "w": embeddingWeights,
    "c": zeroShotWeight,
    "b": bias,
    "n": sampleCount,
  };

  static _LogisticModel fromJson(Map<String, dynamic> json) => _LogisticModel(
    (json["w"] as List).map((e) => (e as num).toDouble()).toList(),
    (json["c"] as num).toDouble(),
    (json["b"] as num).toDouble(),
    json["n"] as int,
  );
}
