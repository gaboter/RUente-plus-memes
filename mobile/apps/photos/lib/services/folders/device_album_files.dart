import "package:collection/collection.dart";
import "package:photos/core/configuration.dart";
import "package:photos/db/device_files_db.dart";
import "package:photos/db/files_db.dart";
import "package:photos/models/device_collection.dart";
import "package:photos/models/file/file.dart";
import "package:photos/services/folders/folder_style_service.dart";

/// A folder created in the app has no files until something is moved into it;
/// then MediaStore has a real bucket with the same name, returned here.
Future<DeviceCollection> resolvePendingFolder(DeviceCollection folder) async {
  if (!folder.id.startsWith(kPendingFolderPrefix)) return folder;
  final lower = folder.name.toLowerCase();
  return mergeSameNamedCollections(
        await FilesDB.instance.getDeviceCollections(),
      ).firstWhereOrNull((c) => c.name.toLowerCase() == lower) ??
      folder;
}

/// All files of the album on the device.
Future<List<EnteFile>> loadDeviceAlbum(DeviceCollection album) async {
  final result = await FilesDB.instance.getFilesInDeviceCollection(
    await resolvePendingFolder(album),
    Configuration.instance.getUserID(),
    0,
    DateTime(2200).microsecondsSinceEpoch,
  );
  return result.files;
}
