import "package:ente_components/ente_components.dart";
import "package:ente_strings/ente_strings.dart";
import "package:flutter/material.dart";
import "package:photos/core/configuration.dart";
import "package:photos/core/error-reporting/app_errors.dart";
import "package:photos/db/device_files_db.dart";
import "package:photos/db/files_db.dart";
import "package:photos/models/device_collection.dart";
import "package:photos/models/file/file.dart";
import "package:photos/services/folders/clip_scoring.dart";
import "package:photos/services/folders/folder_classifier_service.dart";
import "package:photos/services/folders/folder_style_service.dart";
import "package:photos/services/memes/meme_classifier_service.dart";
import "package:photos/services/memes/meme_move_service.dart";
import "package:photos/ui/folders/app_snack_bar.dart";
import "package:photos/ui/folders/folder_emoji_icon.dart";
import "package:photos/ui/folders/folder_settings_sheet.dart";
import "package:photos/ui/viewer/file/thumbnail_widget.dart";
import "package:photos/utils/delete_file_util.dart";

/// Local gallery: asks for a new album and moves [files] into it.
/// Returns true when something was moved.
Future<bool> createAlbumWithFiles(
  BuildContext context,
  List<EnteFile> files,
) async {
  final local = files.where((f) => f.localID != null).toList();
  if (local.isEmpty) return false;
  final existing = await FilesDB.instance.getDeviceCollections();
  if (!context.mounted) return false;
  final name = await showFolderSettingsSheet(
    context,
    existingNames: {for (final c in existing) c.name},
  );
  if (name == null || !context.mounted) return false;
  return _moveInto(context, local, name);
}

/// Local gallery: lets the user pick an album (or make a new one) and moves
/// [files] into it. Returns true when something was moved.
Future<bool> moveFilesToAlbum(
  BuildContext context,
  List<EnteFile> files,
) async {
  final local = files.where((f) => f.localID != null).toList();
  if (local.isEmpty) return false;
  final collections =
      mergeSameNamedCollections(
        await FilesDB.instance.getDeviceCollections(
          includeCoverThumbnail: true,
        ),
      )..removeWhere(
        (c) => c.name.toLowerCase() == kUnsortedFolderName.toLowerCase(),
      );
  await FolderStyleService.instance.init();
  final pending = await FolderStyleService.instance.pendingFolders({
    for (final c in collections) c.name,
  });
  final names = <String>[...collections.map((c) => c.name), ...pending];
  if (!context.mounted) return false;
  final picked = await showModalBottomSheet<_Pick>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => DraggableScrollableSheet(
      expand: false,
      // Opens nearly full so a fling scrolls the list instead of first
      // growing the sheet; dragging down from the top closes it.
      initialChildSize: 0.85,
      minChildSize: 0.4,
      maxChildSize: 0.92,
      // Dragging the list down from its top shrinks and closes the sheet.
      builder: (context, controller) => _AlbumPickerSheet(
        collections: collections,
        pending: pending,
        controller: controller,
      ),
    ),
  );
  if (picked == null || !context.mounted) return false;
  if (picked.createNew) {
    final name = await showFolderSettingsSheet(
      context,
      existingNames: names.toSet(),
    );
    if (name == null || !context.mounted) return false;
    return _moveInto(context, local, name);
  }
  return _moveInto(context, local, picked.name!);
}

Future<bool> _moveInto(
  BuildContext context,
  List<EnteFile> files,
  String name,
) async {
  final messenger = ScaffoldMessenger.of(context);
  final strings = context.strings;
  final mover = MemeMoveService.instance;
  final members = await localIdsInDeviceFolder(name);
  final toMove = files.where((f) => !members.contains(f.localID)).toList();
  final target = await mover.relativePathForFolder(name, members);
  final result = toMove.isEmpty
      ? const MemeMoveResult(0, 0, null)
      : await mover.moveToFolder(toMove, target);
  if (result.moved > 0) {
    // Moving by hand is a "yes" for the album's (or the memes) classifier.
    if (name.toLowerCase() == kMemesFolderName.toLowerCase()) {
      await MemeClassifierService.instance.recordFeedback(
        memes: result.movedOf(toMove),
      );
    } else {
      await FolderClassifierService.instance.recordFeedback(
        name,
        yes: result.movedOf(toMove),
      );
    }
  }
  showAlbumMoveResult(
    messenger,
    strings,
    name: name,
    moved: result.moved,
    alreadyThere: files.length - toMove.length,
    failed: result.failed,
    onUndo: result.batch == null ? null : () => mover.undo(result.batch!.id),
  );
  return result.moved > 0;
}

