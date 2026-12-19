import "dart:convert";

import "package:flutter/foundation.dart";
import "package:photos/core/configuration.dart";
import "package:photos/db/device_files_db.dart";
import "package:photos/db/files_db.dart";
import "package:photos/models/device_collection.dart";
import "package:photos/models/file/file.dart";
import "package:photos/models/file/file_type.dart";
import "package:photos/services/folders/clip_scoring.dart";
import "package:photos/services/memes/meme_classifier_service.dart";
import "package:shared_preferences/shared_preferences.dart";

/// The user's own 1–5 ratings of memes (no ML involved), kept on the
/// device and keyed by MediaStore id. Only photos in the memes album are
/// rated.
/// Not a score: the "important chats" category, stored like a rating.
const kMemeImportant = 6;

class MemeRatingService {
  MemeRatingService._();

  static final instance = MemeRatingService._();

  static const _kRatings = "memes.ratings";

  /// Bumped on every change so rating badges can rebuild.
  final revision = ValueNotifier<int>(0);

  Map<String, int>? _ratings;
  Set<String>? _memeIds;
  DateTime? _memeIdsAt;

  Future<Map<String, int>> _load() async {
    if (_ratings != null) return _ratings!;
    final raw = (await SharedPreferences.getInstance()).getString(_kRatings);
    _ratings = raw == null
        ? {}
        : (jsonDecode(raw) as Map<String, dynamic>).map(
            (k, v) => MapEntry(k, v as int),
          );
    return _ratings!;
  }

  Future<int?> ratingOf(String localId) async => (await _load())[localId];

  Future<Map<String, int>> all() async => Map.of(await _load());

  /// Sets 1–5 or [kMemeImportant], or clears (null) the rating of [localId].
  Future<void> setRating(String localId, int? rating) async {
    final ratings = await _load();
    if (rating == null) {
      ratings.remove(localId);
    } else {
      ratings[localId] = rating.clamp(1, kMemeImportant);
    }
    await (await SharedPreferences.getInstance()).setString(
      _kRatings,
      jsonEncode(ratings),
    );
    revision.value++;
  }

  /// Whether [file] is in the memes album (cached for a few seconds).
  Future<bool> isMeme(EnteFile file) async {
    final id = file.localID;
    if (id == null) return false;
    final now = DateTime.now();
    if (_memeIds == null ||
        _memeIdsAt == null ||
        now.difference(_memeIdsAt!) > const Duration(seconds: 10)) {
      _memeIds = await localIdsInDeviceFolder(kMemesFolderName);
      _memeIdsAt = now;
    }
    return _memeIds!.contains(id);
  }

  /// All pictures in the memes album, newest first.
  Future<List<EnteFile>> memeFiles() async {
    final collection = mergeSameNamedCollections(
      await FilesDB.instance.getDeviceCollections(),
    ).where((c) => c.name.toLowerCase() == kMemesFolderName.toLowerCase());
    if (collection.isEmpty) return [];
    final result = await FilesDB.instance.getFilesInDeviceCollection(
      collection.first,
      Configuration.instance.getUserID(),
      0,
      DateTime(2200).microsecondsSinceEpoch,
    );
    return result.files
        .where((f) => f.localID != null && f.fileType != FileType.video)
        .toList();
  }
}
