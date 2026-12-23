import "package:ente_components/ente_components.dart";
import "package:ente_strings/ente_strings.dart";
import "package:flutter/material.dart";
import "package:logging/logging.dart";
import "package:photos/core/error-reporting/app_errors.dart";
import "package:photos/models/file/file.dart";
import "package:photos/services/machine_learning/ml_exceptions.dart";
import "package:photos/services/memes/meme_classifier_service.dart";
import "package:photos/services/memes/meme_move_service.dart";
import "package:photos/ui/folders/app_snack_bar.dart";
import "package:photos/ui/viewer/file/thumbnail_widget.dart";

/// Shows detected memes with checkboxes; the ticked ones are moved to
/// Pictures/Memes. Ticked and unticked photos become training answers.
class MemePreviewPage extends StatefulWidget {
  const MemePreviewPage({super.key});

  @override
  State<MemePreviewPage> createState() => _MemePreviewPageState();
}

class _MemePreviewPageState extends State<MemePreviewPage> {
  final _logger = Logger("MemePreviewPage");
  List<MemeCandidate>? _candidates;
  final Set<int> _unchecked = {};
  bool _needsModels = false;
  String? _error;
  bool _isMoving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    await MemeMoveService.instance.importNotificationInbox();
    try {
      final candidates = await MemeClassifierService.instance.findMemes();
      if (mounted) setState(() => _candidates = candidates);
    } on ModelsNotDownloadedException {
      if (mounted) setState(() => _needsModels = true);
    } catch (e, s) {
      _logger.severe("Failed to find memes", e, s);
      if (mounted) {
        setState(
          () => _error = withErrorCode(context.strings.somethingWentWrong, e),
        );
      }
    }
  }

  int get _selectedCount => (_candidates?.length ?? 0) - _unchecked.length;

  Future<void> _move() async {
    final candidates = _candidates;
    if (candidates == null || _isMoving) return;
    setState(() => _isMoving = true);
    final selected = <MemeCandidate>[];
    final rejected = <MemeCandidate>[];
    for (final (index, candidate) in candidates.indexed) {
      (_unchecked.contains(index) ? rejected : selected).add(candidate);
    }
    final messenger = ScaffoldMessenger.of(context);
    final strings = context.strings;
    try {
      final result = await MemeMoveService.instance.moveToMemes(
        selected.map((c) => c.file).toList(),
      );
      await MemeClassifierService.instance.recordFeedback(
        memes: result.movedOf(selected.map((c) => c.file)),
        // Nothing moved: the user backed out, so the unticked ones are not
        // an answer either.
        notMemes: result.moved > 0
            ? rejected.map((c) => c.file)
            : const <EnteFile>[],
      );
      final batch = result.batch;
      messenger.showSnackBar(
        appSnackBar(
          content: Text(
            result.failed > 0
                ? "${strings.memesMoved(count: result.moved)}. "
                      "${withRecentError(strings.memesMoveFailed(count: result.failed))}"
                : strings.memesMoved(count: result.moved),
          ),
          action: batch == null
              ? null
              : SnackBarAction(
                  label: strings.undo,
                  onPressed: () async {
                    final restored = await MemeMoveService.instance.undo(
                      batch.id,
                    );
                    messenger.showSnackBar(
                      appSnackBar(
                        content: Text(strings.memesUndone(count: restored)),
                      ),
                    );
                  },
                ),
        ),
      );
      if (mounted) Navigator.of(context).pop();
    } catch (e, s) {
      _logger.severe("Failed to move memes", e, s);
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
        title: Text(strings.memesTitle),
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
    if (_needsModels) {
      return _message(strings.memesNeedIndexing);
    }
    if (_error != null) return _message(_error!);
    final candidates = _candidates;
    if (candidates == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (candidates.isEmpty) {
      return _message(strings.memesNoneFound);
    }
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Text(
            strings.memesFoundCount(count: candidates.length),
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
              label: strings.memesMoveSelected(count: _selectedCount),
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

  Widget _message(String text) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: SelectableText(text, textAlign: TextAlign.center),
    ),
  );
}