class _Pick {
  final String? name;
  final bool createNew;

  const _Pick.album(this.name) : createNew = false;
  const _Pick.create() : name = null, createNew = true;
}

class _AlbumPickerSheet extends StatelessWidget {
  final List<DeviceCollection> collections;
  final List<String> pending;
  final ScrollController controller;

  const _AlbumPickerSheet({
    required this.collections,
    required this.pending,
    required this.controller,
  });

  @override
  Widget build(BuildContext context) {
    final strings = context.strings;
    final colors = context.componentColors;
    final styles = FolderStyleService.instance;
    // "New album" first, then pinned albums in the user's order, then the
    // rest by name; empty albums made in the app are listed like the others.
    final pinOrder = styles.pinnedKeys;
    int rank(String name) {
      final i = pinOrder.indexOf(name.toLowerCase());
      return i < 0 ? pinOrder.length : i;
    }

    final entries =
        <(String, EnteFile?, int)>[
          for (final name in pending) (name, null, 0),
          for (final c in collections) (c.name, c.thumbnail, c.count),
        ]..sort((a, b) {
          final r = rank(a.$1).compareTo(rank(b.$1));
          return r != 0 ? r : a.$1.toLowerCase().compareTo(b.$1.toLowerCase());
        });
    Widget leading(String name, EnteFile? thumb) {
      final style = styles.styleOf(name);
      final Widget child;
      if (style?.hasIcon == true || thumb == null) {
        child = FolderEmojiIcon.forStyle(style, size: 44);
      } else {
        child = SizedBox(
          width: 44,
          height: 44,
          child: ThumbnailWidget(thumb, shouldShowSyncStatus: false),
        );
      }
      return ClipRRect(borderRadius: BorderRadius.circular(10), child: child);
    }

    return ListView(
      controller: controller,
      // Keep the last album above Android's navigation buttons.
      padding: EdgeInsets.only(
        bottom: MediaQuery.viewPaddingOf(context).bottom + 24,
      ),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: Text(
            strings.albumMoveTo,
            style: TextStyles.h2.copyWith(color: colors.textBase),
          ),
        ),
        ListTile(
          leading: Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: colors.fillLight,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(Icons.add_rounded, color: colors.textLight),
          ),
          title: Text(strings.folderNew),
          onTap: () => Navigator.of(context).pop(const _Pick.create()),
        ),
        for (final (name, thumb, count) in entries)
          ListTile(
            leading: leading(name, thumb),
            title: Text(name),
            subtitle: Text(strings.itemCount(count: count)),
            trailing: styles.isPinned(name)
                ? Icon(
                    Icons.push_pin_rounded,
                    size: 18,
                    color: colors.textLight,
                  )
                : null,
            onTap: () => Navigator.of(context).pop(_Pick.album(name)),
          ),
      ],
    );
  }
}

/// One clear message after moving photos into an album: added (one or
/// many), already there, partly both, plus how many failed.
void showAlbumMoveResult(
  ScaffoldMessengerState messenger,
  StringsLocalizations strings, {
  required String name,
  required int moved,
  required int alreadyThere,
  int failed = 0,
  VoidCallback? onUndo,
}) {
  final String text;
  final IconData icon;
  if (moved > 0 && alreadyThere > 0) {
    text = strings.albumAddedPartly(
      name: name,
      moved: moved,
      already: alreadyThere,
    );
    icon = Icons.check_circle_rounded;
  } else if (moved > 1) {
    text = strings.albumAddedMany(name: name, count: moved);
    icon = Icons.check_circle_rounded;
  } else if (moved == 1) {
    text = strings.albumAddedOne(name: name);
    icon = Icons.check_circle_rounded;
  } else if (alreadyThere > 1) {
    text = strings.albumAlreadyMany(name: name);
    icon = Icons.info_rounded;
  } else if (alreadyThere == 1) {
    text = strings.albumAlreadyOne(name: name);
    icon = Icons.info_rounded;
  } else {
    text = withRecentError(strings.memesMoveFailed(count: failed));
    icon = Icons.error_rounded;
  }
  final full = failed > 0 && (moved > 0 || alreadyThere > 0)
      ? "$text. ${withRecentError(strings.memesMoveFailed(count: failed))}"
      : text;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      appSnackBar(
        icon: icon,
        content: Text(full),
        action: onUndo == null
            ? null
            : SnackBarAction(label: strings.undo, onPressed: onUndo),
      ),
    );
}

