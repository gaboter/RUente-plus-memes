import "dart:async";

import "package:flutter/foundation.dart";
import "package:logging/logging.dart";
import "package:path/path.dart" as p;
import "package:path_provider/path_provider.dart";
import "package:photos/core/network/offline_guard.dart";
import "package:photos/service_locator.dart"
    show flagService, localSettings;
import "package:photos/services/machine_learning/ml_exceptions.dart";
import "package:photos/src/rust/api/ml_indexing_api.dart" as rust_ml;
import "package:synchronized/synchronized.dart";

/// Approximate total size of the models fetched by "Download models".
const kModelDownloadSizeLabel = "250 MB";

class MLModelDownloadService {
  final _logger = Logger("MLModelDownloadService");

  final _downloadModelLock = Lock();
  final _progressController = StreamController<(String, int, int)>.broadcast();

  Stream<(String, int, int)> get progressStream => _progressController.stream;

  Future<String> getAssetsDirectory() async =>
      p.join((await getApplicationSupportDirectory()).path, "assets");

  final _activeModelDownloadTriggers = <bool>{};

  bool _areIndexingModelsDownloaded = false;
  bool _areNonIndexingModelsDownloaded = false;

  /// Models are only downloaded after the user taps "Download models".
  bool _userRequestedDownload = false;

  final isDownloading = ValueNotifier<bool>(false);

  MLModelDownloadService._privateConstructor();
  static final instance = MLModelDownloadService._privateConstructor();
  factory MLModelDownloadService() => instance;

  bool areModelsDownloaded({required bool onlyIndexingModels}) {
    return _areIndexingModelsDownloaded &&
        (onlyIndexingModels || _areNonIndexingModelsDownloaded);
  }

  Future<rust_ml.MlModelReadiness> _readModelReadinessFromDisk() async {
    return rust_ml.mlModelReadiness(
      assetsDir: await getAssetsDirectory(),
      runPets: _shouldDownloadPetModels,
    );
  }

  Future<void> syncDownloadStateFromDisk() async {
    final readiness = await _readModelReadinessFromDisk();
    _areIndexingModelsDownloaded = readiness.indexing;
    _areNonIndexingModelsDownloaded = readiness.clipText;
  }

  void invalidateModelDownloadCache({bool includeNonIndexingModels = false}) {
    _areIndexingModelsDownloaded = false;
    if (includeNonIndexingModels) {
      _areNonIndexingModelsDownloaded = false;
    }
  }

  void triggerModelsDownload({required bool onlyIndexingModels}) {
    if (areModelsDownloaded(onlyIndexingModels: onlyIndexingModels) ||
        _activeModelDownloadTriggers.contains(onlyIndexingModels)) {
      return;
    }
    _activeModelDownloadTriggers.add(onlyIndexingModels);
    ensureModelsDownloaded(onlyIndexingModels: onlyIndexingModels)
        .whenComplete(
          () => _activeModelDownloadTriggers.remove(onlyIndexingModels),
        )
        .ignore();
  }

  Future<void> ensureModelsDownloaded({
    required bool onlyIndexingModels,
  }) async {
    if (onlyIndexingModels) {
      final readiness = await _readModelReadinessFromDisk();
      if (readiness.indexing) {
        _areIndexingModelsDownloaded = true;
        return;
      }
    }
    return _downloadModelLock.synchronized(() async {
      await syncDownloadStateFromDisk();
      if (areModelsDownloaded(onlyIndexingModels: onlyIndexingModels)) {
        return;
      }
      if (!_userRequestedDownload) {
        _logger.info(
          "ML models are missing; waiting for the user to download them",
        );
        throw const ModelsNotDownloadedException();
      }

      final downloadIndexing = !_areIndexingModelsDownloaded;
      final downloadText =
          !onlyIndexingModels && !_areNonIndexingModelsDownloaded;
      if (!downloadIndexing && !downloadText) return;

      _logger.info(
        onlyIndexingModels
            ? "Downloading indexing ML models"
            : "Downloading all ML models",
      );
      try {
        await for (final update in rust_ml.preloadMlModels(
          assetsDir: await getAssetsDirectory(),
          indexing: downloadIndexing,
          clipText: downloadText,
          runPets: _shouldDownloadPetModels,
        )) {
          switch (update) {
            case rust_ml.ModelDownloadEvent_Progress():
              _progressController.add((
                update.model,
                update.downloadedBytes.toInt(),
                update.totalBytes?.toInt() ?? 0,
              ));
            case rust_ml.ModelDownloadEvent_Failed():
              final error = update.error;
              if (error is rust_ml.RustMlError_ModelDownloadNetwork) {
                throw ModelDownloadNetworkException(error.message);
              }
              throw error;
          }
        }
      } catch (e, s) {
        _logger.warning("ML model download failed", e, s);
        rethrow;
      }
      if (!_areIndexingModelsDownloaded) {
        _areIndexingModelsDownloaded = true;
      }
      if (!onlyIndexingModels) {
        _areNonIndexingModelsDownloaded = true;
      }
      _logger.info(
        onlyIndexingModels
            ? "Downloaded indexing ML models"
            : "Downloaded all ML models",
      );
    });
  }

  /// Downloads every model needed for indexing and search. This is the only
  /// path that may use the network, and only on the user's request.
  Future<void> downloadModelsByUser() async {
    if (isDownloading.value) return;
    isDownloading.value = true;
    _userRequestedDownload = true;
    try {
      await NetworkPolicy.runModelDownload(
        () => ensureModelsDownloaded(onlyIndexingModels: false),
      );
    } finally {
      _userRequestedDownload = false;
      isDownloading.value = false;
    }
  }

  bool get _shouldDownloadPetModels {
    return flagService.petEnabled && localSettings.petRecognitionEnabled;
  }

}
