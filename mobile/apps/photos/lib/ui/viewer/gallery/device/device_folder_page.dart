import "dart:async";

import "package:collection/collection.dart";
import "package:ente_pure_utils/ente_pure_utils.dart";
import "package:ente_strings/ente_strings.dart";
import "package:flutter/foundation.dart";
import "package:flutter/material.dart";
import "package:logging/logging.dart";
import "package:photos/core/configuration.dart";
import "package:photos/core/event_bus.dart";
import "package:photos/db/device_files_db.dart";
import "package:photos/db/files_db.dart";
import "package:photos/events/event.dart";
import "package:photos/events/files_updated_event.dart";
import "package:photos/events/local_photos_updated_event.dart";
import "package:photos/models/device_collection.dart";
import "package:photos/models/file/file.dart";
import "package:photos/models/file_load_result.dart";
import "package:photos/models/gallery_type.dart";
import "package:photos/models/selected_files.dart";
import "package:photos/service_locator.dart";
import "package:photos/services/folders/folder_style_service.dart";
import "package:photos/services/memes/meme_classifier_service.dart";
import "package:photos/services/memes/meme_rating_service.dart";
import "package:photos/services/sync/remote_sync_service.dart";
import "package:photos/ui/folders/folder_smart_header.dart";
import "package:photos/ui/memes/meme_rating_tabs.dart";
import "package:photos/ui/viewer/actions/file_selection_overlay_bar.dart";
import "package:photos/ui/viewer/gallery/device/backup_header_widget.dart";
import "package:photos/ui/viewer/gallery/device/skipped_device_folder_page.dart";
import "package:photos/ui/viewer/gallery/empty_state.dart";
import "package:photos/ui/viewer/gallery/gallery.dart";
import "package:photos/ui/viewer/gallery/gallery_app_bar_widget.dart";
import "package:photos/ui/viewer/gallery/state/gallery_boundaries_provider.dart";
import "package:photos/ui/viewer/gallery/state/gallery_files_inherited_widget.dart";
import "package:photos/ui/viewer/gallery/state/selection_state.dart";

class DeviceFolderPage extends StatefulWidget {
  final DeviceCollection deviceCollection;
  final String? coverHeroTag;

  const DeviceFolderPage(this.deviceCollection, {this.coverHeroTag, super.key});

  @override
  State<DeviceFolderPage> createState() => _DeviceFolderPageState();
}

class _DeviceFolderPageState extends State<DeviceFolderPage> {
  final _logger = Logger("_DeviceFolderPageState");
  final _selectedFiles = SelectedFiles();
  final _coverAppBarKey = GlobalKey();
  late bool _shouldBackup;
  EnteFile? _cover;
  int _loadGeneration = 0;

  // Memes album: the open rating tab and how many pictures each tab has.
  final _ratings = MemeRatingService.instance;
  final _tabsKey = GlobalKey();
  final _ratingChanges = StreamController<Event>.broadcast();
  int? _memeTab;
  Map<int, int> _memeCounts = const {};

  bool get _isMemes =>
      isLocalGalleryMode &&
      widget.deviceCollection.name.toLowerCase() ==
          kMemesFolderName.toLowerCase();

  @override
  void initState() {
    super.initState();
    _shouldBackup = widget.deviceCollection.shouldBackup;
    _cover = widget.deviceCollection.thumbnail;
    if (_isMemes) {
      _ratings.revision.addListener(_onRatingsChanged);
      _loadFirstMemeTab();
    }
  }

  @override
  void dispose() {
    _ratings.revision.removeListener(_onRatingsChanged);
    _ratingChanges.close();
    super.dispose();
  }

  void _onRatingsChanged() =>
      _ratingChanges.add(LocalPhotosUpdatedEvent(const [], source: "ratings"));

  Future<void> _loadFirstMemeTab() async {
    try {
      await _filesOfMemeTab(
        (await _loadAlbum(0, DateTime(2200).microsecondsSinceEpoch)).files,
      );
    } catch (e, s) {
      _logger.severe("Could not count the memes", e, s);
      if (mounted) setState(() => _memeTab = 5);
    }
  }

  void _openMemeTab(int tab) {
    _selectedFiles.clearAll();
    setState(() => _memeTab = tab);
  }

  /// Updates the tab counts and returns the pictures of the open tab. When
  /// the last unrated meme gets its rating, moves on to the best ones.
  Future<List<EnteFile>> _filesOfMemeTab(List<EnteFile> files) async {
    final ratings = await _ratings.all();
    final byTab = files.groupListsBy(
      (f) => ratings[f.localID] ?? kMemeUnratedTab,
    );
    final counts = byTab.map((tab, files) => MapEntry(tab, files.length));
    var tab = _memeTab;
    final tabs = memeTabs(counts);
    if (tab == null || !tabs.contains(tab)) tab = tabs.first;
    if (mounted && (tab != _memeTab || !mapEquals(counts, _memeCounts))) {
      setState(() {
        _memeTab = tab;
        _memeCounts = counts;
      });
    }
    return byTab[tab] ?? [];
  }

