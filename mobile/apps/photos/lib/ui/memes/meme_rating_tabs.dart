import "package:ente_strings/ente_strings.dart";
import "package:flutter/material.dart";
import "package:photos/services/memes/meme_rating_service.dart";
import "package:photos/ui/memes/meme_rating_colors.dart";
import "package:photos/ui/viewer/gallery/component/album_tab_strip.dart";

/// Tab for memes without a rating.
const kMemeUnratedTab = 0;

/// Tabs of the memes album, in order: unrated (only while there are any),
/// 5★ … 1★, important chats.
List<int> memeTabs(Map<int, int> counts) => [
  if ((counts[kMemeUnratedTab] ?? 0) > 0) kMemeUnratedTab,
  5,
  4,
  3,
  2,
  1,
  kMemeImportant,
];

AlbumTabLabel memeTabLabel(BuildContext context, int tab) => switch (tab) {
  kMemeUnratedTab => (
    icon: null,
    text: context.strings.memesRatingNone,
    endIcon: null,
    accent: null,
  ),
  kMemeImportant => (
    icon: kMemeImportantIcon,
    text: context.strings.memesImportantChats,
    endIcon: null,
    accent: memeRatingColor(tab),
  ),
  _ => (
    icon: null,
    text: "$tab",
    endIcon: Icons.star_rounded,
    accent: memeRatingColor(tab),
  ),
};
