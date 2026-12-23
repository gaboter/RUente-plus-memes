import "dart:convert";
import "dart:math" as math;
import "dart:typed_data" show Float32List;

import "package:flutter_rust_bridge/flutter_rust_bridge.dart" show Int64List;
import "package:logging/logging.dart";
import "package:photos/db/ml/db.dart";
import "package:photos/db/offline_files_db.dart";
import "package:photos/models/file/file.dart";
import "package:photos/services/folders/clip_scoring.dart";
import "package:photos/services/folders/folder_style_service.dart";
import "package:photos/services/machine_learning/semantic_search/semantic_search_service.dart";
import "package:photos/services/memes/meme_move_service.dart";
import "package:photos/services/search_service.dart";
import "package:photos/src/rust/api/ml_db_api.dart" as rust;
import "package:shared_preferences/shared_preferences.dart";

class FolderCandidate {
  final EnteFile file;
  final double score;

  const FolderCandidate(this.file, this.score);
}

/// The folder has neither a prompt nor enough photos to learn from.
class FolderHasNothingToMatchException implements Exception {}

/// Finds photos that belong in a folder, from three signals on the CLIP
/// embeddings, all computed on the device:
///
/// * the folder's prompt ("кот, котёнок") compared with every photo;
/// * the photos already in the folder (clustered into a few centroids, the
///   match threshold calibrated on the folder's own photos);
/// * a logistic regression trained on the user's ticks in the preview,
///   blended in as answers accumulate (`a = n / (n + 40)`).
class FolderClassifierService {
  FolderClassifierService._();

  static final instance = FolderClassifierService._();

  final _logger = Logger("FolderClassifierService");

  static const defaultThreshold = 0.5;
  static const _promptCenter = 0.255;
  static const _promptSlope = 60.0;
  static const _exemplarSlope = 25.0;
  static const _blendPrior = 40.0;
  static const _minExemplars = 3;
  static const _maxExemplars = 1500;
  static const _maxPrompts = 6;

  MLDataDB get _mlDataDB => MLDataDB.localGalleryInstance;

  Future<SharedPreferences> get _prefs => SharedPreferences.getInstance();

  static String _k(String folder, String field) =>
      "folders.${folder.trim().toLowerCase()}.$field";

  Future<double> getThreshold(String folder) async =>
      (await _prefs).getDouble(_k(folder, "threshold")) ?? defaultThreshold;

  Future<void> setThreshold(String folder, double value) async =>
      (await _prefs).setDouble(_k(folder, "threshold"), value);

  Future<Map<String, bool>> _labels(String folder) async {
    final raw = (await _prefs).getString(_k(folder, "labels"));
    if (raw == null) return {};
    return (jsonDecode(raw) as Map<String, dynamic>).map(
      (key, value) => MapEntry(key, value as bool),
    );
  }

  Future<int> labelCount(String folder) async => (await _labels(folder)).length;

  Future<void> resetTraining(String folder) async {
    final prefs = await _prefs;
    await prefs.remove(_k(folder, "labels"));
    await prefs.remove(_k(folder, "model_v2"));
  }

  static List<String> splitPrompt(String prompt) => prompt
      .split(RegExp(r"[,;\n]"))
      .map((p) => p.trim())
      .where((p) => p.isNotEmpty)
      .take(_maxPrompts)
      .toList();

