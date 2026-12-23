import "package:ente_components/ente_components.dart";
import "package:ente_strings/ente_strings.dart";
import "package:flutter/material.dart";
import "package:logging/logging.dart";
import "package:photos/core/error-reporting/app_errors.dart";
import "package:photos/services/folders/clip_scoring.dart";
import "package:photos/services/folders/folder_classifier_service.dart";
import "package:photos/services/machine_learning/ml_exceptions.dart";
import "package:photos/services/memes/meme_move_service.dart";
import "package:photos/ui/folders/album_actions.dart";
import "package:photos/ui/folders/app_snack_bar.dart";
import "package:photos/ui/viewer/file/thumbnail_widget.dart";

/// Shows photos that look like they belong in [folderName] with checkboxes;
/// the ticked ones are moved there. Ticks and unticks train the folder.
class FolderCollectPage extends StatefulWidget {
  final String folderName;

  const FolderCollectPage(this.folderName, {super.key});

  @override
  State<FolderCollectPage> createState() => _FolderCollectPageState();
}

class _FolderCollectPageState extends State<FolderCollectPage> {
  final _logger = Logger("FolderCollectPage");
  List<FolderCandidate>? _candidates;
  final Set<int> _unchecked = {};
  String? _message;
  bool _isMoving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final candidates = await FolderClassifierService.instance.findCandidates(
        widget.folderName,
      );
      if (mounted) setState(() => _candidates = candidates);
    } on ModelsNotDownloadedException {
      if (mounted) setState(() => _message = context.strings.memesNeedIndexing);
    } on FolderHasNothingToMatchException {
      if (mounted) {
        setState(() => _message = context.strings.folderNothingToMatch);
      }
    } catch (e, s) {
      _logger.severe("Failed to find candidates", e, s);
      if (mounted) {
        setState(
          () => _message = withErrorCode(context.strings.somethingWentWrong, e),
        );
      }
    }
  }

  int get _selectedCount => (_candidates?.length ?? 0) - _unchecked.length;

  Future<void> _move() async {
    final candidates = _candidates;
    if (candidates == null || _isMoving) return;
    setState(() => _isMoving = true);
    final selected = [
      for (final (i, c) in candidates.indexed)
        if (!_unchecked.contains(i)) c.file,
    ];
    final rejected = [
      for (final (i, c) in candidates.indexed)
        if (_unchecked.contains(i)) c.file,
    ];
    final messenger = ScaffoldMessenger.of(context);
    final strings = context.strings;
    final mover = MemeMoveService.instance;
    try {
      final target = await mover.relativePathForFolder(
        widget.folderName,
        await localIdsInDeviceFolder(widget.folderName),
      );
      final result = await mover.moveToFolder(selected, target);
      await FolderClassifierService.instance.recordFeedback(
        widget.folderName,
        yes: result.movedOf(selected),
        // Nothing moved: the user backed out, so the unticked ones are not
        // an answer either.
        no: result.moved > 0 ? rejected : const [],
      );
      final batch = result.batch;
      showAlbumMoveResult(
        messenger,
        strings,
        name: widget.folderName,
        moved: result.moved,
        alreadyThere: 0,
        failed: result.failed,
        onUndo: batch == null
            ? null
            : () async {
                final restored = await mover.undo(batch.id);
                messenger.showSnackBar(
                  appSnackBar(
                    content: Text(strings.memesUndone(count: restored)),
                  ),
                );
              },
      );
      if (mounted) Navigator.of(context).pop(result.moved);
    } catch (e, s) {
      _logger.severe("Failed to move into ${widget.folderName}", e, s);
      if (mounted) setState(() => _isMoving = false);
      messenger.showSnackBar(
        appSnackBar(
          content: Text(withErrorCode(strings.somethingWentWrong, e)),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = context.strings;
    final candidates = _candidates;
    return Scaffold(
      appBar: AppBar(
        title: Text(strings.folderCollectTitle(name: widget.folderName)),
        actions: [
          if (candidates != null && candidates.isNotEmpty)
            TextButton(
              onPressed: () => setState(() {
                if (_unchecked.isEmpty) {
                  _unchecked.addAll(List.generate(candidates.length, (i) => i));
                } else {
                  _unchecked.clear();
                }
              }),
              child: Text(
                _unchecked.isEmpty ? strings.deselectAll : strings.selectAll,
              ),
            ),
        ],
      ),
      body: _buildBody(context),
    );
  }

  Widget _buildBody(BuildContext context) {
    final strings = context.strings;
    final colors = context.componentColors;
    if (_message != null) return _centered(_message!);
    final candidates = _candidates;
    if (candidates == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (candidates.isEmpty) return _centered(strings.folderNoneFound);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Text(
            strings.folderFoundCount(count: candidates.length),
            style: TextStyles.body.copyWith(color: colors.textLight),
          ),
        ),
        Expanded(
          child: GridView.builder(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              mainAxisSpacing: 4,
              crossAxisSpacing: 4,
            ),
            itemCount: candidates.length,
            itemBuilder: (context, index) {
              final checked = !_unchecked.contains(index);
              return GestureDetector(
                onTap: () => setState(() {
                  checked ? _unchecked.add(index) : _unchecked.remove(index);
                }),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ThumbnailWidget(candidates[index].file),
                    if (!checked)
                      Container(color: Colors.black.withValues(alpha: 0.55)),
                    Positioned(
                      top: 6,
                      right: 6,
                      child: Icon(
                        checked
                            ? Icons.check_circle
                            : Icons.radio_button_unchecked,
                        color: checked ? colors.green : Colors.white70,
                        size: 26,
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: ButtonComponent(
              label: strings.folderMoveSelected(count: _selectedCount),
              isDisabled: _selectedCount == 0 || _isMoving,
              isBusy: _isMoving,
              shouldSurfaceExecutionStates: false,
              onTap: _move,
            ),
          ),
        ),
      ],
    );
  }

  Widget _centered(String text) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: SelectableText(text, textAlign: TextAlign.center),
    ),
  );
}
