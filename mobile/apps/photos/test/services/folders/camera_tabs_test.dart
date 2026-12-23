import "package:flutter_test/flutter_test.dart";
import "package:photos/models/file/file.dart";
import "package:photos/models/file/file_type.dart";
import "package:photos/ui/viewer/gallery/device/camera_tabs.dart";

void main() {
  test("camera files are split into videos and photos, order kept", () {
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
      for (final file in cameraFilesByTab(files)[tab]!) file.localID,
    ];
    expect(ids(kCameraAllTab), ["0", "1", "2", "3"]);
    expect(ids(kCameraVideosTab), ["0", "3"]);
    expect(ids(kCameraPhotosTab), ["1", "2"]);
  });
}
