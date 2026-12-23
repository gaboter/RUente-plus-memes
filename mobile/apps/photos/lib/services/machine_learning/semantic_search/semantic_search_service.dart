import "dart:async" show Timer, unawaited;

import "package:flutter/foundation.dart";
import "package:logging/logging.dart";
import "package:photos/core/cache/lru_map.dart";
import "package:photos/db/files_db.dart";
import "package:photos/db/ml/clip_vector_db.dart";
import "package:photos/db/ml/db.dart";
import "package:photos/db/offline_files_db.dart";
import "package:photos/models/file/file.dart";
import "package:photos/models/ml/ml_versions.dart";
import "package:photos/models/search/search_match.dart";
import "package:photos/service_locator.dart";
import "package:photos/services/collections_service.dart";
import "package:photos/services/machine_learning/ml_exceptions.dart";
import "package:photos/services/machine_learning/ml_model_download_service.dart";
import "package:photos/services/machine_learning/semantic_search/query_result.dart";
import "package:photos/services/machine_learning/semantic_search/search_alternatives.dart";
import "package:photos/services/machine_learning/webgpu_execution_policy.dart";
import "package:photos/services/search_service.dart";
import "package:photos/src/rust/api/ml_db_api.dart" as rust;
import "package:photos/src/rust/api/ml_indexing_api.dart" as rust_ml;
import "package:shared_preferences/shared_preferences.dart";
import "package:synchronized/synchronized.dart";

typedef ScoredFile = ({EnteFile file, double confidence});

class SemanticSearchService {
  static final _logger = Logger("SemanticSearchService");
  SemanticSearchService._privateConstructor();

  static final SemanticSearchService instance =
      SemanticSearchService._privateConstructor();

  final LRUMap<String, List<double>> _queryEmbeddingCache = LRUMap(20);
  List<List<double>>? _alternativeEmbeddings;

  MLDataDB get _mlDataDB =>
      isLocalGalleryMode ? MLDataDB.localGalleryInstance : MLDataDB.instance;
  ClipVectorDB get _vectorDB => isLocalGalleryMode
      ? ClipVectorDB.localGalleryInstance
      : ClipVectorDB.instance;

  bool _textModelIsLoaded = false;
  Future<void>? _textModelLoad;
  Future<void>? _textModelRelease;
  Timer? _textModelUnloadTimer;
  int _pendingTextEncodes = 0;
  final _textEncodeLock = Lock();
  static const _textModelIdleTimeout = Duration(minutes: 2);

  static const Duration _vectorDbMigrationDelay = Duration(seconds: 10);
  Future<void>? _prepareVectorDbFuture;

  Future<(String, List<ScoredFile>)>? _searchScreenRequest;
  String? _latestPendingQuery;

  Future<void> init() async {
    if (!hasGrantedMLConsent) return;

    unawaited(_prepareVectorDbForSearch());
  }

  Future<void> prepareForInteractiveSearch() async {
    if (!hasGrantedMLConsent) return;

    unawaited(_prepareVectorDbForSearch());
    await _loadTextModel();
    if (_textModelIsLoaded) await _alternatives();
  }

  bool isMagicSearchEnabledAndReady() {
    return hasGrantedMLConsent && _textModelIsLoaded;
  }

  Future<void> _prepareVectorDbForSearch() {
    _prepareVectorDbFuture ??= _prepareVectorDbForSearchInternal();
    return _prepareVectorDbFuture!;
  }

  Future<void> _prepareVectorDbForSearchInternal() async {
    try {
      if (!flagService.hasGrantedMLConsent) return;
      if (!await _vectorDB.isReady()) {
        await Future.delayed(_vectorDbMigrationDelay);
        if (!flagService.hasGrantedMLConsent) return;
        await _mlDataDB.checkMigrateFillClipVectorDB();
      }
      if (await _vectorDB.isReady()) {
        await _vectorDB.warmup();
      }
    } catch (e, s) {
      _logger.severe("Failed to prepare VectorDB for search", e, s);
    } finally {
      _prepareVectorDbFuture = null;
    }
  }

  // Use only for interactive search. Concurrent calls all resolve with the
  // latest query's results.
  Future<(String, List<ScoredFile>)> searchScreenQuery(String query) async {
    if (hasGrantedMLConsent) await _loadTextModel();
    if (!isMagicSearchEnabledAndReady()) {
      if (flagService.internalUser) {
        _logger.info(
          "ML global consent: $hasGrantedMLConsent, loaded: $_textModelIsLoaded ",
        );
      }
      return (query, <ScoredFile>[]);
    }
    if (_searchScreenRequest != null) {
      _latestPendingQuery = query;
      return _searchScreenRequest!;
    }
    _searchScreenRequest = _runSearchScreenQuery(query);
    return _searchScreenRequest!;
  }