  Future<FileLoadResult> _loadFiles(
    int creationStartTime,
    int creationEndTime, {
    int? limit,
    bool? asc,
  }) async {
    final generation = ++_loadGeneration;
    if (_isMemes) {
      // All at once: a page of the album says nothing about the tab.
      final all = await _loadAlbum(
        creationStartTime,
        creationEndTime,
        asc: asc,
      );
      return FileLoadResult(await _filesOfMemeTab(all.files), false);
    }
    final result = await _loadAlbum(
      creationStartTime,
      creationEndTime,
      limit: limit,
      asc: asc,
    );
    if (mounted && generation == _loadGeneration) {
      final thumbnail = widget.deviceCollection.thumbnail;
      final cover =
          result.files.firstWhereOrNull(
            (file) => file.localID == thumbnail?.localID,
          ) ??
          (result.hasMore ? thumbnail : null) ??
          result.files.firstOrNull;
      setState(() => _cover = cover);
    }
    return result;
  }

  Future<FileLoadResult> _loadAlbum(
    int creationStartTime,
    int creationEndTime, {
    int? limit,
    bool? asc,
  }) async {
    final int? userID = Configuration.instance.getUserID();
    var collection = widget.deviceCollection;
    if (collection.id.startsWith(kPendingFolderPrefix)) {
      // A folder created in the app: once something was moved into it,
      // MediaStore has a real bucket with the same name.
      final lower = collection.name.toLowerCase();
      collection =
          mergeSameNamedCollections(
            await FilesDB.instance.getDeviceCollections(),
          ).firstWhereOrNull((c) => c.name.toLowerCase() == lower) ??
          collection;
    }
    return FilesDB.instance.getFilesInDeviceCollection(
      collection,
      userID,
      creationStartTime,
      creationEndTime,
      limit: limit,
      asc: asc,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.strings;
    final memeTab = _memeTab;
    if (_isMemes && memeTab == null) return const Scaffold();
    final appBar = GalleryAppBarWidget.sliverConfig(
      GalleryType.localFolder,
      widget.deviceCollection.name,
      _selectedFiles,
      coverAppBarKey: _coverAppBarKey,
      subtitle: isLocalGalleryMode
          ? null
          : (_shouldBackup ? l10n.backedUpAutomatically : l10n.notBackedUp),
      deviceCollection: widget.deviceCollection,
      // Local gallery: a compact app bar instead of the big cover header.
      cover: isLocalGalleryMode ? null : _cover,
      coverHeroTag:
          widget.coverHeroTag ?? "device_folder:${widget.deviceCollection.id}",
      bottom: memeTab == null
          ? null
          : MemeRatingTabs(
              key: _tabsKey,
              counts: _memeCounts,
              selected: memeTab,
              onSelected: _openMemeTab,
            ),
      isDeviceFolderBackedUp: _shouldBackup,
      onDisableDeviceFolderBackup: () async {
        await _updateBackupStatus(false);
      },
    );
    // Each tab is its own gallery, scrolled to its own top.
    final galleryId =
        "${widget.deviceCollection.id}${memeTab == null ? "" : ":$memeTab"}";
    final gallery = Gallery(
      key: ValueKey("device_folder:$galleryId"),
      appBar: appBar,
      asyncLoader: _loadFiles,
      reloadEvent: Bus.instance.on<LocalPhotosUpdatedEvent>(),
      forceReloadEvents: _isMemes ? [_ratingChanges.stream] : null,
      removalEventTypes: const {
        EventType.deletedFromDevice,
        EventType.deletedFromEverywhere,
        EventType.hide,
      },
      tagPrefix: "device_folder_files:$galleryId",
      galleryType: GalleryType.localFolder,
      selectedFiles: _selectedFiles,
      emptyState: isLocalGalleryMode
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Text(
                  _isMemes ? l10n.memesTabEmpty : l10n.folderEmpty,
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : const EmptyState(),
      header: isLocalGalleryMode
          ? FolderSmartHeader(widget.deviceCollection.name)
          : Configuration.instance.hasConfiguredAccount()
          ? BackupHeaderWidget(
              widget.deviceCollection,
              shouldBackup: _shouldBackup,
              onBackupChanged: _updateBackupStatus,
              onOpenSkippedFiles: _openSkippedFiles,
            )
          : const SizedBox.shrink(),
      initialFiles: _isMemes ? null : _initialFiles,
    );
    return GalleryBoundariesProvider(
      child: GalleryFilesState(
        child: Scaffold(
          body: SelectionState(
            selectedFiles: _selectedFiles,
            child: Stack(
              alignment: Alignment.bottomCenter,
              children: [
                gallery,
                FileSelectionOverlayBar(
                  GalleryType.localFolder,
                  _selectedFiles,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<EnteFile>? get _initialFiles {
    final thumbnail = widget.deviceCollection.thumbnail;
    return thumbnail != null ? [thumbnail] : null;
  }

  Future<bool> _updateBackupStatus(bool shouldBackup) async {
    if (_shouldBackup == shouldBackup) {
      return true;
    }
    _logger.info("Toggling device folder sync status to $shouldBackup");
    try {
      await RemoteSyncService.instance.updateDeviceFolderSyncStatus({
        widget.deviceCollection.id: shouldBackup,
      });
      await backupPreferenceService.setHasManualFolderSelection(true);
      if (!mounted) {
        return true;
      }
      setState(() {
        _shouldBackup = shouldBackup;
      });
      return true;
    } catch (e, s) {
      _logger.severe("Could not update device folder sync status", e, s);
      return false;
    }
  }

  Future<void> _openSkippedFiles() async {
    await routeToPage(
      context,
      SkippedDeviceFolderPage(widget.deviceCollection),
    );
  }
}
