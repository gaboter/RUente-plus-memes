import 'package:ente_components/ente_components.dart';
import 'package:ente_pure_utils/ente_pure_utils.dart';
import 'package:ente_strings/ente_strings.dart';
import 'package:flutter/material.dart';
import 'package:photos/models/device_collection.dart';
import "package:photos/service_locator.dart";
import "package:photos/services/folders/folder_style_service.dart";
import "package:photos/ui/components/collection_share_badge.dart";
import "package:photos/ui/components/thumbnail_list_item.dart";
import "package:photos/ui/folders/folder_emoji_icon.dart";
import 'package:photos/ui/viewer/file/thumbnail_widget.dart';
import 'package:photos/ui/viewer/gallery/device/device_folder_page.dart';

class DeviceFolderListItem extends StatelessWidget {
  final DeviceCollection deviceCollection;

  const DeviceFolderListItem(this.deviceCollection, {super.key});

  @override
  Widget build(BuildContext context) {
    final componentColors = context.componentColors;
    final isBackedUp = deviceCollection.shouldBackup;

    return ThumbnailListItem(
      backgroundColor: thumbnailListItemBackgroundColor(context),
      onTap: () {
        routeToPage(
          context,
          DeviceFolderPage(deviceCollection),
          useFadeTransition: true,
        );
      },
      leading: Stack(
        clipBehavior: Clip.none,
        children: [
          Hero(
            tag: "device_folder:${deviceCollection.id}",
            createRectTween: (begin, end) => RectTween(begin: begin, end: end),
            transitionOnUserGestures: true,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(
                ThumbnailListItem.defaultLeadingRadius,
              ),
              child: ValueListenableBuilder<int>(
                valueListenable: FolderStyleService.instance.revision,
                builder: (context, _, _) {
                  final style = FolderStyleService.instance.styleOf(
                    deviceCollection.name,
                  );
                  if (style?.hasIcon == true ||
                      deviceCollection.thumbnail == null) {
                    return FolderEmojiIcon.forStyle(
                      style,
                      size: ThumbnailListItem.defaultLeadingSize,
                    );
                  }
                  return ThumbnailWidget(
                    deviceCollection.thumbnail!,
                    shouldShowSyncStatus: false,
                    key: Key(
                      "device_folder:" +
                          deviceCollection.name +
                          deviceCollection.thumbnail!.tag,
                    ),
                  );
                },
              ),
            ),
          ),
          if (FolderStyleService.instance.isPinned(deviceCollection.name))
            const Positioned(
              left: -4,
              top: -4,
              child: Icon(Icons.push_pin_rounded, size: 16),
            ),
          if (!isBackedUp && !isLocalGalleryMode)
            const Positioned(
              right: -4,
              bottom: -4,
              child: CollectionUnSyncedBadge(showBorder: true),
            ),
        ],
      ),
      title: Text(
        deviceCollection.name,
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.ellipsis,
        style: TextStyles.body.copyWith(color: componentColors.textBase),
      ),
      subtitle: Text(
        context.strings.itemCount(count: deviceCollection.count),
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.ellipsis,
        style: TextStyles.mini.copyWith(color: componentColors.textLight),
      ),
    );
  }
}
