import "dart:math";

import "package:photos/models/file/file.dart";

/// Key of the matches by local id in a search result's params.
const kSearchMatches = "search_matches";

/// How well the text on a picture fits the query, the worst first.
enum ImageTextMatch { similar, words, phrase }

/// Why a file was found by [query].
class SearchMatch {
  final String query;

  /// How sure the network is of the picture's content, 0 … 1.
  final double? confidence;
  final ImageTextMatch? text;

  const SearchMatch.content(this.query, double this.confidence) : text = null;

  const SearchMatch.text(this.query, ImageTextMatch this.text)
    : confidence = null;

  /// Confidences of photos by their [leads] over other descriptions, sorted
  /// the best first. The network gives no real probability: 0.5 is half of the
  /// lead of the best photos, which is where a query's tail usually begins, but
  /// a weak lead is never sure even if there is nothing better.
  static List<double> confidences(List<double> leads) {
    const weakLead = 0.012;
    const steepness = 3;
    if (leads.isEmpty) return const [];
    final best = leads.take(3).toList();
    final middle = max(
      weakLead,
      best.reduce((sum, lead) => sum + lead) / best.length / 2,
    );
    return [
      for (final lead in leads) 1 / (1 + exp(-steepness * (lead / middle - 1))),
    ];
  }
}

/// Matches of the search results that are open now, for a photo's details.
class OpenSearchMatches {
  OpenSearchMatches._();

  static final instance = OpenSearchMatches._();

  final _open = <Map<String, SearchMatch>>[];

  void add(Map<String, SearchMatch> matches) => _open.add(matches);

  void remove(Map<String, SearchMatch> matches) =>
      _open.removeWhere((open) => identical(open, matches));

  /// From the results opened last.
  SearchMatch? of(EnteFile file) => _open.lastOrNull?[file.localID];
}
