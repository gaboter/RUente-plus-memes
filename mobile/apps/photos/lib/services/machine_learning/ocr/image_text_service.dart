import "dart:isolate";

import "package:collection/collection.dart";
import "package:logging/logging.dart";
import "package:photos/db/offline_files_db.dart";
import "package:photos/models/file/file.dart";
import "package:photos/models/file/file_type.dart";
import "package:photos/models/search/search_match.dart";
import "package:photos/services/machine_learning/ml_run_control.dart";
import "package:photos/services/machine_learning/ocr/image_text_search.dart";
import "package:photos/services/machine_learning/ocr/ocr_models.dart";
import "package:photos/services/machine_learning/ocr_service.dart";
import "package:photos/services/memes/meme_classifier_service.dart";
import "package:photos/services/search_service.dart";

/// Reads the text on pictures once, in the background, and finds pictures by
/// it. The text is kept in the app's own database on the device.
class ImageTextService {
  ImageTextService._();

  static final instance = ImageTextService._();

  static final _logger = Logger("ImageTextService");

  /// One run is short, so that new pictures do not wait for a long queue of
  /// old ones.
  static const _maxRunTime = Duration(minutes: 5);
  static const _maxFailuresInRow = 5;

  Map<int, String>? _foldedTexts;

  Future<Map<int, String>> _loadTexts() async {
    final loaded = _foldedTexts;
    if (loaded != null) return loaded;
    final texts = await OfflineFilesDB.instance.getImageTexts();
    final folded = await Isolate.run(
      () => texts.map((id, text) => MapEntry(id, foldImageText(text))),
    );
    return _foldedTexts ??= folded;
  }

  Future<Map<int, EnteFile>> _pictures() async {
    final files = [
      for (final file in await SearchService.instance.getAllFilesForSearch())
        if ((file.localID ?? "").isNotEmpty &&
            (file.fileType == FileType.image ||
                file.fileType == FileType.livePhoto))
          file,
    ];
    final ids = await OfflineFilesDB.instance.ensureLocalIntIds(
      files.map((f) => f.localID!),
    );
    return {
      for (final file in files)
        if (ids[file.localID] != null) ids[file.localID]!: file,
    };
  }

  /// How many pictures are read, of how many.
  Future<(int, int)> progress() async {
    final pictures = await _pictures();
    final read = await OfflineFilesDB.instance.getImageTextIds();
    return (pictures.keys.where(read.contains).length, pictures.length);
  }

  /// Reads pictures that were not read yet: memes first, then the newest.
  /// Returns whether some are left for the next run.
  Future<bool> readPending(MlRunControl control) async {
    final pictures = await _pictures();
    final read = await OfflineFilesDB.instance.getImageTextIds();
    final (memes, others) = _splitMemes([
      for (final entry in pictures.entries)
        if (!read.contains(entry.key)) entry,
    ]);
    final pending = [...memes, ...others];
    if (pending.isEmpty || control.stopRequested) return pending.isNotEmpty;

    _logger.info("Reading text on pictures, ${pending.length} to go");
    final elapsed = Stopwatch()..start();
    var done = 0;
    var failures = 0;
    await OcrService.instance.runBatch(() async {
      for (final MapEntry(key: id, value: file) in pending) {
        if (control.stopRequested || elapsed.elapsed > _maxRunTime) return;
        final String text;
        try {
          text = await _read(file);
          failures = 0;
        } on OcrException catch (e, s) {
          if (e.code == "MODEL_PREP_ERROR" || e.code == "MODEL_NOT_READY") {
            rethrow;
          }
          _logger.warning("Could not read text on ${file.localID}", e, s);
          if (++failures == _maxFailuresInRow) rethrow;
          // Not a picture we can read: do not try again and again.
          await _store(id, "");
          done++;
          continue;
        }
        await _store(id, text);
        done++;
      }
    });
    _logger.info(
      "Read text on $done pictures in ${elapsed.elapsed.inSeconds} s",
    );
    return done < pending.length;
  }

  (List<MapEntry<int, EnteFile>>, List<MapEntry<int, EnteFile>>) _splitMemes(
    List<MapEntry<int, EnteFile>> entries,
  ) {
    final groups = entries.groupListsBy(
      (e) => e.value.deviceFolder == kMemesFolderName,
    );
    return (groups[true] ?? [], groups[false] ?? []);
  }

  Future<String> _read(EnteFile file) async {
    final image = await OcrService.instance.resolveImageFile(file);
    if (image == null) return "";
    final result = await OcrService.instance.detectText(
      imagePath: image.path,
      includeAllConfidenceScores: true,
    );
    return result.blocks.map((block) => block.text).join("\n");
  }

  Future<void> _store(int id, String text) async {
    await OfflineFilesDB.instance.putImageText(id, text);
    _foldedTexts?[id] = foldImageText(text);
  }

  /// Pictures with [query] on them, the best matches first.
  Future<List<(EnteFile, ImageTextMatch)>> search(String query) async {
    if (ImageTextQuery(query).isEmpty) return [];
    final texts = await _loadTexts();
    if (texts.isEmpty) return [];
    final scores = await Isolate.run(() => searchImageTexts(texts, query));
    if (scores.isEmpty) return [];
    final pictures = await _pictures();
    // The files are sorted by date; keep that within the same score.
    return [
      for (final match in ImageTextMatch.values.reversed)
        for (final entry in pictures.entries)
          if (scores[entry.key] == match) (entry.value, match),
    ];
  }
}
