import "package:ente_components/ente_components.dart";
import "package:ente_pure_utils/ente_pure_utils.dart";
import "package:ente_strings/ente_strings.dart";
import "package:flutter/material.dart";
import "package:photos/models/file/file.dart";
import "package:photos/services/memes/meme_rating_service.dart";
import "package:photos/ui/memes/meme_rating_colors.dart";
import "package:photos/ui/memes/meme_rating_page.dart";
import "package:photos/ui/viewer/file/detail_page.dart";
import "package:photos/ui/viewer/file/thumbnail_widget.dart";

/// The memes album grouped by the user's rating: 5★ … 1★, then unrated.
class MemesByRatingPage extends StatefulWidget {
  const MemesByRatingPage({super.key});

  @override
  State<MemesByRatingPage> createState() => _MemesByRatingPageState();
}

class _MemesByRatingPageState extends State<MemesByRatingPage> {
  final _service = MemeRatingService.instance;
  List<EnteFile>? _files;
  Map<String, int> _ratings = {};
  bool _bestFirst = true;

  @override
  void initState() {
    super.initState();
    _service.revision.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    _service.revision.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    final files = await _service.memeFiles();
    final ratings = await _service.all();
    if (mounted) {
      setState(() {
        _files = files;
        _ratings = ratings;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = context.strings;
    final colors = context.componentColors;
    final files = _files;
    final groups = <int?>[
      kMemeImportant,
      ...(_bestFirst ? [5, 4, 3, 2, 1] : [1, 2, 3, 4, 5]),
      null,
    ];
    final byRating = <int?, List<EnteFile>>{for (final g in groups) g: []};
    for (final f in files ?? const <EnteFile>[]) {
      byRating[_ratings[f.localID]]!.add(f);
    }
    // One flat list in display order, so the viewer swipes in that order.
    final ordered = [for (final g in groups) ...byRating[g]!];

    return Scaffold(
      appBar: AppBar(
        title: Text(strings.memesByRating),
        actions: [
          PopupMenuButton<bool>(
            icon: const Icon(Icons.sort_rounded),
            initialValue: _bestFirst,
            onSelected: (v) => setState(() => _bestFirst = v),
            itemBuilder: (_) => [
              PopupMenuItem(value: true, child: Text(strings.memesBestFirst)),
              PopupMenuItem(value: false, child: Text(strings.memesWorstFirst)),
            ],
          ),
          IconButton(
            tooltip: strings.memesRate,
            icon: const Icon(Icons.star_half_rounded),
            onPressed: () => routeToPage(context, const MemeRatingPage()),
          ),
        ],
      ),
      body: files == null
          ? const Center(child: CircularProgressIndicator())
          : CustomScrollView(
              slivers: [
                for (final g in groups)
                  if (byRating[g]!.isNotEmpty) ...[
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
                        child: Row(
                          children: [
                            if (g == null)
                              Icon(
                                Icons.star_outline_rounded,
                                color: colors.textLight,
                              )
                            else if (g == kMemeImportant)
                              Icon(
                                kMemeImportantIcon,
                                color: memeRatingColor(g),
                              )
                            else
                              for (var i = 0; i < g; i++)
                                Icon(
                                  Icons.star_rounded,
                                  size: 20,
                                  color: memeRatingColor(g),
                                ),
                            const SizedBox(width: 8),
                            Text(
                              g == null
                                  ? strings.memesRatingNone
                                  : g == kMemeImportant
                                  ? strings.memesImportantChats
                                  : "",
                              style: TextStyles.body.copyWith(
                                color: colors.textBase,
                              ),
                            ),
                            const Spacer(),
                            Text(
                              strings.memesRatingCount(
                                count: byRating[g]!.length,
                              ),
                              style: TextStyles.mini.copyWith(
                                color: colors.textLight,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    SliverPadding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      sliver: SliverGrid(
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 4,
                              mainAxisSpacing: 3,
                              crossAxisSpacing: 3,
                            ),
                        delegate: SliverChildBuilderDelegate((context, i) {
                          final file = byRating[g]![i];
                          return GestureDetector(
                            onTap: () => routeToPage(
                              context,
                              DetailPage(
                                DetailPageConfiguration(
                                  ordered,
                                  ordered.indexOf(file),
                                  "memes_by_rating",
                                  isLocalOnlyContext: true,
                                ),
                              ),
                              forceCustomPageRoute: true,
                            ),
                            child: ThumbnailWidget(file),
                          );
                        }, childCount: byRating[g]!.length),
                      ),
                    ),
                  ],
                SliverToBoxAdapter(
                  child: SizedBox(
                    height: MediaQuery.viewPaddingOf(context).bottom + 24,
                  ),
                ),
              ],
            ),
    );
  }
}
