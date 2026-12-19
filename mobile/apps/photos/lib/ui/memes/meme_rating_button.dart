import "dart:async";
import "package:ente_components/ente_components.dart";
import "package:ente_strings/ente_strings.dart";
import "package:flutter/material.dart";
import "package:flutter/services.dart";
import "package:photos/models/file/file.dart";
import "package:photos/services/memes/meme_rating_service.dart";
import "package:photos/ui/memes/meme_rating_colors.dart";
import "package:photos/ui/memes/meme_rating_page.dart";

/// Viewer bottom-bar button for pictures in the memes album: an empty star
/// when unrated, the star with the number when rated. Hidden otherwise.
class MemeRatingButton extends StatefulWidget {
  final EnteFile file;

  const MemeRatingButton(this.file, {super.key});

  @override
  State<MemeRatingButton> createState() => _MemeRatingButtonState();
}

class _MemeRatingButtonState extends State<MemeRatingButton> {
  final _service = MemeRatingService.instance;
  bool _isMeme = false;
  int? _rating;

  @override
  void initState() {
    super.initState();
    _service.revision.addListener(_refresh);
    _refresh();
  }

  @override
  void didUpdateWidget(MemeRatingButton old) {
    super.didUpdateWidget(old);
    if (old.file.localID != widget.file.localID) _refresh();
  }

  @override
  void dispose() {
    _service.revision.removeListener(_refresh);
    super.dispose();
  }

  Future<void> _refresh() async {
    final isMeme = await _service.isMeme(widget.file);
    final rating = isMeme
        ? await _service.ratingOf(widget.file.localID!)
        : null;
    if (mounted) {
      setState(() {
        _isMeme = isMeme;
        _rating = rating;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_isMeme) return const SizedBox.shrink();
    final rating = _rating;
    return Tooltip(
      message: context.strings.memesRating,
      child: Padding(
        padding: const EdgeInsets.only(top: 12),
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: () => showMemeRatingSheet(context, widget.file),
          child: Container(
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: rating == null
                ? null
                : BoxDecoration(
                    color: memeRatingColor(rating).withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(20),
                  ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  rating == null
                      ? Icons.star_outline_rounded
                      : rating == kMemeImportant
                      ? kMemeImportantIcon
                      : Icons.star_rounded,
                  color: rating == null
                      ? Colors.white
                      : memeRatingColor(rating),
                  size: 24,
                ),
                if (rating != null && rating != kMemeImportant) ...[
                  const SizedBox(width: 4),
                  Text(
                    "$rating",
                    style: TextStyle(
                      color: memeRatingColor(rating),
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Small sheet to set or clear one meme's rating.
Future<void> showMemeRatingSheet(BuildContext context, EnteFile file) async {
  final service = MemeRatingService.instance;
  final current = await service.ratingOf(file.localID!);
  if (!context.mounted) return;
  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) {
      final strings = sheetContext.strings;
      final colors = sheetContext.componentColors;
      return SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                strings.memesRating,
                style: TextStyles.h2.copyWith(color: colors.textBase),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  for (var r = 1; r <= 5; r++) ...[
                    if (r > 1) const SizedBox(width: 8),
                    Expanded(
                      child: Material(
                        color: current == r
                            ? memeRatingColor(r)
                            : memeRatingColor(r).withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(14),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(14),
                          onTap: () async {
                            unawaited(HapticFeedback.selectionClick());
                            await service.setRating(file.localID!, r);
                            if (sheetContext.mounted) {
                              Navigator.of(sheetContext).pop();
                            }
                          },
                          child: SizedBox(
                            height: 54,
                            child: Center(
                              child: Text(
                                "$r ★",
                                style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700,
                                  color: current == r
                                      ? Colors.black
                                      : memeRatingColor(r),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 8),
              ImportantChatsButton(
                selected: current == kMemeImportant,
                onTap: () async {
                  unawaited(HapticFeedback.selectionClick());
                  await service.setRating(file.localID!, kMemeImportant);
                  if (sheetContext.mounted) Navigator.of(sheetContext).pop();
                },
              ),
              if (current != null) ...[
                const SizedBox(height: 8),
                TextButton(
                  onPressed: () async {
                    await service.setRating(file.localID!, null);
                    if (sheetContext.mounted) Navigator.of(sheetContext).pop();
                  },
                  child: Text(strings.memesRatingRemove),
                ),
              ],
            ],
          ),
        ),
      );
    },
  );
}
