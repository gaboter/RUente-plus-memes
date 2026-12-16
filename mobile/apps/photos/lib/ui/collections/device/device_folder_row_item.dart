import 'package:ente_components/ente_components.dart';
import 'package:ente_pure_utils/ente_pure_utils.dart';
import "package:ente_strings/ente_strings.dart";
import "package:figma_squircle/figma_squircle.dart";
import 'package:flutter/material.dart';
import 'package:photos/models/device_collection.dart';
import "package:photos/service_locator.dart";
import "package:photos/services/folders/folder_style_service.dart";
import "package:photos/ui/components/collection_share_badge.dart";
import "package:photos/ui/folders/folder_emoji_icon.dart";
import 'package:photos/ui/viewer/file/thumbnail_widget.dart';
import 'package:photos/ui/viewer/gallery/device/device_folder_page.dart';

class DeviceFolderRowItem extends StatelessWidget {
  final DeviceCollection deviceCollection;
  final double sideOfThumbnail;

  static const _cornerRadius = 20.0;
  static const _cornerSmoothing = 0.6;
  static const _overlayPadding = 8.0;
  static const _thumbnailToTextSpacing = 8.0;
  static const _titleToSubtitleSpacing = 2.0;

  const DeviceFolderRowItem(
    this.deviceCollection, {
    this.sideOfThumbnail = 120,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final isBackedUp = deviceCollection.shouldBackup;
    final colors = context.componentColors;
    return GestureDetector(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            height: sideOfThumbnail,
            width: sideOfThumbnail,
            child: Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.center,
              children: [
                Hero(
                  tag: "device_folder:${deviceCollection.id}",
                  createRectTween: (begin, end) =>
                      RectTween(begin: begin, end: end),
                  transitionOnUserGestures: true,
                  child: ClipSmoothRect(
                    radius: SmoothBorderRadius(
                      cornerRadius: _cornerRadius,
                      cornerSmoothing: _cornerSmoothing,
                    ),
                    child: SizedBox(
                      height: sideOfThumbnail,
                      width: sideOfThumbnail,
                      child: Stack(
                        children: [
                          ValueListenableBuilder<int>(
                            valueListenable:
                                FolderStyleService.instance.revision,
                            builder: (context, _, _) {
                              final style = FolderStyleService.instance.styleOf(
                                deviceCollection.name,
                              );
                              if (style?.hasIcon == true ||
                                  deviceCollection.thumbnail == null) {
                                return FolderEmojiIcon.forStyle(
                                  style,
                                  size: sideOfThumbnail,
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
                          if (FolderStyleService.instance.isPinned(
                            deviceCollection.name,
                          ))
                            Positioned(
                              top: _overlayPadding,
                              left: _overlayPadding,
                              child: Container(
                                padding: const EdgeInsets.all(4),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.45),
                                  shape: BoxShape.circle,
                                ),
                                child: const Icon(
                                  Icons.push_pin_rounded,
                                  size: 14,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          if (!isBackedUp && !isLocalGalleryMode)
                            const Positioned(
                              right: _overlayPadding,
                              bottom: _overlayPadding,
                              child: CollectionUnSyncedBadge(),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: _thumbnailToTextSpacing),
          SizedBox(
            width: sideOfThumbnail,
            child: Text(
              deviceCollection.name,
              textAlign: TextAlign.left,
              style: TextStyles.body.copyWith(color: colors.textBase),
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(height: _titleToSubtitleSpacing),
          SizedBox(
            width: sideOfThumbnail,
            child: Text(
              context.strings.itemCount(count: deviceCollection.count),
              textAlign: TextAlign.left,
              style: TextStyles.mini.copyWith(color: colors.textLight),
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
      onTap: () {
        routeToPage(
          context,
          DeviceFolderPage(deviceCollection),
          useFadeTransition: true,
        );
      },
    );
  }
}
