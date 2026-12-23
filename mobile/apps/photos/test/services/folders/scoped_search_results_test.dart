import "package:flutter_test/flutter_test.dart";
import "package:photos/models/device_collection.dart";
import "package:photos/models/file/file.dart";
import "package:photos/models/search/device_album_search_result.dart";
import "package:photos/models/search/generic_search_result.dart";
import "package:photos/models/search/hierarchical/magic_filter.dart";
import "package:photos/models/search/scoped_search_results.dart";
import "package:photos/models/search/search_types.dart";

void main() {
  GenericSearchResult result(String name, List<String> ids) =>
      GenericSearchResult(
        ResultType.magic,
        name,
        [for (final id in ids) EnteFile()..localID = id],
        onResultTap: (_) => fail("opens files of other albums"),
        params: const {"key": 1},
        hierarchicalSearchFilter: MagicFilter(filterName: name, occurrence: 1),
      );

  test("only files of the album stay, best matches first", () {
    final scoped = searchResultsWithin(
      [
        result("cat", ["3", "9", "1"]),
        result("dog", ["8", "9"]),
        DeviceAlbumSearchResult(DeviceCollection("id", "cats")),
      ],
      {"1", "2", "3"},
    );
    expect(scoped.map((r) => r.name()), ["cat"]);
    expect(scoped.single.resultFiles().map((f) => f.localID), ["3", "1"]);
    expect(scoped.single.onResultTap, isNull);
    expect(scoped.single.params, {"key": 1});
  });
}
