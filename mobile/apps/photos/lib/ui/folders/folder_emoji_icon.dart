import "package:flutter/material.dart";
import "package:photos/services/folders/folder_style_service.dart";

/// A folder's emoji on its colour, used in place of the cover photo.
class FolderEmojiIcon extends StatelessWidget {
  final String emoji;
  final Color color;
  final double size;
  final double? emojiSize;

  const FolderEmojiIcon({
    required this.emoji,
    required this.color,
    required this.size,
    this.emojiSize,
    super.key,
  });

  factory FolderEmojiIcon.forStyle(
    FolderStyle? style, {
    required double size,
    Key? key,
  }) => FolderEmojiIcon(
    emoji: style?.hasIcon == true ? style!.emoji! : "📁",
    color: style?.colorOrDefault ?? Color(FolderStyleService.palette.last),
    size: size,
    key: key,
  );

  @override
  Widget build(BuildContext context) {
    final hsl = HSLColor.fromColor(color);
    final light = hsl
        .withLightness((hsl.lightness + 0.12).clamp(0.0, 0.92))
        .toColor();
    final dark = hsl
        .withLightness((hsl.lightness - 0.10).clamp(0.08, 1.0))
        .toColor();
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [light, dark],
        ),
      ),
      alignment: Alignment.center,
      child: Text(
        emoji,
        style: TextStyle(fontSize: emojiSize ?? size * 0.46, height: 1.0),
      ),
    );
  }
}
