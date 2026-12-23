import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:photos/ente_theme_data.dart";
import "package:photos/ui/viewer/gallery/component/album_tab_strip.dart";

void main() {
  // The album's app bar is a sliver kept collapsed by its scroll offset.
  testWidgets("another tab scrolls the strip, not the app bar around it", (
    tester,
  ) async {
    final appBar = ScrollController(initialScrollOffset: 36);
    addTearDown(appBar.dispose);
    var selected = 0;
    late StateSetter rebuild;
    await tester.pumpWidget(
      MaterialApp(
        theme: lightThemeData,
        home: Scaffold(
          body: Column(
            children: [
              SizedBox(
                height: 104,
                child: StatefulBuilder(
                  builder: (context, setState) {
                    rebuild = setState;
                    return CustomScrollView(
                      controller: appBar,
                      physics: const NeverScrollableScrollPhysics(),
                      slivers: [
                        SliverAppBar(
                          pinned: true,
                          expandedHeight: 140,
                          bottom: AlbumTabStrip(
                            tabs: List.generate(20, (i) => i),
                            labelOf: (_, tab) => (
                              icon: null,
                              text: "Tab $tab",
                              endIcon: null,
                              accent: null,
                            ),
                            counts: const {},
                            selected: selected,
                            onSelected: (_) {},
                          ),
                        ),
                        const SliverToBoxAdapter(child: SizedBox(height: 104)),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
    final top = tester.getTopLeft(find.byType(AlbumTabStrip)).dy;
    for (final tab in [1, 15]) {
      rebuild(() => selected = tab);
      await tester.pumpAndSettle();
      expect(appBar.offset, 36);
      expect(tester.getTopLeft(find.byType(AlbumTabStrip)).dy, top);
    }
    // The open tab is brought into view.
    expect(tester.getCenter(find.text("Tab 15")).dx, inInclusiveRange(0, 800));
  });
}
