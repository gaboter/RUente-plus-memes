import 'dart:async';
import "dart:math";

import "package:ente_components/ente_components.dart";
import "package:ente_pure_utils/ente_pure_utils.dart";
import "package:ente_strings/ente_strings.dart";
import 'package:ente_ui/components/loading_widget.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';
import 'package:photos/core/configuration.dart';
import 'package:photos/core/event_bus.dart';
import 'package:photos/db/device_files_db.dart';
import 'package:photos/db/files_db.dart';
import 'package:photos/events/backup_folders_updated_event.dart';
import 'package:photos/events/local_photos_updated_event.dart';
import 'package:photos/models/device_collection.dart';
import "package:photos/service_locator.dart";
import "package:photos/services/folders/folder_style_service.dart";
import "package:photos/settings/local_settings.dart";
import "package:photos/ui/collections/device/device_folder_list_item.dart";
import "package:photos/ui/collections/device/device_folder_row_item.dart";
import 'package:photos/ui/components/searchable_appbar.dart';
import "package:photos/ui/folders/folder_settings_sheet.dart";
import "package:photos/ui/tabs/albums/empty_states/on_device_empty_state.dart";
import "package:photos/ui/viewer/gallery/device/device_folder_page.dart";
import 'package:photos/ui/viewer/gallery/empty_state.dart';
import "package:photos/utils/device_collection_sort_util.dart";

class DeviceFolderVerticalGridView extends StatefulWidget {
  final Widget? appTitle;
  final String? tag;
  final bool startInSearchMode;
  const DeviceFolderVerticalGridView({
    this.appTitle,
    this.tag,
    this.startInSearchMode = false,
    super.key,
  });

  @override
  State<DeviceFolderVerticalGridView> createState() =>
      _DeviceFolderVerticalGridViewState();
}

class _DeviceFolderVerticalGridViewState
    extends State<DeviceFolderVerticalGridView> {
  String _searchQuery = "";

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: CustomScrollView(
        physics: const BouncingScrollPhysics(),
        slivers: <Widget>[
          SearchableAppBar(
            title: widget.appTitle ?? const SizedBox.shrink(),
            heroTag: widget.tag ?? "",
            autoActivateSearch: widget.startInSearchMode,
            backgroundColor: Theme.of(context).scaffoldBackgroundColor,
            onSearch: (value) {
              setState(() {
                _searchQuery = value;
              });
            },
            onSearchClosed: () {
              if (_searchQuery.isNotEmpty) {
                setState(() {
                  _searchQuery = "";
                });
              }
            },
          ),
          DeviceFolderVerticalGridSliver(searchQuery: _searchQuery),
        ],
      ),
    );
  }
}

class DeviceFolderVerticalGridSliver extends StatefulWidget {
  final String searchQuery;
  final AlbumViewType albumViewType;
  final AlbumSortKey sortKey;
  final AlbumSortDirection sortDirection;
  final bool showEmptyState;
  final double topPadding;
  final double bottomPadding;
  final Widget? sectionHeader;
  final Widget? emptyStateSliver;

  const DeviceFolderVerticalGridSliver({
    required this.searchQuery,
    this.albumViewType = AlbumViewType.grid,
    this.sortKey = AlbumSortKey.newestPhoto,
    this.sortDirection = AlbumSortDirection.ascending,
    this.showEmptyState = true,
    this.topPadding = 16,
    this.bottomPadding = 200,
    this.sectionHeader,
    this.emptyStateSliver,
    super.key,
  });

  @override
  State<DeviceFolderVerticalGridSliver> createState() =>
      _DeviceFolderVerticalGridViewBodyState();
}

