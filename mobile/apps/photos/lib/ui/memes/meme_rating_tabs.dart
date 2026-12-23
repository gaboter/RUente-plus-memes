import "package:ente_components/ente_components.dart";
import "package:ente_strings/ente_strings.dart";
import "package:flutter/material.dart";
import "package:photos/services/memes/meme_rating_service.dart";
import "package:photos/ui/memes/meme_rating_colors.dart";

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

/// Tab strip under the memes album's title.
class MemeRatingTabs extends StatefulWidget implements PreferredSizeWidget {
  final Map<int, int> counts;
  final int selected;
  final ValueChanged<int> onSelected;

  const MemeRatingTabs({
    required this.counts,
    required this.selected,
    required this.onSelected,
    super.key,
  });

  @override
  Size get preferredSize => const Size.fromHeight(48);

  @override
  State<MemeRatingTabs> createState() => _MemeRatingTabsState();
}

class _MemeRatingTabsState extends State<MemeRatingTabs> {
  final _keys = <int, GlobalKey>{};

  @override
  void didUpdateWidget(MemeRatingTabs oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selected != widget.selected) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final tab = _keys[widget.selected]?.currentContext;
        if (!mounted || tab == null) return;
        Scrollable.ensureVisible(
          tab,
          alignment: 0.5,
          duration: const Duration(milliseconds: 200),
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: widget.preferredSize.height,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(
          children: [
            for (final tab in memeTabs(widget.counts))
              _tab(context, tab, _keys[tab] ??= GlobalKey()),
          ],
        ),
      ),
    );
  }

  Widget _tab(BuildContext context, int tab, GlobalKey key) {
    final strings = context.strings;
    final colors = context.componentColors;
    final selected = tab == widget.selected;
    final accent = tab == kMemeUnratedTab
        ? colors.textBase
        : memeRatingColor(tab);
    final text = selected ? colors.textBase : colors.textLight;
    return Semantics(
      key: key,
      button: true,
      selected: selected,
      child: InkWell(
        onTap: selected ? null : () => widget.onSelected(tab),
        child: Container(
          height: widget.preferredSize.height,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: selected ? accent : Colors.transparent,
                width: 3,
              ),
            ),
          ),
          child: Row(
            children: [
              if (tab == kMemeUnratedTab)
                Text(
                  strings.memesRatingNone,
                  style: TextStyles.body.copyWith(color: text),
                )
              else if (tab == kMemeImportant) ...[
                Icon(kMemeImportantIcon, size: 18, color: accent),
                const SizedBox(width: 6),
                Text(
                  strings.memesImportantChats,
                  style: TextStyles.body.copyWith(color: text),
                ),
              ] else ...[
                Text("$tab", style: TextStyles.body.copyWith(color: text)),
                const SizedBox(width: 2),
                Icon(Icons.star_rounded, size: 18, color: accent),
              ],
              const SizedBox(width: 6),
              Text(
                "${widget.counts[tab] ?? 0}",
                style: TextStyles.mini.copyWith(color: colors.textLight),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
