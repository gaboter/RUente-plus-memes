import "package:ente_components/ente_components.dart";
import "package:flutter/material.dart";

/// How one tab of an album looks.
typedef AlbumTabLabel = ({
  IconData? icon,
  String text,
  IconData? endIcon,
  Color? accent,
});

/// Tab strip under an album's title.
class AlbumTabStrip extends StatefulWidget implements PreferredSizeWidget {
  final List<int> tabs;
  final AlbumTabLabel Function(BuildContext context, int tab) labelOf;

  /// Files in each tab; empty while they are not counted yet.
  final Map<int, int> counts;
  final int selected;
  final ValueChanged<int> onSelected;

  const AlbumTabStrip({
    required this.tabs,
    required this.labelOf,
    required this.counts,
    required this.selected,
    required this.onSelected,
    super.key,
  });

  @override
  Size get preferredSize => const Size.fromHeight(48);

  @override
  State<AlbumTabStrip> createState() => _AlbumTabStripState();
}

class _AlbumTabStripState extends State<AlbumTabStrip> {
  final _keys = <int, GlobalKey>{};
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(AlbumTabStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selected != widget.selected) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final tab = _keys[widget.selected]?.currentContext?.findRenderObject();
        if (!mounted || tab == null || !_scroll.hasClients) return;
        // Not Scrollable.ensureVisible: that also scrolls the app bar around
        // the strip, which then expands and cuts the strip.
        _scroll.position.ensureVisible(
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
        controller: _scroll,
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(
          children: [
            for (final tab in widget.tabs)
              _tab(context, tab, _keys[tab] ??= GlobalKey()),
          ],
        ),
      ),
    );
  }

  Widget _tab(BuildContext context, int tab, GlobalKey key) {
    final colors = context.componentColors;
    final selected = tab == widget.selected;
    final label = widget.labelOf(context, tab);
    final accent = label.accent ?? colors.textBase;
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
              if (label.icon != null) ...[
                Icon(label.icon, size: 18, color: accent),
                const SizedBox(width: 6),
              ],
              Text(label.text, style: TextStyles.body.copyWith(color: text)),
              if (label.endIcon != null) ...[
                const SizedBox(width: 2),
                Icon(label.endIcon, size: 18, color: accent),
              ],
              if (widget.counts.isNotEmpty) ...[
                const SizedBox(width: 6),
                Text(
                  "${widget.counts[tab] ?? 0}",
                  style: TextStyles.mini.copyWith(color: colors.textLight),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