  /// Photos that look like they belong in [folder], best first. Photos
  /// already there and photos the user unticked before are left out.
  Future<List<FolderCandidate>> findCandidates(
    String folder, {
    double? threshold,
  }) async {
    final minScore = threshold ?? await getThreshold(folder);
    final signals = await _signals(folder);
    final labels = await _labels(folder);
    final model =
        await _loadModel(folder) ?? await _train(folder, labels, signals);

    final queries = <rust.ClipQuery>[
      for (final v in [...signals.prompts, ...signals.centroids])
        rust.ClipQuery(
          embedding: Float32List.fromList(v),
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
        (perFile[match.fileId.toInt()] ??= List.filled(
          queries.length,
          0,
        ))[queryIndex] = match.similarity;
      }
    }

    final p = signals.prompts.length;
    final c = signals.centroids.length;
    final blend = model == null
        ? 0.0
        : model.sampleCount / (model.sampleCount + _blendPrior);
    final scores = <int, double>{};
    perFile.forEach((fileId, sims) {
      final base = signals.baseScore(
        sims.sublist(0, p),
        sims.sublist(p, p + c),
      );
      var score = base;
      if (model != null) {
        final personal = model.predict(
          sims[p + c] * ClipLogisticModel.featureScale,
          base,
        );
        score = (1 - blend) * base + blend * personal;
      }
      if (score >= minScore) scores[fileId] = score;
    });
    if (scores.isEmpty) return [];

    final localIds = await OfflineFilesDB.instance.getLocalIdsForIntIds(
      scores.keys,
    );
    final files = await SearchService.instance.getAllFilesForSearch();
    final byLocalId = <String, EnteFile>{
      for (final file in files)
        if (file.localID != null) file.localID!: file,
    };
    final moved = await MemeMoveService.instance.movedIds();
    final candidates = <FolderCandidate>[];
    scores.forEach((intId, score) {
      final localId = localIds[intId];
      if (localId == null) return;
      // Unticked before, or moved in before: never offer again. A ticked
      // photo that Android did not move is still offered.
      final label = labels[localId];
      if (label == false || (label == true && moved.contains(localId))) return;
      if (signals.members.contains(localId)) return;
      final file = byLocalId[localId];
      if (file == null) return;
      if (file.deviceFolder?.toLowerCase() == folder.toLowerCase()) return;
      candidates.add(FolderCandidate(file, score));
    });
    candidates.sort((a, b) => b.score.compareTo(a.score));
    _logger.info("Found ${candidates.length} candidates for $folder");
    return candidates;
  }

  /// Stores ticked / unticked answers for the album's classifier.
  Future<void> recordFeedback(
    String folder, {
    Iterable<EnteFile> yes = const [],
    Iterable<EnteFile> no = const [],
  }) async {
    final mover = MemeMoveService.instance;
    final labels = await _labels(folder);
    for (final f in yes) {
      if (f.localID != null) labels[mover.currentId(f.localID!)] = true;
    }
    for (final f in no) {
      if (f.localID != null) labels[mover.currentId(f.localID!)] = false;
    }
    final prefs = await _prefs;
    await prefs.setString(_k(folder, "labels"), jsonEncode(labels));
    // Trained again the next time the album collects.
    await prefs.remove(_k(folder, "model_v2"));
  }

