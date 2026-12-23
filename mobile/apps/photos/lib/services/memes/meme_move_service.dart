import "dart:convert";

import "package:flutter/services.dart";
import "package:logging/logging.dart";
import "package:photos/db/offline_files_db.dart";
import "package:photos/models/file/file.dart";
import "package:photos/services/folders/folder_style_service.dart";
import "package:photos/services/memes/meme_classifier_service.dart";
import "package:photos/services/memes/meme_rating_service.dart";
import "package:photos/services/sync/local_sync_service.dart";
import "package:shared_preferences/shared_preferences.dart";

/// One move operation, kept so it can be undone.
class MemeMoveBatch {
  final String id;
  final DateTime time;
  final String target;

  /// MediaStore id -> relative path the file was moved from.
  final Map<String, String> sources;

  const MemeMoveBatch({
    required this.id,
    required this.time,
    required this.target,
    required this.sources,
  });

  Map<String, dynamic> toJson() => {
    "id": id,
    "time": time.millisecondsSinceEpoch,
    "target": target,
    "sources": sources,
  };

  static MemeMoveBatch fromJson(Map<String, dynamic> json) => MemeMoveBatch(
    id: json["id"] as String,
    time: DateTime.fromMillisecondsSinceEpoch(json["time"] as int),
    target: json["target"] as String,
    sources: (json["sources"] as Map<String, dynamic>).map(
      (key, value) => MapEntry(key, value as String),
    ),
  );
}

class MediaMoveException implements Exception {
  final String reason;

  const MediaMoveException(this.reason);

  @override
  String toString() => reason;
}

class MemeMoveResult {
  final int moved;
  final int failed;
  final MemeMoveBatch? batch;

  const MemeMoveResult(this.moved, this.failed, this.batch);

  /// Those of [files] that were really moved.
  List<EnteFile> movedOf(Iterable<EnteFile> files) => [
    for (final file in files)
      if (file.localID != null &&
          (batch?.sources.containsKey(
                MemeMoveService.instance.currentId(file.localID!),
              ) ??
              false))
        file,
  ];
}

/// Moves files into `Pictures/Memes` through MediaStore (see MediaMover.kt)
/// and keeps a journal so every move can be undone.
class MemeMoveService {
  MemeMoveService._();

  static final instance = MemeMoveService._();

  static const memesRelativePath = "Pictures/Memes/";
  static const _channel = MethodChannel("gallerymem/media_mover");
  static const _kJournal = "memes.move_journal";
  static const _maxJournalEntries = 300;

  final _logger = Logger("MemeMoveService");

  /// Old id -> new id of files that had to be copied (see MediaStoreMove.kt).
  final _newIds = <String, String>{};

  /// The id a file has now, for callers holding it from before a move.
  String currentId(String localId) => _newIds[localId] ?? localId;

  /// Ids of all files moved by the app (as far as the journal goes back).
  Future<Set<String>> movedIds() async => {
    for (final batch in await getJournal()) ...batch.sources.keys,
  };

  /// `Android/media/<app>/…` belongs to that app: nothing can be moved back
  /// there, so an album of the same name in Pictures stands in for it.
  static String _writableFolder(String path) {
    if (!path.toLowerCase().startsWith("android/")) return path;
    final name = path.split("/").lastWhere((part) => part.isNotEmpty);
    return "Pictures/$name/";
  }

  Future<List<MemeMoveBatch>> getJournal() async {
    final raw = (await SharedPreferences.getInstance()).getString(_kJournal);
    if (raw == null) return [];
    return [
      for (final entry in jsonDecode(raw) as List)
        MemeMoveBatch.fromJson(entry as Map<String, dynamic>),
    ];
  }

  Future<void> _saveJournal(List<MemeMoveBatch> batches) async {
    final kept = batches.take(_maxJournalEntries).toList();
    await (await SharedPreferences.getInstance()).setString(
      _kJournal,
      jsonEncode([for (final batch in kept) batch.toJson()]),
    );
  }

  /// Moves [files] into `Pictures/Memes`. Android may ask the user to allow
  /// the change; files the user did not allow stay where they are.
  Future<MemeMoveResult> moveToMemes(List<EnteFile> files) =>
      moveToFolder(files, memesRelativePath);