enum _DeleteChoice { albumOnly, withPhotos }

/// Deletes a local album. The user chooses: keep the photos (they move to
/// the hidden `Pictures/Без альбома` folder and stay in the timeline) or
/// delete them from the phone too. Returns true when the album is gone.
Future<bool> deleteLocalAlbum(
  BuildContext context,
  DeviceCollection collection,
) async {
  final strings = context.strings;
  final styles = FolderStyleService.instance;
  final lower = collection.name.toLowerCase();
  final resolved = mergeSameNamedCollections(
    await FilesDB.instance.getDeviceCollections(),
  ).where((c) => c.name.toLowerCase() == lower).firstOrNull;
  final files = resolved == null
      ? <EnteFile>[]
      : (await FilesDB.instance.getFilesInDeviceCollection(
          resolved,
          Configuration.instance.getUserID(),
          0,
          DateTime(2200).microsecondsSinceEpoch,
        )).files.where((f) => f.localID != null).toList();
  if (!context.mounted) return false;

  final messenger = ScaffoldMessenger.of(context);
  if (files.isEmpty) {
    await styles.forgetFolder(collection.name);
    messenger.showSnackBar(
      appSnackBar(
        icon: Icons.delete_outline_rounded,
        content: Text(strings.albumDeleted(name: collection.name)),
      ),
    );
    return true;
  }

  final choice = await showModalBottomSheet<_DeleteChoice>(
    context: context,
    showDragHandle: true,
    useSafeArea: true,
    builder: (sheetContext) {
      final colors = sheetContext.componentColors;
      final danger = Theme.of(sheetContext).colorScheme.error;
      return SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
                child: Text(
                  strings.albumDeleteTitle(name: collection.name),
                  style: TextStyles.h2.copyWith(color: colors.textBase),
                ),
              ),
              ListTile(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
                leading: const Icon(Icons.folder_off_outlined),
                title: Text(strings.albumDeleteKeepPhotos),
                subtitle: Text(strings.albumDeleteKeepPhotosHint),
                onTap: () =>
                    Navigator.of(sheetContext).pop(_DeleteChoice.albumOnly),
              ),
              const SizedBox(height: 4),
              ListTile(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
                iconColor: danger,
                textColor: danger,
                leading: const Icon(Icons.delete_outline_rounded),
                title: Text(strings.albumDeleteWithPhotos(count: files.length)),
                subtitle: Text(strings.albumDeleteWithPhotosHint),
                onTap: () =>
                    Navigator.of(sheetContext).pop(_DeleteChoice.withPhotos),
              ),
              const SizedBox(height: 4),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () => Navigator.of(sheetContext).pop(),
                  child: Text(strings.cancel),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
  if (choice == null || !context.mounted) return false;

  if (choice == _DeleteChoice.withPhotos) {
    final deleted = await deleteFilesOnDeviceOnly(context, files);
    if (deleted.isEmpty) return false;
    await styles.forgetFolder(collection.name);
    messenger.showSnackBar(
      appSnackBar(
        icon: Icons.delete_outline_rounded,
        content: Text(strings.albumDeleted(name: collection.name)),
      ),
    );
    return true;
  }

  final mover = MemeMoveService.instance;
  final result = await mover.moveToFolder(
    files,
    "Pictures/$kUnsortedFolderName/",
  );
  if (result.moved == 0) {
    messenger.showSnackBar(
      appSnackBar(
        icon: Icons.error_rounded,
        content: Text(
          withRecentError(strings.memesMoveFailed(count: result.failed)),
        ),
      ),
    );
    return false;
  }
  final style = await styles.getStyle(collection.name);
  final wasPinned = styles.isPinned(collection.name);
  await styles.forgetFolder(collection.name);
  final batch = result.batch;
  final text = strings.albumDeleted(name: collection.name);
  messenger.showSnackBar(
    appSnackBar(
      icon: Icons.delete_outline_rounded,
      content: Text(
        result.failed > 0
            ? "$text. ${withRecentError(strings.memesMoveFailed(count: result.failed))}"
            : text,
      ),
      action: batch == null
          ? null
          : SnackBarAction(
              label: strings.undo,
              onPressed: () async {
                await mover.undo(batch.id);
                await styles.setStyle(collection.name, style);
                if (wasPinned) await styles.setPinned(collection.name, true);
              },
            ),
    ),
  );
  return true;
}
