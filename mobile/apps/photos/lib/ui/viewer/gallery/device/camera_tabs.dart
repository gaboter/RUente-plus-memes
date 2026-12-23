import "package:ente_strings/ente_strings.dart";
import "package:flutter/material.dart";
import "package:photos/models/file/file.dart";
import "package:photos/models/file/file_type.dart";
import "package:photos/ui/viewer/gallery/component/album_tab_strip.dart";

/// Album of the phone's own camera app (DCIM/Camera).
const kCameraFolderName = "Camera";

const kCameraAllTab = 0;
const kCameraVideosTab = 1;
const kCameraPhotosTab = 2;

/// Tabs of the camera album, in order.
const kCameraTabs = [kCameraAllTab, kCameraVideosTab, kCameraPhotosTab];

AlbumTabLabel cameraTabLabel(BuildContext context, int tab) => (
  icon: null,
  text: switch (tab) {
    kCameraVideosTab => context.strings.videos,
    kCameraPhotosTab => context.strings.photos,
    _ => context.strings.all,
  },
  endIcon: null,
  accent: null,
);

/// Everything, videos only and photos only; the order is kept.
Map<int, List<EnteFile>> cameraFilesByTab(List<EnteFile> files) => {
  kCameraAllTab: files,
  kCameraVideosTab: [
    for (final file in files)
      if (file.fileType == FileType.video) file,
  ],
  kCameraPhotosTab: [
    for (final file in files)
      if (file.fileType == FileType.image ||
          file.fileType == FileType.livePhoto)
        file,
  ],
};
