import 'package:photos/models/file/file.dart';
import 'package:photos/models/upload_strategy.dart';

class DeviceCollection {
  final String id;
  final String name;
  final int count;
  final bool shouldBackup;
  final int modifiedAt;
  UploadStrategy uploadStrategy;
  final String? coverId;
  int? collectionID;
  EnteFile? thumbnail;

  /// Other MediaStore buckets with the same name shown as this one album
  /// (e.g. Pictures/Memes in MIUI's second space next to the main one).
  List<String> mergedIds = const [];

  List<String> get allIds => [id, ...mergedIds];

  bool hasCollectionID() {
    return collectionID != null && collectionID! != -1;
  }

  DeviceCollection(
    this.id,
    this.name, {
    this.coverId,
    this.count = 0,
    this.collectionID,
    this.modifiedAt = 0,
    this.thumbnail,
    this.uploadStrategy = UploadStrategy.ifMissing,
    this.shouldBackup = false,
  });
}

/// Shows buckets that share a name (case-insensitive) as one album: the
/// biggest one is kept, the others' ids go to [DeviceCollection.mergedIds].
List<DeviceCollection> mergeSameNamedCollections(
  List<DeviceCollection> collections,
) {
  final byName = <String, List<DeviceCollection>>{};
  for (final c in collections) {
    (byName[c.name.trim().toLowerCase()] ??= []).add(c);
  }
  final result = <DeviceCollection>[];
  for (final group in byName.values) {
    if (group.length == 1) {
      result.add(group.first);
      continue;
    }
    group.sort((a, b) => b.count.compareTo(a.count));
    final main = group.first;
    EnteFile? newest = main.thumbnail;
    for (final c in group.skip(1)) {
      final t = c.thumbnail;
      if (t != null &&
          (newest == null ||
              (t.creationTime ?? 0) > (newest.creationTime ?? 0))) {
        newest = t;
      }
    }
    final merged = DeviceCollection(
      main.id,
      main.name,
      coverId: main.coverId,
      count: group.fold(0, (sum, c) => sum + c.count),
      collectionID: main.collectionID,
      modifiedAt: group
          .map((c) => c.modifiedAt)
          .reduce((a, b) => a > b ? a : b),
      thumbnail: newest,
      uploadStrategy: main.uploadStrategy,
      shouldBackup: main.shouldBackup,
    )..mergedIds = [for (final c in group.skip(1)) c.id];
    result.add(merged);
  }
  return result;
}