class _DeviceFolderVerticalGridViewBodyState
    extends State<DeviceFolderVerticalGridSliver> {
  static List<DeviceCollection>? _cachedDeviceCollections;
  static int? _cachedUserID;

  StreamSubscription<BackupFoldersUpdatedEvent>? _backupFoldersUpdatedEvent;
  StreamSubscription<LocalPhotosUpdatedEvent>? _localFilesSubscription;
  late Future<List<DeviceCollection>> _deviceCollectionsFuture;
  final logger = Logger((_DeviceFolderVerticalGridViewBodyState).toString());
  final _debouncer = Debouncer(
    const Duration(milliseconds: 1500),
    executionInterval: const Duration(seconds: 4),
  );
  static const maxThumbnailWidth = 224.0;
  static const horizontalPadding = 16.0;
  static const crossAxisSpacing = 8.0;
  static const listItemSpacing = 8.0;
  static const _thumbnailToTextSpacing = 8.0;
  static const _titleToSubtitleSpacing = 4.0;

  @override
  void initState() {
    super.initState();
    _deviceCollectionsFuture = _loadDeviceCollections();
    _backupFoldersUpdatedEvent = Bus.instance
        .on<BackupFoldersUpdatedEvent>()
        .listen((_) {
          _refreshDeviceCollections();
        });
    FolderStyleService.instance.revision.addListener(_refreshDeviceCollections);
    _localFilesSubscription = Bus.instance.on<LocalPhotosUpdatedEvent>().listen(
      (_) {
        _debouncer.run(() async {
          _refreshDeviceCollections();
        });
      },
    );
  }

  Future<List<DeviceCollection>> _loadDeviceCollections() async {
    final userID = Configuration.instance.getUserID();
    var deviceCollections = await FilesDB.instance.getDeviceCollections(
      includeCoverThumbnail: true,
    );
    if (isLocalGalleryMode) {
      deviceCollections = mergeSameNamedCollections(deviceCollections)
        ..removeWhere(
          (c) => c.name.toLowerCase() == kUnsortedFolderName.toLowerCase(),
        );
    }
    final styles = FolderStyleService.instance;
    await styles.init();
    final pending = await styles.pendingFolders({
      for (final c in deviceCollections) c.name,
    });
    deviceCollections.addAll([
      for (final name in pending)
        DeviceCollection("$kPendingFolderPrefix$name", name),
    ]);
    _cachedDeviceCollections = deviceCollections;
    _cachedUserID = userID;
    return deviceCollections;
  }

  void _refreshDeviceCollections() {
    if (!mounted) {
      return;
    }
    setState(() {
      _deviceCollectionsFuture = _loadDeviceCollections();
    });
  }

  @override
  Widget build(BuildContext context) {
    if (backupPreferenceService.hasSkippedOnboardingPermission) {
      if (widget.emptyStateSliver != null) {
        return widget.emptyStateSliver!;
      }
      return widget.showEmptyState
          ? SliverFillRemaining(
              child: OnDeviceEmptyState.permission(
                onFoldersSelected: () {
                  _refreshDeviceCollections();
                },
              ),
            )
          : const SliverToBoxAdapter(child: SizedBox.shrink());
    }

    return FutureBuilder<List<DeviceCollection>>(
      future: _deviceCollectionsFuture,
      initialData: _cachedUserID == Configuration.instance.getUserID()
          ? _cachedDeviceCollections
          : null,
      builder: (context, snapshot) {
        if (snapshot.hasData) {
          List<DeviceCollection> deviceCollections = snapshot.data!.toList();
          final hasDeviceCollections = deviceCollections.isNotEmpty;
          if (widget.searchQuery.isNotEmpty) {
            final String query = widget.searchQuery.toLowerCase();
            deviceCollections = deviceCollections
                .where(
                  (deviceCollection) =>
                      deviceCollection.name.toLowerCase().contains(query),
                )
                .toList();
          }
          sortDeviceCollections(
            deviceCollections,
            widget.sortKey,
            widget.sortDirection,
          );
          deviceCollections = _pinnedFirst(deviceCollections);

          if (deviceCollections.isEmpty) {
            if (widget.emptyStateSliver != null) {
              return widget.emptyStateSliver!;
            }
            return widget.showEmptyState
                ? SliverFillRemaining(
                    child: !hasDeviceCollections
                        ? const OnDeviceEmptyState.noFolders()
                        : Padding(
                            padding: const EdgeInsets.all(22),
                            child: EmptyState(
                              text: context.strings.noResultsFound,
                            ),
                          ),
                  )
                : const SliverToBoxAdapter(child: SizedBox.shrink());
          }

          final contentSliver = widget.albumViewType == AlbumViewType.grid
              ? _buildGridView(context, deviceCollections)
              : _buildListView(deviceCollections);
          if (widget.sectionHeader == null) {
            return contentSliver;
          }
          return SliverMainAxisGroup(
            slivers: [
              SliverToBoxAdapter(child: widget.sectionHeader!),
              contentSliver,
            ],
          );
        } else if (snapshot.hasError) {
          logger.severe("failed to load device gallery", snapshot.error);
          return widget.showEmptyState
              ? SliverFillRemaining(
                  child: Center(
                    child: Text(context.strings.failedToLoadAlbums),
                  ),
                )
              : const SliverToBoxAdapter(child: SizedBox.shrink());
        } else {
          return widget.showEmptyState
              ? const SliverFillRemaining(child: EnteLoadingWidget())
              : const SliverToBoxAdapter(child: SizedBox.shrink());
        }
      },
    );
  }

  Widget _buildGridView(
    BuildContext context,
    List<DeviceCollection> deviceCollections,
  ) {
    final double screenWidth = MediaQuery.sizeOf(context).width;
    final int albumsCountInCrossAxis = max(screenWidth ~/ maxThumbnailWidth, 3);

    final double totalCrossAxisSpacing =
        (albumsCountInCrossAxis - 1) * crossAxisSpacing;
    final double sideOfThumbnail =
        (screenWidth - totalCrossAxisSpacing - horizontalPadding) /
        albumsCountInCrossAxis;
    final double gridItemTextHeight = _gridItemTextHeight(context);

    return SliverPadding(
      padding: EdgeInsets.only(
        top: widget.topPadding,
        left: horizontalPadding / 2,
        right: horizontalPadding / 2,
        bottom: widget.bottomPadding,
      ),
      sliver: SliverGrid(
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: albumsCountInCrossAxis,
          mainAxisSpacing: 24,
          crossAxisSpacing: crossAxisSpacing,
          childAspectRatio:
              sideOfThumbnail / (sideOfThumbnail + gridItemTextHeight),
        ),
        delegate: SliverChildBuilderDelegate((BuildContext context, int index) {
          if (_showNewFolderTile) {
            if (index == 0) {
              return _NewFolderTile(
                sideOfThumbnail: sideOfThumbnail,
                onTap: () => _createFolder(deviceCollections),
              );
            }
            index--;
          }
          final deviceCollection = deviceCollections[index];
          final tile = DeviceFolderRowItem(
            deviceCollection,
            sideOfThumbnail: sideOfThumbnail,
          );
          return _isReorderable(deviceCollection)
              ? _PinnedReorderable(
                  name: deviceCollection.name,
                  width: sideOfThumbnail,
                  child: tile,
                )
              : tile;
        }, childCount: deviceCollections.length + (_showNewFolderTile ? 1 : 0)),
      ),
    );
  }

  Widget _buildListView(List<DeviceCollection> deviceCollections) {
    return SliverPadding(
      padding: EdgeInsets.only(
        top: widget.topPadding,
        left: 8,
        right: 8,
        bottom: widget.bottomPadding,
      ),
      sliver: SliverList.builder(
        itemBuilder: (context, index) {
          if (_showNewFolderTile) {
            if (index == 0) {
              return Padding(
                padding: const EdgeInsets.symmetric(
                  vertical: listItemSpacing / 2,
                ),
                child: _NewFolderListItem(
                  onTap: () => _createFolder(deviceCollections),
                ),
              );
            }
            index--;
          }
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: listItemSpacing / 2),
            child: _isReorderable(deviceCollections[index])
                ? _PinnedReorderable(
                    name: deviceCollections[index].name,
                    width: MediaQuery.sizeOf(context).width - 16,
                    child: DeviceFolderListItem(deviceCollections[index]),
                  )
                : DeviceFolderListItem(deviceCollections[index]),
          );
        },
        itemCount: deviceCollections.length + (_showNewFolderTile ? 1 : 0),
      ),
    );
  }

  /// Pinned albums first, in the user's order; the rest keep the sort.
  List<DeviceCollection> _pinnedFirst(List<DeviceCollection> collections) {
    final order = FolderStyleService.instance.pinnedKeys;
    if (order.isEmpty) return collections;
    final pinned = <DeviceCollection>[];
    final rest = <DeviceCollection>[];
    for (final c in collections) {
      (order.contains(c.name.toLowerCase()) ? pinned : rest).add(c);
    }
    pinned.sort(
      (a, b) => order
          .indexOf(a.name.toLowerCase())
          .compareTo(order.indexOf(b.name.toLowerCase())),
    );
    return [...pinned, ...rest];
  }

  bool _isReorderable(DeviceCollection c) =>
      isLocalGalleryMode &&
      widget.searchQuery.isEmpty &&
      FolderStyleService.instance.pinnedKeys.length > 1 &&
      FolderStyleService.instance.isPinned(c.name);

  bool get _showNewFolderTile =>
      isLocalGalleryMode && widget.searchQuery.isEmpty;

  Future<void> _createFolder(List<DeviceCollection> existing) async {
    final name = await showFolderSettingsSheet(
      context,
      existingNames: {for (final c in existing) c.name},
    );
    if (name == null || !mounted) return;
    _refreshDeviceCollections();
    await routeToPage(
      context,
      DeviceFolderPage(DeviceCollection("$kPendingFolderPrefix$name", name)),
    );
  }

  double _gridItemTextHeight(BuildContext context) {
    final textScaler = MediaQuery.textScalerOf(context);
    return (_thumbnailToTextSpacing +
            _scaledLineHeight(textScaler, TextStyles.body) +
            _titleToSubtitleSpacing +
            _scaledLineHeight(textScaler, TextStyles.mini))
        .ceilToDouble();
  }

  double _scaledLineHeight(TextScaler textScaler, TextStyle style) {
    final fontSize = style.fontSize ?? 14;
    return textScaler.scale(fontSize) * (style.height ?? 1);
  }

  @override
  void dispose() {
    FolderStyleService.instance.revision.removeListener(
      _refreshDeviceCollections,
    );
    _backupFoldersUpdatedEvent?.cancel();
    _localFilesSubscription?.cancel();
    _debouncer.cancelDebounceTimer();
    super.dispose();
  }
}