  Future<(String, List<ScoredFile>)> _runSearchScreenQuery(String query) async {
    try {
      final result = await getMatchingFiles(query);
      if (_latestPendingQuery == null) {
        return (query, result);
      }
    } catch (_) {
      if (_latestPendingQuery == null) {
        rethrow;
      }
    } finally {
      _searchScreenRequest = null;
    }
    final newQuery = _latestPendingQuery!;
    _latestPendingQuery = null;
    return searchScreenQuery(newQuery);
  }

  static const _kClipIndexModelId = "clip_index_model_id";

  /// Deletes CLIP embeddings computed by a different model than [clipModelId]
  /// so that indexing recomputes them with the current one.
  Future<void> ensureIndexMatchesModel() async {
    final preferences = await SharedPreferences.getInstance();
    final storedModelId = preferences.getString(_kClipIndexModelId);
    if (storedModelId == clipModelId) return;
    _logger.info(
      "CLIP model changed ($storedModelId -> $clipModelId); "
      "dropping stored CLIP embeddings for re-indexing",
    );
    await clearIndexes();
    await magicCacheService.clearMagicCache();
    _queryEmbeddingCache.clear();
    _alternativeEmbeddings = null;
    await preferences.setString(_kClipIndexModelId, clipModelId);
  }

  Future<void> clearIndexes() async {
    await _mlDataDB.deleteClipIndexes();
    final preferences = await SharedPreferences.getInstance();
    await preferences.remove("sync_time_embeddings_v3");
    _logger.info("Indexes cleared");
  }

  Future<List<ScoredFile>> getMatchingFiles(String query) async {
    final embedding = meanEmbedding([
      for (final wording in searchWordings(query))
        await _getTextEmbedding(wording),
    ]);
    final startTime = DateTime.now();
    final leads = await (await _mlDataDB.store).scanClipLeads(
      query: Float32List.fromList(embedding),
      alternatives: [
        for (final rival in rivalsOf(embedding, await _alternatives()))
          Float32List.fromList(rival),
      ],
    );
    _logger.info(
      "Compared photos with a query in "
      "${DateTime.now().difference(startTime).inMilliseconds}ms",
    );
    final confidences = SearchMatch.confidences([
      for (final lead in leads) lead.similarity,
    ]);
    final minimum = localSettings.searchMinimumConfidence / 100;
    final queryResults = [
      for (final (index, lead) in leads.indexed)
        if (confidences[index] >= minimum)
          QueryResult(lead.fileId, confidences[index]),
    ];

    if (isLocalGalleryMode) {
      return _getLocalGalleryMatchingFiles(queryResults);
    }

    final filesMap = await FilesDB.instance.getFileIDToFileFromIDs(
      queryResults.map((e) => e.id).toList(),
    );

    final ignoredCollections = CollectionsService.instance
        .getHiddenCollectionIds();

    final deletedEntries = <int>[];
    final results = <ScoredFile>[];

    for (final result in queryResults) {
      final file = filesMap[result.id];
      if (file != null && !ignoredCollections.contains(file.collectionID)) {
        results.add((file: file, confidence: result.score));
      }

      if (file == null) {
        deletedEntries.add(result.id);
      }
    }

    _logger.info(results.length.toString() + " results");

    if (deletedEntries.isNotEmpty) {
      unawaited(_mlDataDB.deleteClipEmbeddings(deletedEntries));
    }

    return results;
  }

  Future<List<ScoredFile>> _getLocalGalleryMatchingFiles(
    List<QueryResult> queryResults,
  ) async {
    final localIdMap = await OfflineFilesDB.instance.getLocalIdsForIntIds(
      queryResults.map((e) => e.id),
    );
    final allFiles = await SearchService.instance.getAllFilesForSearch();
    final ignoredCollections = CollectionsService.instance
        .getHiddenCollectionIds();
    final localIdToFile = <String, EnteFile>{};
    for (final file in allFiles) {
      final localId = file.localID;
      if (localId != null) {
        localIdToFile[localId] = file;
      }
    }

    final results = <ScoredFile>[];
    final deletedEntries = <int>[];
    for (final result in queryResults) {
      final localId = localIdMap[result.id];
      final file = localId != null ? localIdToFile[localId] : null;
      if (file != null && !ignoredCollections.contains(file.collectionID)) {
        results.add((file: file, confidence: result.score));
      } else {
        deletedEntries.add(result.id);
      }
    }

    if (deletedEntries.isNotEmpty) {
      unawaited(_mlDataDB.deleteClipEmbeddings(deletedEntries));
    }

    return results;
  }

