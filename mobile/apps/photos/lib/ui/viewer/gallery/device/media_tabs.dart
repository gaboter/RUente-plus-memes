import "package:ente_strings/ente_strings.dart";
import "package:flutter/material.dart";
import "package:photos/models/file/file.dart";
import "package:photos/models/file/file_type.dart";
import "package:photos/ui/viewer/gallery/component/album_tab_strip.dart";

const kMediaAllTab = 0;
const kMediaVideosTab = 1;
const kMediaPhotosTab = 2;

/// Tabs of an album with videos in it, in order.
const kMediaTabs = [kMediaAllTab, kMediaVideosTab, kMediaPhotosTab];

AlbumTabLabel mediaTabLabel(BuildContext context, int tab) => (
  icon: null,
  text: switch (tab) {
    kMediaVideosTab => context.strings.videos,
    kMediaPhotosTab => context.strings.photos,
    _ => context.strings.all,
  },
  endIcon: null,
  accent: null,
);

/// Everything, videos only and photos only; the order is kept.
Map<int, List<EnteFile>> mediaFilesByTab(List<EnteFile> files) => {
  kMediaAllTab: files,
  kMediaVideosTab: [
    for (final file in files)
      if (file.fileType == FileType.video) file,
  ],
  kMediaPhotosTab: [
    for (final file in files)
      if (file.fileType == FileType.image ||
          file.fileType == FileType.livePhoto)
        file,
  ],
};
