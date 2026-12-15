import "package:flutter/material.dart";
import "package:flutter_svg/flutter_svg.dart";

/// The Gallery Mem logo: the frame mark followed by the app name.
class GalleryMemWordmark extends StatelessWidget {
  final double height;
  final Color? color;

  const GalleryMemWordmark({super.key, this.height = 18, this.color});

  static const markAsset = "assets/gallery_mem_mark.svg";

  @override
  Widget build(BuildContext context) {
    final color =
        this.color ??
        (Theme.of(context).brightness == Brightness.light
            ? Colors.black
            : Colors.white);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SvgPicture.asset(
          markAsset,
          height: height,
          colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
        ),
        SizedBox(width: height * 0.4),
        Text(
          "Gallery Mem",
          style: TextStyle(
            color: color,
            fontSize: height * 1.05,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.2,
            height: 1,
          ),
        ),
      ],
    );
  }
}
