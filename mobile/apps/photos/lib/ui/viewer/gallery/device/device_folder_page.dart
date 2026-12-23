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
import "package:photos/models/file/file_type.dart";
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
import "package:photos/ui/viewer/gallery/component/album_tab_strip.dart";
import "package:photos/ui/viewer/gallery/device/backup_header_widget.dart";
import "package:photos/ui/viewer/gallery/device/media_tabs.dart";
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

  // Memes and albums with videos: the open tab and how many files each has.
  final _ratings = MemeRatingService.instance;
  final _tabsKey = GlobalKey();
  final _ratingChanges = StreamController<Event>.broadcast();
  final _pages = PageController();
  final _headerScroll = <double, ScrollController>{};
  int? _tab;

  /// Whether an album other than memes has videos; null until it is known.
  bool? _hasVideos;
  Map<int, int> _tabCounts = const {};

  bool get _isMemes =>
      isLocalGalleryMode &&
      widget.deviceCollection.name.toLowerCase() ==
          kMemesFolderName.toLowerCase();

  List<int> _tabsFor(Map<int, int> counts) =>
      _isMemes ? memeTabs(counts) : kMediaTabs;

  @override
  void initState() {
    super.initState();
    _shouldBackup = widget.deviceCollection.shouldBackup;
    _cover = widget.deviceCollection.thumbnail;
    if (_isMemes) {
      _ratings.revision.addListener(_onRatingsChanged);
    }
    if (isLocalGalleryMode) _loadFirstTab();
  }

  @override
  void dispose() {
    _ratings.revision.removeListener(_onRatingsChanged);
    _ratingChanges.close();
    _pages.dispose();
    for (final controller in _headerScroll.values) {
      controller.dispose();
    }
    super.dispose();
  }

  void _onRatingsChanged() =>
      _ratingChanges.add(LocalPhotosUpdatedEvent(const [], source: "ratings"));

  Future<FileLoadResult> _loadWholeAlbum() =>
      _loadAlbum(0, DateTime(2200).microsecondsSinceEpoch);

  Future<void> _loadFirstTab() async {
    try {
      await _filesByTab((await _loadWholeAlbum()).files);
    } catch (e, s) {
      _logger.severe("Could not split the album into tabs", e, s);
      if (!mounted) return;
      setState(() {
        if (_isMemes) {
          _tab = 5;
        } else {
          _hasVideos = false;
        }
      });
    }
  }

  void _openTab(int tab) {
    final tabs = _tabsFor(_tabCounts);
    final from = tabs.indexOf(_tab!);
    final to = tabs.indexOf(tab);
    if ((from - to).abs() > 1) {
      // Do not build every gallery on the way.
      _pages.jumpToPage(to);
    } else {
      _pages
          .animateToPage(
            to,
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeOutCubic,
          )
          .ignore();
    }
  }

  /// Splits the album into tabs and updates their counts. When the last
  /// unrated meme gets its rating, that tab goes and the best ones open.
  Future<Map<int, List<EnteFile>>> _filesByTab(List<EnteFile> files) async {
    final Map<int, List<EnteFile>> byTab;
    if (!_isMemes) {
      byTab = mediaFilesByTab(files);
      _setHasVideos(byTab[kMediaVideosTab]!.isNotEmpty);
    } else {
      final ratings = await _ratings.all();
      byTab = files.groupListsBy((f) => ratings[f.localID] ?? kMemeUnratedTab);
    }
    final counts = byTab.map((tab, files) => MapEntry(tab, files.length));
    if (mounted && (_tab == null || !mapEquals(counts, _tabCounts))) {
      final tabs = _tabsFor(counts);
      var tab = _tab;
      if (tab == null || !tabs.contains(tab)) tab = tabs.first;
      final page = tabs.indexOf(tab);
      setState(() {
        _tab = tab;
        _tabCounts = counts;
      });
      // The unrated tab came or went: the open one has another position.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_pages.hasClients) return;
        if (!_pages.position.isScrollingNotifier.value &&
            _pages.page?.round() != page) {
          _pages.jumpToPage(page);
        }
      });
    }
    return byTab;
  }

  /// The tabs come with the first video and go with the last one.
  void _setHasVideos(bool hasVideos) {
    if (!mounted || _hasVideos == hasVideos) return;
    setState(() {
      _hasVideos = hasVideos;
      _tab = kMediaAllTab;
    });
  }

  Future<FileLoadResult> _loadFiles(
    int creationStartTime,
    int creationEndTime, {
    int? limit,
    bool? asc,
  }) async {
    final generation = ++_loadGeneration;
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
      if (isLocalGalleryMode &&
          result.files.any((file) => file.fileType == FileType.video)) {
        _setHasVideos(true);
      }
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
    final tab = _tab;
    if (isLocalGalleryMode && !_isMemes && _hasVideos == null) {
      return const Scaffold();
    }
    if (_isMemes || _hasVideos == true) {
      return tab == null
          ? const Scaffold()
          : SelectionBackHandler(_selectedFiles, child: _buildTabbed(tab));
    }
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
      isDeviceFolderBackedUp: _shouldBackup,
      onDisableDeviceFolderBackup: () async {
        await _updateBackupStatus(false);
      },
    );
    final gallery = Gallery(
      key: ValueKey("device_folder:${widget.deviceCollection.id}"),
      appBar: appBar,
      asyncLoader: _loadFiles,
      reloadEvent: Bus.instance.on<LocalPhotosUpdatedEvent>(),
      removalEventTypes: const {
        EventType.deletedFromDevice,
        EventType.deletedFromEverywhere,
        EventType.hide,
      },
      tagPrefix: "device_folder_files:${widget.deviceCollection.id}",
      galleryType: GalleryType.localFolder,
      selectedFiles: _selectedFiles,
      emptyState: isLocalGalleryMode
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Text(l10n.folderEmpty, textAlign: TextAlign.center),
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
      initialFiles: _initialFiles,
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

  /// Memes and albums with videos: a compact app bar with the tabs, and one
  /// gallery per tab to swipe between.
  Widget _buildTabbed(int tab) {
    final tabs = _tabsFor(_tabCounts);
    final header = GalleryAppBarWidget.sliverConfig(
      GalleryType.localFolder,
      widget.deviceCollection.name,
      _selectedFiles,
      coverAppBarKey: _coverAppBarKey,
      deviceCollection: widget.deviceCollection,
      bottom: AlbumTabStrip(
        tabs: tabs,
        labelOf: _isMemes ? memeTabLabel : mediaTabLabel,
        key: _tabsKey,
        counts: _tabCounts,
        selected: tab,
        onSelected: _openTab,
      ),
    );
    final geometry = header.resolveGeometry(context);
    return Scaffold(
      body: Column(
        children: [
          SizedBox(
            height: geometry.minExtent,
            // The gallery app bar is a sliver; here it stays collapsed.
            child: CustomScrollView(
              controller: _headerScroll[geometry.collapseExtent] ??=
                  ScrollController(
                    initialScrollOffset: geometry.collapseExtent,
                  ),
              physics: const NeverScrollableScrollPhysics(),
              slivers: [
                header.buildSliver(context),
                SliverToBoxAdapter(child: SizedBox(height: geometry.minExtent)),
              ],
            ),
          ),
          Expanded(
            child: MediaQuery.removePadding(
              context: context,
              removeTop: true,
              // While pictures are selected a sideways drag selects more.
              child: ListenableBuilder(
                listenable: _selectedFiles,
                builder: (context, _) => PageView.builder(
                  controller: _pages,
                  physics: _selectedFiles.files.isEmpty
                      ? null
                      : const NeverScrollableScrollPhysics(),
                  itemCount: tabs.length,
                  onPageChanged: (page) => setState(() => _tab = tabs[page]),
                  findChildIndexCallback: (key) {
                    final page = tabs.indexOf((key as ValueKey<int>).value);
                    return page < 0 ? null : page;
                  },
                  itemBuilder: (context, page) => _AlbumTabPage(
                    key: ValueKey(tabs[page]),
                    child: _buildTab(tabs[page]),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTab(int tab) {
    final id = "${widget.deviceCollection.id}:$tab";
    return GalleryBoundariesProvider(
      child: GalleryFilesState(
        child: SelectionState(
          selectedFiles: _selectedFiles,
          child: Stack(
            alignment: Alignment.bottomCenter,
            children: [
              Gallery(
                key: ValueKey("device_folder:$id"),
                // All at once: a part of the album says nothing about a tab.
                asyncLoader: (_, _, {limit, asc}) async {
                  final byTab = await _filesByTab(
                    (await _loadWholeAlbum()).files,
                  );
                  return FileLoadResult(byTab[tab] ?? [], false);
                },
                reloadEvent: Bus.instance.on<LocalPhotosUpdatedEvent>(),
                forceReloadEvents: [_ratingChanges.stream],
                removalEventTypes: const {
                  EventType.deletedFromDevice,
                  EventType.deletedFromEverywhere,
                  EventType.hide,
                },
                tagPrefix: "device_folder_files:$id",
                galleryType: GalleryType.localFolder,
                selectedFiles: _selectedFiles,
                header: !_isMemes && tab == kMediaAllTab
                    ? FolderSmartHeader(widget.deviceCollection.name)
                    : null,
                emptyState: Center(
                  child: Text(
                    context.strings.memesTabEmpty,
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
              FileSelectionOverlayBar(
                GalleryType.localFolder,
                _selectedFiles,
                handleBack: false,
              ),
            ],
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

/// Keeps a tab's gallery, and its scroll position, while another is open.
class _AlbumTabPage extends StatefulWidget {
  final Widget child;

  const _AlbumTabPage({required this.child, super.key});

  @override
  State<_AlbumTabPage> createState() => _AlbumTabPageState();
}

class _AlbumTabPageState extends State<_AlbumTabPage>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}
