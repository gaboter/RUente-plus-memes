import "package:ente_components/ente_components.dart";
import "package:ente_strings/ente_strings.dart";
import "package:flutter/material.dart";
import "package:photos/services/folders/folder_classifier_service.dart";
import "package:photos/services/folders/folder_style_service.dart";
import "package:photos/services/memes/meme_classifier_service.dart";
import "package:photos/ui/folders/folder_emoji_icon.dart";
import "package:photos/ui/folders/magic_collect_button.dart";
import "package:photos/ui/memes/meme_preview_page.dart";

/// Edits a folder's emoji, colour and collecting prompt. With [folderName]
/// null it creates a new (still empty) folder and returns its name.
Future<String?> showFolderSettingsSheet(
  BuildContext context, {
  String? folderName,
  Set<String> existingNames = const {},
}) {
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => _FolderSettingsSheet(
      folderName: folderName,
      existingNames: {for (final n in existingNames) n.toLowerCase()},
    ),
  );
}

class _FolderSettingsSheet extends StatefulWidget {
  final String? folderName;
  final Set<String> existingNames;

  const _FolderSettingsSheet({
    required this.folderName,
    required this.existingNames,
  });

  @override
  State<_FolderSettingsSheet> createState() => _FolderSettingsSheetState();
}

class _FolderSettingsSheetState extends State<_FolderSettingsSheet> {
  final _name = TextEditingController();
  final _prompt = TextEditingController();
  final _customEmoji = TextEditingController();
  FolderStyle _style = FolderStyle(
    emoji: "📁",
    color: FolderStyleService.palette.first,
  );
  bool _loaded = false;
  String? _nameError;
  double _threshold = FolderClassifierService.defaultThreshold;
  bool _pinned = false;
  int _labels = 0;

  bool get _isNew => widget.folderName == null;

  /// The app's switch theme paints the "on" thumb in the track colour, so
  /// the dot disappears; keep it white here.
  static final _onThumb = WidgetStateProperty.resolveWith<Color?>(
    (states) => states.contains(WidgetState.selected) ? Colors.white : null,
  );

  bool get _isMemes =>
      widget.folderName?.toLowerCase() == kMemesFolderName.toLowerCase();