  /// Where a folder lives on disk: the relative path of one of its files
  /// ([memberIds]), or `Pictures/<name>/` for a folder with no files yet.
  Future<String> relativePathForFolder(
    String name,
    Iterable<String> memberIds,
  ) async {
    if (memberIds.isNotEmpty) {
      final paths = await _relativePaths(memberIds.take(5).toList());
      final path = paths.values.whereType<String>().firstOrNull;
      if (path != null && path.isNotEmpty) {
        return _writableFolder(path.endsWith("/") ? path : "$path/");
      }
    }
    final safe = name.replaceAll(RegExp(r'[\\/:*?"<>|]'), "_").trim();
    return "Pictures/$safe/";
  }

  /// Takes [files] out of the memes album: back to where they were moved
  /// from (per the journal), otherwise to the hidden `Pictures/Без альбома`.
  /// Each move is journaled, so it can be undone.
  Future<MemeMoveResult> moveOutOfMemes(List<EnteFile> files) async {
    final journal = await getJournal();
    final byTarget = <String, List<EnteFile>>{};
    for (final file in files) {
      final id = file.localID;
      if (id == null) continue;
      String? origin;
      for (final batch in journal) {
        final from = batch.sources[id];
        if (from != null &&
            batch.target.toLowerCase() == memesRelativePath.toLowerCase() &&
            !from.toLowerCase().startsWith(memesRelativePath.toLowerCase())) {
          origin = from;
          break;
        }
      }
      origin ??= "Pictures/$kUnsortedFolderName/";
      (byTarget[origin] ??= []).add(file);
    }
    var moved = 0;
    var failed = 0;
    MemeMoveBatch? last;
    for (final entry in byTarget.entries) {
      final result = await moveToFolder(entry.value, entry.key);
      moved += result.moved;
      failed += result.failed;
      last = result.batch ?? last;
    }
    return MemeMoveResult(moved, failed, byTarget.length == 1 ? last : null);
  }

  /// Moves [files] into [relativePath] (e.g. `Pictures/Cats/`) and records
  /// the move in the journal.
  Future<MemeMoveResult> moveToFolder(
    List<EnteFile> files,
    String relativePath,
  ) async {
    final ids = [
      for (final file in files)
        if (file.localID != null) file.localID!,
    ];
    if (ids.isEmpty) return const MemeMoveResult(0, 0, null);

    final sources = await _relativePaths(ids);
    final moved = await _move(ids, relativePath);
    // Keyed by the id the file has now.
    final origins = {
      for (final entry in moved.entries)
        entry.value: _writableFolder(sources[entry.key] ?? "Pictures/"),
    };
    MemeMoveBatch? batch;
    if (origins.isNotEmpty) {
      batch = MemeMoveBatch(
        id: DateTime.now().microsecondsSinceEpoch.toString(),
        time: DateTime.now(),
        target: relativePath,
        sources: origins,
      );
      await _saveJournal([batch, ...await getJournal()]);
    }
    _logger.info(
      "Moved ${moved.length} of ${ids.length} files to $relativePath",
    );
    _refreshGallery();
    return MemeMoveResult(moved.length, ids.length - moved.length, batch);
  }

  /// Moves the files of [batchId] back to their original folders.
  Future<int> undo(String batchId) async {
    final journal = await getJournal();
    final batch = journal.where((b) => b.id == batchId).firstOrNull;
    if (batch == null) return 0;
    final byFolder = <String, List<String>>{};
    batch.sources.forEach((id, folder) {
      (byFolder[folder] ??= []).add(id);
    });
    final restored = <String>{};
    for (final entry in byFolder.entries) {
      final result = await _move(entry.value, entry.key);
      restored.addAll(result.keys);
    }
    final remaining = Map.of(batch.sources)
      ..removeWhere((id, _) => restored.contains(id));
    await _saveJournal([
      for (final b in journal)
        if (b.id != batchId)
          b
        else if (remaining.isNotEmpty)
          MemeMoveBatch(
            id: b.id,
            time: b.time,
            target: b.target,
            sources: remaining,
          ),
    ]);
    _logger.info("Undid ${restored.length} of ${batch.sources.length} moves");
    _refreshGallery();
    return restored.length;
  }

