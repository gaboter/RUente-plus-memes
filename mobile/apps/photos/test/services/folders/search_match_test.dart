import "package:flutter_test/flutter_test.dart";
import "package:photos/models/file/file.dart";
import "package:photos/models/search/search_match.dart";
import "package:photos/services/machine_learning/semantic_search/search_alternatives.dart";

void main() {
  test("photos far behind the best ones are not sure", () {
    // Leads of a real search for a cat: cats, then other pictures.
    final confidences = SearchMatch.confidences([0.047, 0.046, 0.025, 0.011]);
    expect(confidences.first, greaterThan(0.9));
    expect(confidences[2], greaterThan(0.5));
    expect(confidences.last, lessThan(0.25));
  });

  test("weak leads are not sure when there is nothing better", () {
    expect(SearchMatch.confidences([0.005, 0.004]).first, lessThan(0.5));
    expect(SearchMatch.confidences([]), isEmpty);
  });

  test("a query does not compete with its own meaning", () {
    const alternatives = [
      [1.0, 0.0, 0.0],
      [0.0, 1.0, 0.0],
      [0.0, 0.0, 1.0],
    ];
    expect(rivalsOf([0.9, 0.1, 0.0], alternatives), alternatives.sublist(1));
  });

  test("details see the matches of the results opened last", () {
    final open = OpenSearchMatches.instance;
    final file = EnteFile()..localID = "1";
    final first = {"1": const SearchMatch.content("cat", 0.3)};
    final second = {"1": const SearchMatch.content("dog", 0.3)};
    expect(open.of(file), isNull);
    open.add(first);
    open.add(second);
    expect(open.of(file)?.query, "dog");
    open.remove(second);
    expect(open.of(file)?.query, "cat");
    open.remove(first);
    expect(open.of(file), isNull);
  });
}