  /// After an indexing pass: looks for new matches in folders with
  /// "collect automatically" on, at most every 6 hours per folder.
  Future<void> runAutoCollect({
    required Future<void> Function(String folder, int count) notify,
  }) async {
    final styles = await FolderStyleService.instance.allStyles();
    final prefs = await _prefs;
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final entry in styles.entries) {
      if (!entry.value.aiEnabled || !entry.value.autoCollect) continue;
      final folder = entry.key;
      final last = prefs.getInt(_k(folder, "last_auto")) ?? 0;
      if (now - last < const Duration(hours: 6).inMilliseconds) continue;
      await prefs.setInt(_k(folder, "last_auto"), now);
      try {
        final candidates = await findCandidates(folder);
        final ids = {for (final c in candidates) c.file.localID!};
        final notified = (prefs.getStringList(_k(folder, "notified")) ?? [])
            .toSet();
        if (ids.difference(notified).isEmpty) continue;
        await prefs.setStringList(_k(folder, "notified"), ids.toList());
        await notify(folder, candidates.length);
      } on FolderHasNothingToMatchException {
        continue;
      } catch (e, s) {
        _logger.warning("Automatic collecting for $folder failed", e, s);
      }
    }
  }

  Future<ClipLogisticModel?> _loadModel(String folder) async {
    final raw = (await _prefs).getString(_k(folder, "model_v2"));
    if (raw == null) return null;
    return ClipLogisticModel.fromJson(jsonDecode(raw) as Map<String, dynamic>);
  }

  Future<ClipLogisticModel?> _train(
    String folder,
    Map<String, bool> labels,
    _FolderSignals signals,
  ) async {
    if (!labels.containsValue(true) || !labels.containsValue(false)) {
      return null;
    }
    final intIds = await OfflineFilesDB.instance.getLocalIntIdsForLocalIds(
      labels.keys,
    );
    if (intIds.isEmpty) return null;
    final store = await _mlDataDB.store;
    final embeddings = await store.getClipEmbeddings(
      fileIds: Int64List.fromList(intIds.values.toList()),
    );
    final intToLocal = {for (final e in intIds.entries) e.value: e.key};
    final xs = <List<double>>[];
    final ys = <double>[];
    for (final embedding in embeddings) {
      final localId = intToLocal[embedding.fileId.toInt()];
      final label = localId != null ? labels[localId] : null;
      if (label == null) continue;
      // Photos the model could not read have an empty embedding.
      if (embedding.embedding.isEmpty) continue;
      final x = normalizedVector(embedding.embedding);
      xs.add(ClipLogisticModel.features(x, signals.baseScoreOf(x)));
      ys.add(label ? 1.0 : 0.0);
    }
    if (!ys.contains(1.0) || !ys.contains(0.0)) return null;
    final model = await ClipLogisticModel.trainInBackground(xs, ys);
    await (await _prefs).setString(
      _k(folder, "model_v2"),
      jsonEncode(model.toJson()),
    );
    _logger.info("Trained $folder classifier on ${ys.length} answers");
    return model;
  }

  Future<_FolderSignals> _signals(String folder) async {
    final style = await FolderStyleService.instance.getStyle(folder);
    final search = SemanticSearchService.instance;
    final prompts = <List<double>>[
      for (final p in splitPrompt(style.prompt))
        normalizedVector(await search.embedText(p)),
    ];

    final members = await localIdsInDeviceFolder(folder);
    var centroids = <List<double>>[];
    var exemplarThreshold = 1.0;
    if (members.length >= _minExemplars) {
      final intIds = await OfflineFilesDB.instance.getLocalIntIdsForLocalIds(
        members,
      );
      final ids = intIds.values.toList()..shuffle(math.Random(7));
      final store = await _mlDataDB.store;
      final embeddings = await store.getClipEmbeddings(
        fileIds: Int64List.fromList(ids.take(_maxExemplars).toList()),
      );
      final vectors = [
        for (final e in embeddings)
          if (e.embedding.isNotEmpty) normalizedVector(e.embedding),
      ];
      if (vectors.length >= _minExemplars) {
        centroids = _kMeans(
          vectors,
          math.min(6, math.max(1, vectors.length ~/ 15)),
        );
        // Calibrate on the folder's own photos: a photo that matches as well
        // as the weaker 20% of the folder counts as a match.
        final own = [
          for (final v in vectors.take(300))
            centroids.map((c) => dot(v, c)).reduce(math.max),
        ]..sort();
        exemplarThreshold = (own[(own.length * 0.2).floor()] - 0.02).clamp(
          0.55,
          0.92,
        );
      }
    }
    if (prompts.isEmpty && centroids.isEmpty) {
      throw FolderHasNothingToMatchException();
    }
    return _FolderSignals(prompts, centroids, exemplarThreshold, members);
  }

  /// Spherical k-means (cosine), deterministic seeding by farthest point.
  static List<List<double>> _kMeans(List<List<double>> xs, int k) {
    final dims = xs.first.length;
    final centroids = <List<double>>[List.of(xs.first)];
    while (centroids.length < k) {
      var best = 0;
      var bestSim = double.infinity;
      for (var i = 0; i < xs.length; i++) {
        final s = centroids.map((c) => dot(xs[i], c)).reduce(math.max);
        if (s < bestSim) {
          bestSim = s;
          best = i;
        }
      }
      centroids.add(List.of(xs[best]));
    }
    for (var it = 0; it < 10; it++) {
      final sums = List.generate(k, (_) => List<double>.filled(dims, 0));
      for (final x in xs) {
        var best = 0;
        var bestSim = -2.0;
        for (var j = 0; j < k; j++) {
          final s = dot(x, centroids[j]);
          if (s > bestSim) {
            bestSim = s;
            best = j;
          }
        }
        for (var d = 0; d < dims; d++) {
          sums[best][d] += x[d];
        }
      }
      for (var j = 0; j < k; j++) {
        if (sums[j].every((v) => v == 0)) continue;
        centroids[j] = normalizedVector(sums[j]);
      }
    }
    return centroids;
  }
}

class _FolderSignals {
  final List<List<double>> prompts;
  final List<List<double>> centroids;
  final double exemplarThreshold;
  final Set<String> members;

  const _FolderSignals(
    this.prompts,
    this.centroids,
    this.exemplarThreshold,
    this.members,
  );

  double baseScore(List<double> promptSims, List<double> centroidSims) {
    var score = 0.0;
    if (promptSims.isNotEmpty) {
      final s = promptSims.reduce(math.max);
      score = sigmoid(
        (s - FolderClassifierService._promptCenter) *
            FolderClassifierService._promptSlope,
      );
    }
    if (centroidSims.isNotEmpty) {
      final s = centroidSims.reduce(math.max);
      score = math.max(
        score,
        sigmoid(
          (s - exemplarThreshold) * FolderClassifierService._exemplarSlope,
        ),
      );
    }
    return score;
  }

  double baseScoreOf(List<double> x) => baseScore(
    [for (final p in prompts) dot(x, p)],
    [for (final c in centroids) dot(x, c)],
  );
}
