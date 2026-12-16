import "dart:convert";

import "package:flutter/material.dart";
import "package:shared_preferences/shared_preferences.dart";

/// Id prefix of folders created in the app that hold no files yet.
const kPendingFolderPrefix = "pending:";

/// Where "delete album only" puts the photos (`Pictures/Без альбома`).
/// Hidden from the album list; the photos stay in the timeline.
const kUnsortedFolderName = "Без альбома";

/// How a device folder looks and what it should collect.
class FolderStyle {
  /// Shown instead of the cover photo when set.
  final String? emoji;
  final int? color;

  /// What belongs in the folder, in plain words (CLIP text query).
  final String prompt;

  /// Look for matching photos after each indexing pass.
  final bool autoCollect;

  /// The AI collector is on: the album shows "Collect" and may auto-collect.
  final bool aiEnabled;

  const FolderStyle({
    this.emoji,
    this.color,
    this.prompt = "",
    this.autoCollect = false,
    this.aiEnabled = false,
  });

  bool get hasIcon => emoji != null && emoji!.isNotEmpty;

  Color get colorOrDefault => Color(color ?? FolderStyleService.palette.first);

  FolderStyle copyWith({
    String? emoji,
    int? color,
    String? prompt,
    bool? autoCollect,
    bool? aiEnabled,
    bool clearEmoji = false,
  }) => FolderStyle(
    emoji: clearEmoji ? null : (emoji ?? this.emoji),
    color: color ?? this.color,
    prompt: prompt ?? this.prompt,
    autoCollect: autoCollect ?? this.autoCollect,
    aiEnabled: aiEnabled ?? this.aiEnabled,
  );

  Map<String, dynamic> toJson() => {
    if (emoji != null) "e": emoji,
    if (color != null) "c": color,
    if (prompt.isNotEmpty) "p": prompt,
    if (autoCollect) "a": true,
    "ai": aiEnabled,
  };

  static FolderStyle fromJson(Map<String, dynamic> json) => FolderStyle(
    emoji: json["e"] as String?,
    color: json["c"] as int?,
    prompt: json["p"] as String? ?? "",
    autoCollect: json["a"] as bool? ?? false,
    // Styles saved before the switch existed: on if a prompt was written.
    aiEnabled:
        json["ai"] as bool? ??
        ((json["p"] as String? ?? "").isNotEmpty || (json["a"] == true)),
  );
}

/// Per-folder emoji, colour and collecting prompt, plus folders the user
/// created that have no files yet. Folders are keyed by name, because a
/// MediaStore bucket only exists once it holds a file.
class FolderStyleService {
  FolderStyleService._();

  static final instance = FolderStyleService._();

  static const _kStyles = "folders.styles";
  static const _kPending = "folders.pending";
  static const _kPinned = "folders.pinned";

  /// Soft tints that read well with an emoji on top, light and dark theme.
  static const palette = <int>[
    0xFFFFD166, // sunflower
    0xFFFF9F68, // apricot
    0xFFFF6B6B, // coral
    0xFFF78FB3, // rose
    0xFFC39BFF, // lilac
    0xFF8E9BFF, // periwinkle
    0xFF5DADE2, // sky
    0xFF48C9B0, // teal
    0xFF7BD389, // mint
    0xFFB5D96A, // lime
    0xFFC8A27A, // latte
    0xFF9AA5B1, // slate
  ];

  static const suggestedEmojis = <String>[
    "😂",
    "🤡",
    "🐱",
    "🐶",
    "🍔",
    "☕",
    "🌅",
    "🏖️",
    "🏔️",
    "🌿",
    "🌸",
    "🚗",
    "✈️",
    "🏠",
    "🎉",
    "🎂",
    "❤️",
    "👶",
    "👨‍👩‍👧",
    "🎓",
    "💼",
    "🧾",
    "📄",
    "📸",
    "🎮",
    "🎵",
    "⚽",
    "🏋️",
    "🎨",
    "📚",
    "🛒",
    "💡",
    "🔧",
    "🐾",
    "🌙",
    "⭐",
    "🔥",
    "💬",
    "🖼️",
    "📁",
  ];

  /// Bumped on every change so folder tiles can rebuild.
  final revision = ValueNotifier<int>(0);

  Map<String, FolderStyle>? _styles;
  List<String>? _pending;
  List<String> _pinned = [];

  static String _key(String name) => name.trim().toLowerCase();

  Future<void> _load() async {
    if (_styles != null) return;
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kStyles);
    _styles = raw == null
        ? {}
        : (jsonDecode(raw) as Map<String, dynamic>).map(
            (k, v) =>
                MapEntry(k, FolderStyle.fromJson(v as Map<String, dynamic>)),
          );
    _pending = prefs.getStringList(_kPending) ?? [];
    _pinned = prefs.getStringList(_kPinned) ?? [];
  }

  /// Pinned albums (lower-case names), in the user's order.
  List<String> get pinnedKeys => List.unmodifiable(_pinned);

  bool isPinned(String folderName) => _pinned.contains(_key(folderName));

  Future<void> setPinned(String folderName, bool pinned) async {
    await _load();
    final key = _key(folderName);
    _pinned.remove(key);
    if (pinned) _pinned.add(key);
    await _save();
  }

  /// Puts pinned album [dragged] where pinned album [target] is.
  Future<void> movePinned(String dragged, String target) async {
    await _load();
    final from = _pinned.indexOf(_key(dragged));
    final to = _pinned.indexOf(_key(target));
    if (from < 0 || to < 0 || from == to) return;
    _pinned.insert(to, _pinned.removeAt(from));
    await _save();
  }

  /// Loads the stored styles; call once before using [styleOf].
  Future<void> init() => _load();

  /// Synchronous lookup for tiles; empty until [init] completed.
  FolderStyle? styleOf(String folderName) => _styles?[_key(folderName)];

  Future<FolderStyle> getStyle(String folderName) async {
    await _load();
    return _styles![_key(folderName)] ?? const FolderStyle();
  }

  Future<void> setStyle(String folderName, FolderStyle style) async {
    await _load();
    _styles![_key(folderName)] = style;
    await _save();
  }

  Future<Map<String, FolderStyle>> allStyles() async {
    await _load();
    return Map.of(_styles!);
  }

  /// Folders created in the app that do not exist on disk yet.
  Future<List<String>> pendingFolders(Set<String> existingNames) async {
    await _load();
    final existing = {for (final n in existingNames) _key(n)};
    final before = _pending!.length;
    _pending!.removeWhere((name) => existing.contains(_key(name)));
    if (_pending!.length != before) await _save(notify: false);
    return List.of(_pending!);
  }

  Future<void> addPendingFolder(String name, FolderStyle style) async {
    await _load();
    if (!_pending!.any((n) => _key(n) == _key(name))) _pending!.add(name);
    _styles![_key(name)] = style;
    await _save();
  }

  /// Forgets everything about an album (style, pin, pending entry).
  Future<void> forgetFolder(String name) async {
    await _load();
    final key = _key(name);
    _pending!.removeWhere((n) => _key(n) == key);
    _styles!.remove(key);
    _pinned.remove(key);
    await _save();
  }

  Future<void> removePendingFolder(String name) async {
    await _load();
    _pending!.removeWhere((n) => _key(n) == _key(name));
    _styles!.remove(_key(name));
    await _save();
  }

  Future<void> _save({bool notify = true}) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _kStyles,
      jsonEncode(_styles!.map((k, v) => MapEntry(k, v.toJson()))),
    );
    await prefs.setStringList(_kPending, _pending!);
    await prefs.setStringList(_kPinned, _pinned);
    if (notify) revision.value++;
  }
}