class _NewFolderTile extends StatelessWidget {
  final double sideOfThumbnail;
  final VoidCallback onTap;

  const _NewFolderTile({required this.sideOfThumbnail, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final colors = context.componentColors;
    return GestureDetector(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: sideOfThumbnail,
            height: sideOfThumbnail,
            decoration: BoxDecoration(
              color: colors.fillLight,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: colors.strokeFaint, width: 1.5),
            ),
            child: Icon(Icons.add_rounded, size: 40, color: colors.textLight),
          ),
          const SizedBox(height: 8),
          Text(
            context.strings.folderNew,
            style: TextStyles.body.copyWith(color: colors.textBase),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}

class _NewFolderListItem extends StatelessWidget {
  final VoidCallback onTap;

  const _NewFolderListItem({required this.onTap});

  @override
  Widget build(BuildContext context) {
    final colors = context.componentColors;
    return ListTile(
      onTap: onTap,
      leading: Container(
        width: 52,
        height: 52,
        decoration: BoxDecoration(
          color: colors.fillLight,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Icon(Icons.add_rounded, color: colors.textLight),
      ),
      title: Text(
        context.strings.folderNew,
        style: TextStyles.body.copyWith(color: colors.textBase),
      ),
    );
  }
}

/// Long-press and drag a pinned album onto another pinned album to swap
/// their places.
class _PinnedReorderable extends StatelessWidget {
  final String name;
  final double width;
  final Widget child;

  const _PinnedReorderable({
    required this.name,
    required this.width,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return DragTarget<String>(
      onWillAcceptWithDetails: (details) => details.data != name,
      onAcceptWithDetails: (details) {
        HapticFeedback.selectionClick();
        FolderStyleService.instance.movePinned(details.data, name);
      },
      builder: (context, candidates, _) {
        final hovered = candidates.isNotEmpty;
        return LongPressDraggable<String>(
          data: name,
          onDragStarted: HapticFeedback.mediumImpact,
          feedback: Material(
            type: MaterialType.transparency,
            child: Transform.scale(
              scale: 1.06,
              child: Opacity(
                opacity: 0.9,
                child: SizedBox(width: width, child: child),
              ),
            ),
          ),
          childWhenDragging: Opacity(opacity: 0.3, child: child),
          child: AnimatedScale(
            scale: hovered ? 0.9 : 1,
            duration: const Duration(milliseconds: 150),
            child: child,
          ),
        );
      },
    );
  }
}
