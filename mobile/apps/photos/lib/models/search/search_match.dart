import "dart:math";

import "package:photos/models/file/file.dart";

/// Key of the matches by local id in a search result's params.
const kSearchMatches = "search_matches";

/// How well the text on a picture fits the query, the worst first.
enum ImageTextMatch { similar, words, phrase }

/// Why a file was found by [query].
class SearchMatch {
  /// Similarity from which photos are found by default.
  static const standardSimilarity = 0.245;
  static const _steepness = 40;

  final String query;

  /// What the network says about the picture's content, about 0.15 … 0.35.
  final double? similarity;
  final ImageTextMatch? text;

  const SearchMatch.content(this.query, double this.similarity) : text = null;

  const SearchMatch.text(this.query, ImageTextMatch this.text)
    : similarity = null;

  /// [similarity] as 0 … 1 with 0.5 at [standardSimilarity]. The network
  /// gives no real probability, so this is only a readable scale.
  static double confidence(double similarity) =>
      1 / (1 + exp(-_steepness * (similarity - standardSimilarity)));

  /// The opposite of [confidence].
  static double similarityOf(double confidence) =>
      standardSimilarity - log(1 / confidence - 1) / _steepness;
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
