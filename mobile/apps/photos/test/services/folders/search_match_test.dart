import "package:flutter_test/flutter_test.dart";
import "package:photos/models/file/file.dart";
import "package:photos/models/search/search_match.dart";

void main() {
  test("confidence is a half at the threshold and grows with similarity", () {
    expect(SearchMatch.confidence(SearchMatch.standardSimilarity), 0.5);
    expect(SearchMatch.confidence(0.27), closeTo(0.73, 0.01));
    expect(SearchMatch.confidence(0.33), inExclusiveRange(0.95, 1));
    for (final percent in [10, 50, 95]) {
      final similarity = SearchMatch.similarityOf(percent / 100);
      expect(SearchMatch.confidence(similarity), closeTo(percent / 100, 1e-9));
    }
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
