import "package:photos/db/device_files_db.dart";
import "package:photos/db/files_db.dart";

export "package:photos/services/folders/clip_logistic_model.dart";

/// Shared helpers for the on-device CLIP classifiers (memes, smart folders).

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
