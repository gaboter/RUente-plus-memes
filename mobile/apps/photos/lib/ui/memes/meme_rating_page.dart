import "dart:async";
import "dart:io";

import "package:ente_strings/ente_strings.dart";
import "package:flutter/material.dart";
import "package:flutter/services.dart";
import "package:photos/models/file/file.dart";
import "package:photos/module/download/file.dart";
import "package:photos/services/memes/meme_classifier_service.dart";
import "package:photos/services/memes/meme_move_service.dart";
import "package:photos/services/memes/meme_rating_service.dart";
import "package:photos/ui/folders/app_snack_bar.dart";
import "package:photos/ui/memes/meme_rating_colors.dart";
import "package:photos/ui/viewer/file/thumbnail_widget.dart";
import "package:photos/utils/delete_file_util.dart";

/// Rate memes one by one: the meme fills the screen, 1–5 below. A tap
/// rates it and slides in the next one; "Previous" goes back to re-rate.
/// Only unrated memes, in random order.
class MemeRatingPage extends StatefulWidget {
  const MemeRatingPage({super.key});

  @override
  State<MemeRatingPage> createState() => _MemeRatingPageState();
}

class _MemeRatingPageState extends State<MemeRatingPage> {
  final _service = MemeRatingService.instance;
  List<EnteFile>? _queue;
  Map<String, int> _ratings = {};
  int _index = 0;
  bool _forward = true;
  bool _allRated = false;

  @override
  void initState() {
    super.initState();
    _load(onlyUnrated: true);
  }

  Future<void> _load({required bool onlyUnrated}) async {
    final files = await _service.memeFiles();
    final ratings = await _service.all();
    // Random order, so each session brings different memes.
    final queue =
        (onlyUnrated
              ? files.where((f) => !ratings.containsKey(f.localID)).toList()
              : List.of(files))
          ..shuffle();
    if (!mounted) return;
    setState(() {
      _ratings = ratings;
      _allRated = files.isNotEmpty && queue.isEmpty;
      _queue = queue;
      _index = 0;
      _forward = true;
    });
  }

  Future<void> _rate(int rating) async {
    final queue = _queue!;
    final file = queue[_index];
    unawaited(HapticFeedback.selectionClick());
    await _service.setRating(file.localID!, rating);
    if (!mounted) return;
    setState(() {
      _ratings[file.localID!] = rating;
      _forward = true;
      _index++;
    });
  }

  void _skip() {
    setState(() {
      _forward = true;
      _index++;
    });
  }

  /// Deletes the current picture from the phone (Android asks to confirm).
  Future<void> _delete() async {
    final queue = _queue!;
    final file = queue[_index];
    final deleted = await deleteFilesOnDeviceOnly(context, [file]);
    if (deleted.isEmpty || !mounted) return;
    await _service.setRating(file.localID!, null);
    setState(() {
      queue.remove(file);
      _forward = true;
    });
  }

  /// Takes the current picture out of the memes album (it slipped in by
  /// mistake), teaches the meme classifier, and shows the next one.
  Future<void> _notAMeme() async {
    final queue = _queue!;
    final file = queue[_index];
    final messenger = ScaffoldMessenger.of(context);
    final strings = context.strings;
    unawaited(HapticFeedback.mediumImpact());
    setState(() {
      queue.removeAt(_index);
      _forward = true;
    });
    final result = await MemeMoveService.instance.moveOutOfMemes([file]);
    await _service.setRating(file.localID!, null);
    await MemeClassifierService.instance.recordFeedback(notMemes: [file]);
    final batch = result.batch;
    messenger.showSnackBar(
      appSnackBar(
        icon: result.moved > 0 ? Icons.remove_circle_outline : Icons.error,
        content: Text(
          result.moved > 0
              ? strings.memesRemovedFromMemes
              : strings.memesMoveFailed(count: result.failed),
        ),
        action: batch == null
            ? null
            : SnackBarAction(
                label: strings.undo,
                onPressed: () async {
                  await MemeMoveService.instance.undo(batch.id);
                  if (!mounted) return;
                  setState(() => queue.insert(_index, file));
                },
              ),
      ),
    );
  }

  void _back() {
    if (_index == 0) return;
    setState(() {
      _forward = false;
      _index--;
    });
  }

