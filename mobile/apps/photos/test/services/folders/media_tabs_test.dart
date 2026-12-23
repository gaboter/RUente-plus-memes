import "package:flutter_test/flutter_test.dart";
import "package:photos/models/file/file.dart";
import "package:photos/models/file/file_type.dart";
import "package:photos/ui/viewer/gallery/device/media_tabs.dart";

void main() {
  test("files are split into videos and photos, order kept", () {
    final files = [
      for (final (i, type) in [
        FileType.video,
        FileType.image,
        FileType.livePhoto,
        FileType.video,
      ].indexed)
        EnteFile()
          ..localID = "$i"
          ..fileType = type,
    ];
    List<String?> ids(int tab) => [
      for (final file in mediaFilesByTab(files)[tab]!) file.localID,
    ];
    expect(ids(kMediaAllTab), ["0", "1", "2", "3"]);
    expect(ids(kMediaVideosTab), ["0", "3"]);
    expect(ids(kMediaPhotosTab), ["1", "2"]);
  });
}
