import "package:flutter/material.dart";

/// Colours for ratings 1–5, from cool grey-red to warm gold: readable on
/// black, not shouty.
const kMemeRatingColors = <Color>[
  Color(0xFFE5484D), // 1
  Color(0xFFF2994A), // 2
  Color(0xFFF2C94C), // 3
  Color(0xFF8BCF6A), // 4
  Color(0xFF4CC38A), // 5
  Color(0xFF6E9BF5), // important chats
];

Color memeRatingColor(int rating) => kMemeRatingColors[rating.clamp(1, 6) - 1];

/// Icon for the "important chats" category.
const kMemeImportantIcon = Icons.forum_rounded;
