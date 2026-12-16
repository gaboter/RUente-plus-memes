import "package:flutter/material.dart";

/// A floating snack bar lifted above the home screen's bottom tab bar.
SnackBar appSnackBar({
  required Widget content,
  IconData? icon,
  SnackBarAction? action,
  Duration duration = const Duration(seconds: 4),
}) => SnackBar(
  content: icon == null
      ? content
      : Row(
          children: [
            Icon(icon, color: Colors.white, size: 20),
            const SizedBox(width: 12),
            Expanded(child: content),
          ],
        ),
  action: action,
  duration: duration,
  behavior: SnackBarBehavior.floating,
  margin: const EdgeInsets.fromLTRB(12, 0, 12, 96),
  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
);
