import "package:ente_components/ente_components.dart";
import "package:ente_pure_utils/ente_pure_utils.dart";
import "package:ente_strings/ente_strings.dart";
import "package:flutter/material.dart";
import "package:photos/services/folders/folder_style_service.dart";
import "package:photos/services/memes/meme_classifier_service.dart";
import "package:photos/ui/folders/folder_collect_page.dart";
import "package:photos/ui/folders/folder_emoji_icon.dart";
import "package:photos/ui/folders/folder_settings_sheet.dart";
import "package:photos/ui/folders/magic_collect_button.dart";
import "package:photos/ui/memes/meme_preview_page.dart";

/// Compact strip at the top of a folder: its icon, what it collects, and
/// the Collect / settings buttons.
class FolderSmartHeader extends StatelessWidget {
  final String folderName;

  const FolderSmartHeader(this.folderName, {super.key});

  bool get _isMemes =>
      folderName.toLowerCase() == kMemesFolderName.toLowerCase();

  @override
  Widget build(BuildContext context) {
    final strings = context.strings;
    final colors = context.componentColors;
    return ValueListenableBuilder<int>(
      valueListenable: FolderStyleService.instance.revision,
      builder: (context, _, _) {
        final style = FolderStyleService.instance.styleOf(folderName);
        if (!_isMemes && style?.aiEnabled != true) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 4, 4),
            child: Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: () => _openSettings(context),
                icon: Icon(
                  Icons.tune_rounded,
                  size: 18,
                  color: colors.textLight,
                ),
                label: Text(
                  strings.folderSettings,
                  style: TextStyles.mini.copyWith(color: colors.textLight),
                ),
              ),
            ),
          );
        }
        final prompt = style?.prompt ?? "";
        final description = _isMemes
            ? strings.memesTitle
            : prompt.isNotEmpty
            ? prompt
            : strings.folderNoPrompt;
        return Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
          child: Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: style?.hasIcon == true
                  ? style!.colorOrDefault.withValues(alpha: 0.16)
                  : colors.fillLight,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Row(
              children: [
                GestureDetector(
                  onTap: () => _openSettings(context),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: FolderEmojiIcon.forStyle(style, size: 44),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: GestureDetector(
                    onTap: () => _openSettings(context),
                    child: Text(
                      description,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyles.mini.copyWith(
                        color: prompt.isEmpty && !_isMemes
                            ? colors.textLight
                            : colors.textBase,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                MagicCollectButton(
                  label: strings.folderCollect,
                  onTap: () => _collect(context),
                ),
                IconButton(
                  tooltip: strings.folderSettings,
                  onPressed: () => _openSettings(context),
                  icon: const Icon(Icons.tune_rounded),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _openSettings(BuildContext context) =>
      showFolderSettingsSheet(context, folderName: folderName);

  Future<void> _collect(BuildContext context) => routeToPage(
    context,
    _isMemes ? const MemePreviewPage() : FolderCollectPage(folderName),
  );
}