  @override
  Widget build(BuildContext context) {
    final strings = context.strings;
    final queue = _queue;
    final done = queue != null && _index >= queue.length;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(strings.memesRate),
        actions: [
          if (queue != null && queue.isNotEmpty)
            Center(
              child: Padding(
                padding: const EdgeInsets.only(right: 4),
                child: Text(
                  strings.memesRateProgress(
                    done: _index.clamp(0, queue.length),
                    total: queue.length,
                  ),
                  style: const TextStyle(color: Colors.white70),
                ),
              ),
            ),
          IconButton(
            tooltip: strings.memesRateBack,
            onPressed: _index > 0 ? _back : null,
            icon: const Icon(Icons.undo_rounded),
            color: Colors.white,
            disabledColor: Colors.white24,
          ),
          if (queue != null && !done)
            PopupMenuButton<String>(
              icon: const Icon(Icons.more_vert_rounded, color: Colors.white),
              onSelected: (value) {
                if (value == "not_meme") _notAMeme();
                if (value == "delete") _delete();
              },
              itemBuilder: (context) => [
                PopupMenuItem(
                  value: "not_meme",
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.remove_circle_outline_rounded),
                    title: Text(strings.memesNotAMeme),
                  ),
                ),
                PopupMenuItem(
                  value: "delete",
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    iconColor: Theme.of(context).colorScheme.error,
                    textColor: Theme.of(context).colorScheme.error,
                    leading: const Icon(Icons.delete_outline_rounded),
                    title: Text(strings.memesDeletePicture),
                  ),
                ),
              ],
            ),
        ],
      ),
      body: queue == null
          ? const Center(child: CircularProgressIndicator())
          : queue.isEmpty || done
          ? _finished(context, queue.isEmpty && !_allRated)
          : Column(
              children: [
                Expanded(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 260),
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeInCubic,
                    transitionBuilder: (child, animation) {
                      final incoming =
                          child.key == ValueKey(queue[_index].localID);
                      final dx = (_forward ? 1.0 : -1.0) * (incoming ? 1 : -1);
                      return SlideTransition(
                        position: Tween(
                          begin: Offset(dx * 0.35, 0),
                          end: Offset.zero,
                        ).animate(animation),
                        child: FadeTransition(opacity: animation, child: child),
                      );
                    },
                    child: _MemeImage(
                      queue[_index],
                      key: ValueKey(queue[_index].localID),
                    ),
                  ),
                ),
                if (_index + 1 < queue.length)
                  // Warm up the next picture.
                  Offstage(child: _MemeImage(queue[_index + 1])),
                _RatingBar(
                  current: _ratings[queue[_index].localID],
                  onRate: _rate,
                  onSkip: _skip,
                ),
              ],
            ),
    );
  }

  Widget _finished(BuildContext context, bool empty) {
    final strings = context.strings;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              empty ? strings.memesRateEmpty : strings.memesRateDone,
              style: const TextStyle(color: Colors.white, fontSize: 18),
              textAlign: TextAlign.center,
            ),
            if (!empty) ...[
              const SizedBox(height: 20),
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white,
                  side: const BorderSide(color: Colors.white38),
                ),
                onPressed: () => _load(onlyUnrated: false),
                child: Text(strings.memesRateAll),
              ),
              if (_index > 0) ...[
                const SizedBox(height: 8),
                TextButton(
                  onPressed: _back,
                  child: Text(
                    strings.memesRateBack,
                    style: const TextStyle(color: Colors.white70),
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

class _MemeImage extends StatefulWidget {
  final EnteFile file;

  const _MemeImage(this.file, {super.key});

  @override
  State<_MemeImage> createState() => _MemeImageState();
}

class _MemeImageState extends State<_MemeImage> {
  late final Future<File?> _file = getFile(widget.file);

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<File?>(
      future: _file,
      builder: (context, snapshot) {
        final file = snapshot.data;
        if (file == null) {
          return Center(
            child: SizedBox.square(
              dimension: 220,
              child: ThumbnailWidget(widget.file, fit: BoxFit.contain),
            ),
          );
        }
        return Image.file(
          file,
          fit: BoxFit.contain,
          width: double.infinity,
          height: double.infinity,
          gaplessPlayback: true,
        );
      },
    );
  }
}

class _RatingBar extends StatelessWidget {
  final int? current;
  final ValueChanged<int> onRate;
  final VoidCallback onSkip;

  const _RatingBar({
    required this.current,
    required this.onRate,
    required this.onSkip,
  });

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                for (var r = 1; r <= 5; r++) ...[
                  if (r > 1) const SizedBox(width: 8),
                  Expanded(
                    child: _RatingButton(
                      rating: r,
                      selected: current == r,
                      onTap: () => onRate(r),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: ImportantChatsButton(
                    selected: current == kMemeImportant,
                    onTap: () => onRate(kMemeImportant),
                  ),
                ),
                const SizedBox(width: 8),
                _SkipButton(onTap: onSkip),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _RatingButton extends StatelessWidget {
  final int rating;
  final bool selected;
  final VoidCallback onTap;

  const _RatingButton({
    required this.rating,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = memeRatingColor(rating);
    return Material(
      color: selected ? color : color.withValues(alpha: 0.14),
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: SizedBox(
          height: 60,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                "$rating",
                style: TextStyle(
                  color: selected ? Colors.black : color,
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Icon(
                Icons.star_rounded,
                size: 14,
                color: selected ? Colors.black54 : color.withValues(alpha: 0.7),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Wide button for the "important chats" category (not a score).
class ImportantChatsButton extends StatelessWidget {
  final bool selected;
  final VoidCallback onTap;

  const ImportantChatsButton({
    required this.selected,
    required this.onTap,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final color = memeRatingColor(kMemeImportant);
    return Material(
      color: selected ? color : color.withValues(alpha: 0.14),
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: SizedBox(
          height: 48,
          width: double.infinity,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                kMemeImportantIcon,
                size: 20,
                color: selected ? Colors.black : color,
              ),
              const SizedBox(width: 8),
              Text(
                context.strings.memesImportantChats,
                style: TextStyle(
                  color: selected ? Colors.black : color,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SkipButton extends StatelessWidget {
  final VoidCallback onTap;

  const _SkipButton({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: SizedBox(
          height: 48,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  context.strings.memesSkip,
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(width: 4),
                const Icon(
                  Icons.skip_next_rounded,
                  size: 22,
                  color: Colors.white70,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