  @override
  void initState() {
    super.initState();
    if (_isNew) {
      _loaded = true;
    } else {
      final name = widget.folderName!;
      final classifier = FolderClassifierService.instance;
      Future.wait([
        FolderStyleService.instance.getStyle(name),
        classifier.getThreshold(name),
        classifier.labelCount(name),
      ]).then((values) {
        if (!mounted) return;
        final style = values[0] as FolderStyle;
        _threshold = values[1] as double;
        _pinned = FolderStyleService.instance.isPinned(name);
        _labels = values[2] as int;
        setState(() {
          _style = style.color == null
              ? style.copyWith(color: FolderStyleService.palette.first)
              : style;
          _prompt.text = style.prompt;
          _loaded = true;
        });
      });
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _prompt.dispose();
    _customEmoji.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final style = _style.copyWith(prompt: _prompt.text.trim());
    final service = FolderStyleService.instance;
    if (_isNew) {
      final name = _name.text.trim();
      if (name.isEmpty) {
        setState(() => _nameError = context.strings.folderNameHint);
        return;
      }
      if (widget.existingNames.contains(name.toLowerCase())) {
        setState(() => _nameError = context.strings.folderNameExists);
        return;
      }
      await service.addPendingFolder(name, style);
      await FolderClassifierService.instance.setThreshold(name, _threshold);
      await service.setPinned(name, _pinned);
      if (mounted) Navigator.of(context).pop(name);
    } else {
      await service.setStyle(widget.folderName!, style);
      await FolderClassifierService.instance.setThreshold(
        widget.folderName!,
        _threshold,
      );
      await service.setPinned(widget.folderName!, _pinned);
      if (mounted) Navigator.of(context).pop(widget.folderName);
    }
  }

  /// Keeps the edits, closes the sheet and opens the found memes.
  Future<void> _collectMemes() async {
    final navigator = Navigator.of(context);
    await _save();
    await navigator.push(
      MaterialPageRoute<void>(builder: (_) => const MemePreviewPage()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final strings = context.strings;
    final colors = context.componentColors;
    if (!_loaded) {
      return const SizedBox(
        height: 200,
        child: Center(child: CircularProgressIndicator()),
      );
    }
    final labelStyle = TextStyles.mini.copyWith(color: colors.textLight);
    final hintStyle = TextStyles.body.copyWith(color: colors.textLighter);
    final media = MediaQuery.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: (media.size.height - media.viewInsets.bottom) * 0.88,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(16),
                          child: _style.hasIcon
                              ? FolderEmojiIcon.forStyle(_style, size: 64)
                              : Container(
                                  width: 64,
                                  height: 64,
                                  color: colors.fillLight,
                                  child: Icon(
                                    Icons.image_outlined,
                                    color: colors.textLight,
                                  ),
                                ),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: _isNew
                              ? TextField(
                                  controller: _name,
                                  autofocus: true,
                                  textCapitalization:
                                      TextCapitalization.sentences,
                                  decoration: InputDecoration(
                                    labelText: strings.folderName,
                                    hintText: strings.folderNameHint,
                                    hintStyle: hintStyle,
                                    errorText: _nameError,
                                  ),
                                  onChanged: (_) {
                                    if (_nameError != null) {
                                      setState(() => _nameError = null);
                                    }
                                  },
                                )
                              : Text(
                                  widget.folderName!,
                                  style: TextStyles.h2.copyWith(
                                    color: colors.textBase,
                                  ),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    Text(strings.folderIcon, style: labelStyle),
                    const SizedBox(height: 8),
                    SizedBox(
                      height: 96,
                      child: GridView(
                        scrollDirection: Axis.horizontal,
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 2,
                              mainAxisSpacing: 4,
                              crossAxisSpacing: 4,
                            ),
                        children: [
                          if (!_isNew)
                            _choice(
                              selected: !_style.hasIcon,
                              onTap: () => setState(
                                () =>
                                    _style = _style.copyWith(clearEmoji: true),
                              ),
                              child: Icon(
                                Icons.image_outlined,
                                size: 22,
                                color: colors.textBase,
                              ),
                            ),
                          for (final emoji
                              in FolderStyleService.suggestedEmojis)
                            _choice(
                              selected: _style.emoji == emoji,
                              onTap: () => setState(
                                () => _style = _style.copyWith(emoji: emoji),
                              ),
                              child: Text(
                                emoji,
                                style: const TextStyle(fontSize: 22),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _customEmoji,
                      decoration: InputDecoration(
                        hintText: strings.folderIconCustomHint,
                        hintStyle: hintStyle,
                        isDense: true,
                      ),
                      onChanged: (value) {
                        final text = value.trim();
                        if (text.isEmpty) return;
                        final first = text.characters.first;
                        setState(() => _style = _style.copyWith(emoji: first));
                      },
                    ),
                    const SizedBox(height: 20),
                    Text(strings.folderColor, style: labelStyle),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        for (final color in FolderStyleService.palette)
                          GestureDetector(
                            onTap: () => setState(
                              () => _style = _style.copyWith(color: color),
                            ),
                            child: Container(
                              width: 36,
                              height: 36,
                              decoration: BoxDecoration(
                                color: Color(color),
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: _style.color == color
                                      ? colors.textBase
                                      : Colors.transparent,
                                  width: 3,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      secondary: const Icon(Icons.push_pin_outlined),
                      title: Text(strings.albumPin),
                      subtitle: Text(strings.albumPinHint, style: labelStyle),
                      // Off: the usual dark dot. On: just a white pin, no
                      // circle around it.
                      thumbColor: WidgetStateProperty.resolveWith(
                        (states) => states.contains(WidgetState.selected)
                            ? Colors.transparent
                            : null,
                      ),
                      thumbIcon: WidgetStateProperty.resolveWith(
                        (states) => states.contains(WidgetState.selected)
                            ? const Icon(
                                Icons.push_pin_rounded,
                                color: Colors.white,
                                size: 20,
                              )
                            : null,
                      ),
                      value: _pinned,
                      onChanged: (v) => setState(() => _pinned = v),
                    ),
                    if (_isMemes) ...[
                      const SizedBox(height: 12),
                      Center(
                        child: MagicCollectButton(
                          label: strings.memesFind,
                          onTap: _collectMemes,
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (!_isMemes) ...[
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        secondary: const Icon(Icons.auto_awesome_rounded),
                        title: Text(strings.folderAiCollector),
                        subtitle: Text(
                          strings.folderAiCollectorHint,
                          style: labelStyle,
                        ),
                        thumbColor: _onThumb,
                        value: _style.aiEnabled,
                        onChanged: (v) => setState(
                          () => _style = _style.copyWith(aiEnabled: v),
                        ),
                      ),
                    ],
                    if (!_isMemes && _style.aiEnabled) ...[
                      const SizedBox(height: 12),
                      Text(strings.folderPrompt, style: labelStyle),
                      const SizedBox(height: 4),
                      TextField(
                        controller: _prompt,
                        minLines: 2,
                        maxLines: 4,
                        textCapitalization: TextCapitalization.sentences,
                        decoration: InputDecoration(
                          hintText: strings.folderPromptHint,
                          hintStyle: hintStyle,
                          hintMaxLines: 4,
                          border: const OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        "${strings.memesSensitivity}: ${_threshold.toStringAsFixed(2)}",
                        style: labelStyle,
                      ),
                      Slider(
                        value: _threshold,
                        min: 0.3,
                        max: 0.9,
                        divisions: 12,
                        label: _threshold.toStringAsFixed(2),
                        onChanged: (v) => setState(() => _threshold = v),
                      ),
                      Text(strings.memesSensitivityHint, style: labelStyle),
                      if (_labels > 0)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton(
                            onPressed: () async {
                              await FolderClassifierService.instance
                                  .resetTraining(widget.folderName!);
                              if (mounted) setState(() => _labels = 0);
                            },
                            child: Text(
                              "${strings.memesResetTraining} ($_labels)",
                            ),
                          ),
                        ),
                      const SizedBox(height: 8),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(strings.folderAutoCollect),
                        subtitle: Text(
                          strings.folderAutoCollectHint,
                          style: labelStyle,
                        ),
                        thumbColor: _onThumb,
                        value: _style.autoCollect,
                        onChanged: (v) => setState(
                          () => _style = _style.copyWith(autoCollect: v),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                child: ButtonComponent(
                  label: _isNew ? strings.create : strings.save,
                  shouldSurfaceExecutionStates: false,
                  onTap: _save,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _choice({
    required bool selected,
    required VoidCallback onTap,
    required Widget child,
  }) {
    final colors = context.componentColors;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Container(
        width: 44,
        height: 44,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          color: selected ? colors.fillLight : null,
          border: Border.all(
            color: selected ? colors.textBase : Colors.transparent,
            width: 2,
          ),
        ),
        child: child,
      ),
    );
  }
}
