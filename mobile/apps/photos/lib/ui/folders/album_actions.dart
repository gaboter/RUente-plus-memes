import "package:ente_components/ente_components.dart";
import "package:ente_strings/ente_strings.dart";
import "package:flutter/material.dart";
import "package:photos/db/device_files_db.dart";
import "package:photos/db/files_db.dart";
import "package:photos/models/device_collection.dart";
import "package:photos/models/file/file.dart";
import "package:photos/services/folders/clip_scoring.dart";
import "package:photos/services/folders/folder_classifier_service.dart";
import "package:photos/services/folders/folder_style_service.dart";
import "package:photos/services/memes/meme_classifier_service.dart";
import "package:photos/services/memes/meme_move_service.dart";
import "package:photos/ui/folders/folder_emoji_icon.dart";
import "package:photos/ui/folders/folder_settings_sheet.dart";
import "package:photos/ui/viewer/file/thumbnail_widget.dart";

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
  final collections = await FilesDB.instance.getDeviceCollections(
    includeCoverThumbnail: true,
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
    builder: (_) =>
        _AlbumPickerSheet(collections: collections, pending: pending),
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
      await MemeClassifierService.instance.recordFeedback(memes: toMove);
    } else {
      await FolderClassifierService.instance.recordFeedback(name, yes: toMove);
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

  const _AlbumPickerSheet({required this.collections, required this.pending});

  @override
  Widget build(BuildContext context) {
    final strings = context.strings;
    final colors = context.componentColors;
    final sorted = [...collections]
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final styles = FolderStyleService.instance;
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

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.8,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text(
              strings.albumMoveTo,
              style: TextStyles.h2.copyWith(color: colors.textBase),
            ),
          ),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.only(bottom: 16),
              children: [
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
                for (final name in pending)
                  ListTile(
                    leading: leading(name, null),
                    title: Text(name),
                    subtitle: Text(strings.itemCount(count: 0)),
                    onTap: () => Navigator.of(context).pop(_Pick.album(name)),
                  ),
                for (final c in sorted)
                  ListTile(
                    leading: leading(c.name, c.thumbnail),
                    title: Text(c.name),
                    subtitle: Text(strings.itemCount(count: c.count)),
                    onTap: () => Navigator.of(context).pop(_Pick.album(c.name)),
                  ),
              ],
            ),
          ),
        ],
      ),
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
    text = strings.memesMoveFailed(count: failed);
    icon = Icons.error_rounded;
  }
  final full = failed > 0 && (moved > 0 || alreadyThere > 0)
      ? "$text. ${strings.memesMoveFailed(count: failed)}"
      : text;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Row(
          children: [
            Icon(icon, color: Colors.white, size: 20),
            const SizedBox(width: 12),
            Expanded(child: Text(full)),
          ],
        ),
        action: onUndo == null
            ? null
            : SnackBarAction(label: strings.undo, onPressed: onUndo),
      ),
    );
}