  Future<Map<String, List<int>>> getMatchingFileIDsForCommonQueries(
    Map<String, double> queryToScore,
  ) async {
    final queries = queryToScore.keys.toList(growable: false);
    final matches = await (await _mlDataDB.store).discoverMatches(
      queries: [
        for (final query in queries)
          rust.DiscoverQuery(
            query: query,
            minimumSimilarity: queryToScore[query]!,
          ),
      ],
    );
    return {
      for (final (index, query) in queries.indexed)
        query: matches[index].inner.toList(),
    };
  }

  Future<void> _loadTextModel() {
    if (_textModelIsLoaded) {
      _scheduleTextModelUnload();
      return Future.value();
    }
    _textModelUnloadTimer?.cancel();
    return _textModelLoad ??= _loadTextModelOnce().whenComplete(
      () => _textModelLoad = null,
    );
  }

  Future<void> _loadTextModelOnce() async {
    _logger.info("Initializing ClipText");
    try {
      await _textModelRelease;
      await _encodeText("warm up text encoder");
      _textModelIsLoaded = true;
      _scheduleTextModelUnload();
      _logger.info("Clip text model loaded");
    } catch (e, s) {
      _logger.severe("Clip text loading failed", e, s);
    }
  }

  void _scheduleTextModelUnload() {
    _textModelUnloadTimer?.cancel();
    _textModelUnloadTimer = _pendingTextEncodes == 0
        ? Timer(_textModelIdleTimeout, _unloadTextModel)
        : null;
  }

  void _unloadTextModel() {
    _textModelUnloadTimer = null;
    if (!_textModelIsLoaded) return;
    _textModelIsLoaded = false;
    _textModelRelease = _releaseTextModel().whenComplete(
      () => _textModelRelease = null,
    );
  }

  Future<void> _releaseTextModel() async {
    try {
      await rust_ml.releaseClipTextModel();
      _logger.info("Released clip text model");
    } catch (e, s) {
      _logger.warning("Could not release clip text model", e, s);
    }
  }

  /// Embeds [text] with the CLIP text model (L2-normalized, cached).
  /// Throws [ModelsNotDownloadedException] when the models are missing.
  Future<List<double>> embedText(String text) => _getTextEmbedding(text);

  Future<List<List<double>>> _alternatives() async => _alternativeEmbeddings ??=
      [for (final text in kSearchAlternatives) await _encodeText(text)];

  Future<List<double>> _getTextEmbedding(String query) async {
    _logger.info("Searching for ${kDebugMode ? query : ''}");
    final cachedResult = _queryEmbeddingCache.get(query);
    if (cachedResult != null) {
      return cachedResult;
    }
    _pendingTextEncodes++;
    _textModelUnloadTimer?.cancel();
    try {
      final textEmbedding = await _encodeText(query);
      _textModelIsLoaded = true;
      _queryEmbeddingCache.put(query, textEmbedding);
      return textEmbedding;
    } finally {
      _pendingTextEncodes--;
      if (_textModelIsLoaded) _scheduleTextModelUnload();
    }
  }

  Future<List<double>> _encodeText(String text) async {
    try {
      final assetsDir = await MLModelDownloadService.instance
          .getAssetsDirectory();
      final hasModel = await rust_ml.isClipTextDownloaded(
        assetsDir: assetsDir,
        includeVocab: false,
      );
      if (!hasModel) {
        // Never let Rust fetch the text model lazily: downloads happen only
        // from the "Download models" button.
        throw const ModelsNotDownloadedException();
      }
      final enableWebGpu = await webGpuExecutionPolicy.isEligible();
      return await _textEncodeLock.synchronized(
        () => _runClipText(text, assetsDir, enableWebGpu),
      );
    } on ModelsNotDownloadedException {
      _logger.info("Could not run clip text: models are not downloaded");
      rethrow;
    } on RustCorruptModelException catch (e) {
      _logger.severe("Rust ML reported a corrupt model at ${e.modelPath}");
      rethrow;
    } catch (e, s) {
      _logger.severe("Could not run clip text", e, s);
      rethrow;
    }
  }

  Future<List<double>> _runClipText(
    String text,
    String assetsDir,
    bool enableWebGpu,
  ) async {
    await rust_ml.setMlExecutionConfig(enableWebgpu: enableWebGpu);
    try {
      final result = await rust_ml.runClipTextRust(
        req: rust_ml.RunClipTextRequest(text: text, assetsDir: assetsDir),
      );
      return List<double>.from(result.embedding, growable: false);
    } on rust_ml.RustMlError_CorruptModel catch (e) {
      throw RustCorruptModelException(e.message);
    } on rust_ml.RustMlError_ModelDownloadNetwork catch (e) {
      throw ModelDownloadNetworkException(e.message);
    }
  }
}