  /// Imports answers and moves made from the "Is this a meme?" notification:
  /// answers go to training, moves to the journal (so they can be undone).
  Future<void> importNotificationInbox() async {
    try {
      final inbox = await _channel.invokeMapMethod<String, dynamic>(
        "takeMemeInbox",
      );
      if (inbox == null) return;
      final labels = (inbox["labels"] as Map? ?? {}).map(
        (key, value) => MapEntry(key as String, value as bool),
      );
      final moves = (inbox["moves"] as List? ?? []).cast<Map>();
      if (moves.isNotEmpty) {
        final batches = [
          for (final move in moves)
            MemeMoveBatch(
              id: "n${move["time"]}_${move["id"]}",
              time: DateTime.fromMillisecondsSinceEpoch(move["time"] as int),
              target: move["to"] as String,
              sources: {
                move["id"] as String: _writableFolder(move["from"] as String),
              },
            ),
        ]..sort((a, b) => b.time.compareTo(a.time));
        await _saveJournal([...batches, ...await getJournal()]);
        _refreshGallery();
      }
      if (labels.isNotEmpty) {
        await MemeClassifierService.instance.addLabels(labels);
      }
      if (labels.isNotEmpty || moves.isNotEmpty) {
        _logger.info(
          "Imported ${labels.length} answers and ${moves.length} moves "
          "from notifications",
        );
      }
    } catch (e, s) {
      _logger.warning("Failed to import the notification inbox", e, s);
    }
  }

  Future<bool> isDownloadWatchEnabled() async =>
      await _channel.invokeMethod<bool>("isDownloadWatchEnabled") ?? false;

  Future<void> setDownloadWatchEnabled(bool enabled) =>
      _channel.invokeMethod("setDownloadWatchEnabled", {"enabled": enabled});

  /// Android 12+: with "Media management" access moves need no confirmation.
  Future<bool> canManageMedia() async =>
      await _channel.invokeMethod<bool>("canManageMedia") ?? false;

  Future<void> requestManageMedia() =>
      _channel.invokeMethod("requestManageMedia");

  /// Whether Android exempts the app from battery optimisation (then the
  /// new-picture trigger is not deferred).
  Future<bool> isIgnoringBatteryOptimizations() async =>
      await _channel.invokeMethod<bool>("isIgnoringBatteryOptimizations") ??
      false;

  Future<void> requestIgnoreBatteryOptimizations() =>
      _channel.invokeMethod("requestIgnoreBatteryOptimizations");

  Future<void> openAutostartSettings() =>
      _channel.invokeMethod("openAutostartSettings");

  /// Those of [ids] that exist and are not in an album called [folder].
  Future<Set<String>> idsOutside(String folder, List<String> ids) async {
    if (ids.isEmpty) return {};
    final inside = "/${folder.toLowerCase()}";
    final paths = await _relativePaths(ids);
    return {
      for (final entry in paths.entries)
        if (entry.value case final path?)
          if (!"/$path"
              .toLowerCase()
              .replaceFirst(RegExp(r"/+$"), "")
              .endsWith(inside))
            entry.key,
    };
  }

  Future<Map<String, String?>> _relativePaths(List<String> ids) async {
    final result = await _channel.invokeMapMethod<String, String?>(
      "relativePaths",
      {"ids": ids},
    );
    return result ?? {};
  }

  /// Returns the files that were moved: old id -> id they have now.
  Future<Map<String, String>> _move(
    List<String> ids,
    String relativePath,
  ) async {
    final result = await _channel.invokeMapMethod<String, String?>("move", {
      "ids": ids,
      "relativePath": relativePath,
    });
    final moved = <String, String>{
      for (final entry in (result ?? const <String, String?>{}).entries)
        if (entry.value != null) entry.key: entry.value!,
    };
    if (moved.length < ids.length) {
      // Null when the user just declined Android's request.
      final reason = await _channel.invokeMethod<String>("takeMoveError");
      if (reason != null) {
        _logger.warning(
          "Android did not move files to $relativePath",
          MediaMoveException(reason),
        );
      }
    }
    final changed = Map.of(moved)..removeWhere((from, to) => from == to);
    if (changed.isNotEmpty) {
      _newIds.addAll(changed);
      await OfflineFilesDB.instance.replaceLocalIds(changed);
      await MemeRatingService.instance.replaceIds(changed);
      await MemeClassifierService.instance.replaceIds(changed);
    }
    MemeRatingService.instance.noteMoved(
      moved.values,
      toMemes: relativePath.toLowerCase() == memesRelativePath.toLowerCase(),
    );
    return moved;
  }

  void _refreshGallery() {
    LocalSyncService.instance.sync().ignore();
  }
}
