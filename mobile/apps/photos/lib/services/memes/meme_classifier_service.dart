import "dart:convert";
import "dart:math" as math;
import "dart:typed_data" show Float32List;

import "package:flutter_rust_bridge/flutter_rust_bridge.dart" show Int64List;
import "package:logging/logging.dart";
import "package:photos/db/ml/db.dart";
import "package:photos/db/offline_files_db.dart";
import "package:photos/models/file/file.dart";
import "package:photos/models/file/file_type.dart";
import "package:photos/services/folders/clip_scoring.dart";
import "package:photos/services/machine_learning/semantic_search/semantic_search_service.dart";
import "package:photos/services/memes/meme_move_service.dart";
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
/// Russian and English) with a logistic regression trained on the memes
/// album, the user's "not a meme" answers and a sample of camera photos. The
/// regression weight grows with the number n of "not a meme" answers:
/// `a = n / (n + 40)`, at most 0.7. Everything stays on the device.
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
  static const _blendPrior = 40.0;
  static const _maxPersonalWeight = 0.7;
  static const _maxAlbumExamples = 800;
  static const _maxCameraExamples = 400;

  static const _kThreshold = "memes.threshold";
  static const _kAutoAfterIndexing = "memes.auto_after_indexing";
  static const _kLabels = "memes.labels";
  static const _kModel = "memes.model_v2";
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

  Future<ClipLogisticModel?> _loadModel() async {
    final raw = (await _prefs).getString(_kModel);
    if (raw == null) return null;
    return ClipLogisticModel.fromJson(jsonDecode(raw) as Map<String, dynamic>);
  }

  /// Returns photos that look like memes, best first. Left out: photos in
  /// the memes album, photos the user marked as not memes, and memes that
  /// were moved before (the user may have put them elsewhere since). Memes
  /// the user confirmed but Android did not move are always offered again.
  Future<List<MemeCandidate>> findMemes({double? threshold}) async {
    final minScore = threshold ?? await getThreshold();
    final scores = await _scoreAllFiles();
    if (scores.isEmpty) return [];
    final labels = await getLabels();
    final moved = await MemeMoveService.instance.movedIds();

    final localIds = await OfflineFilesDB.instance.getLocalIdsForIntIds(
      scores.keys,
    );
    final files = await SearchService.instance.getAllFilesForSearch();
    final localIdToFile = <String, EnteFile>{
      for (final file in files)
        if (file.localID != null) file.localID!: file,
    };

    final inMemes = await localIdsInDeviceFolder(kMemesFolderName);

    var candidates = <MemeCandidate>[];
    scores.forEach((intId, score) {
      final localId = localIds[intId];
      if (localId == null || inMemes.contains(localId)) return;
      final label = labels[localId];
      if (label == false || (label == true && moved.contains(localId))) return;
      if (label == null && score < minScore) return;
      final file = localIdToFile[localId];
      if (file == null || file.fileType != FileType.image) return;
      candidates.add(MemeCandidate(file, label == true ? 1 : score));
    });
    // The gallery database lags behind moves; MediaStore knows for sure.
    final stillElsewhere = await MemeMoveService.instance.idsOutside(
      kMemesFolderName,
      [for (final c in candidates) c.file.localID!],
    );
    candidates = candidates
        .where((c) => stillElsewhere.contains(c.file.localID))
        .toList();
    candidates.sort((a, b) => b.score.compareTo(a.score));
    _logger.info(
      "Found ${candidates.length} meme candidates among ${scores.length} "
      "indexed photos",
    );
    return candidates;
  }

  /// Stores the user's answers; the personal classifier is retrained on them
  /// the next time memes are collected.
  Future<void> recordFeedback({
    Iterable<EnteFile> memes = const [],
    Iterable<EnteFile> notMemes = const [],
  }) {
    final mover = MemeMoveService.instance;
    return addLabels({
      for (final file in memes)
        if (file.localID != null) mover.currentId(file.localID!): true,
      for (final file in notMemes)
        if (file.localID != null) mover.currentId(file.localID!): false,
    });
  }

  Future<void> replaceIds(Map<String, String> newIds) async {
    final labels = await getLabels();
    var changed = false;
    newIds.forEach((from, to) {
      final label = labels.remove(from);
      if (label == null) return;
      labels[to] = label;
      changed = true;
    });
    if (changed) await _saveLabels(labels);
  }

  /// Adds answers keyed by MediaStore id (from the notification shade).
  Future<void> addLabels(Map<String, bool> answers) async {
    if (answers.isEmpty) return;
    final labels = await getLabels()
      ..addAll(answers);
    await _saveLabels(labels);
    await (await _prefs).remove(_kModel);
  }

  /// Forgets all answers and the personal classifier.
  Future<void> resetTraining() async {
    final prefs = await _prefs;
    await prefs.remove(_kLabels);
    await prefs.remove(_kModel);
  }

  /// Trains the personal classifier. The same data always gives the same
  /// model, so repeated searches agree with each other.
  Future<ClipLogisticModel?> _trainModel(_PromptEmbeddings prompts) async {
    final labels = await getLabels();
    final album = await localIdsInDeviceFolder(kMemesFolderName);
    final camera = await localIdsInDeviceFolder("Camera");
    final examples = <String, bool>{
      for (final id in _sample(
        camera.where((id) => !album.contains(id)),
        _maxCameraExamples,
      ))
        id: false,
      for (final id in _sample(album, _maxAlbumExamples)) id: true,
      for (final entry in labels.entries)
        // The album is already sampled; an answer about a photo in it only
        // repeats that.
        if (!album.contains(entry.key)) entry.key: entry.value,
    };
    final intIds = await OfflineFilesDB.instance.getLocalIntIdsForLocalIds(
      examples.keys,
    );
    if (intIds.isEmpty) return null;
    final store = await _mlDataDB.store;
    final embeddings = await store.getClipEmbeddings(
      fileIds: Int64List.fromList(intIds.values.toList()),
    );
    final intToLocal = {for (final e in intIds.entries) e.value: e.key};

    final xs = <List<double>>[];
    final ys = <double>[];
    var rejected = 0;
    for (final embedding in embeddings) {
      final localId = intToLocal[embedding.fileId.toInt()];
      final label = localId != null ? examples[localId] : null;
      if (label == null) continue;
      // Photos the model could not read have an empty embedding.
      if (embedding.embedding.isEmpty) continue;
      final x = normalizedVector(embedding.embedding);
      xs.add(ClipLogisticModel.features(x, _zeroShot(x, prompts)));
      ys.add(label ? 1.0 : 0.0);
      if (labels[localId] == false) rejected++;
    }
    if (!ys.contains(1.0) || !ys.contains(0.0)) {
      _logger.info("Not enough examples to train yet (${ys.length})");
      return null;
    }
    final model = await ClipLogisticModel.trainInBackground(xs, ys);
    model.sampleCount = rejected;
    await (await _prefs).setString(_kModel, jsonEncode(model.toJson()));
    _logger.info(
      "Trained meme classifier on ${ys.length} photos, $rejected rejected",
    );
    return model;
  }

  /// Up to [count] of [ids], evenly spread over time (ids grow with time).
  static List<String> _sample(Iterable<String> ids, int count) {
    final sorted = ids.toList()
      ..sort((a, b) {
        final byLength = a.length.compareTo(b.length);
        return byLength != 0 ? byLength : a.compareTo(b);
      });
    if (sorted.length <= count) return sorted;
    return [for (var i = 0; i < count; i++) sorted[i * sorted.length ~/ count]];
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
    final model = await _loadModel() ?? await _trainModel(prompts);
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
        (perFile[match.fileId.toInt()] ??= List.filled(
          queries.length,
          0,
        ))[queryIndex] = match.similarity;
      }
    }
    final posCount = prompts.positive.length;
    final negCount = prompts.negative.length;
    final blend = model == null
        ? 0.0
        : math.min(
            _maxPersonalWeight,
            model.sampleCount / (model.sampleCount + _blendPrior),
          );
    return perFile.map((fileId, sims) {
      final zeroShot = _zeroShotFromSims(
        sims.sublist(0, posCount),
        sims.sublist(posCount, posCount + negCount),
      );
      if (model == null) return MapEntry(fileId, zeroShot);
      final personal = model.predict(
        sims[posCount + negCount] * ClipLogisticModel.featureScale,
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
        [for (final p in prompts.positive) dot(x, p)],
        [for (final p in prompts.negative) dot(x, p)],
      );

  static double _zeroShotFromSims(List<double> pos, List<double> neg) {
    final logit = _logSumExp(pos) - _logSumExp(neg);
    return sigmoid(logit);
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
}

class _PromptEmbeddings {
  final List<List<double>> positive;
  final List<List<double>> negative;

  const _PromptEmbeddings(this.positive, this.negative);
}
