import "package:photos/models/search/generic_search_result.dart";
import "package:photos/models/search/search_result.dart";

/// [results] with only the files from [localIDs], in the same order. Results
/// without such files, and other albums, are left out.
List<GenericSearchResult> searchResultsWithin(
  Iterable<SearchResult> results,
  Set<String> localIDs,
) {
  final scoped = <GenericSearchResult>[];
  for (final result in results.whereType<GenericSearchResult>()) {
    final files = [
      for (final file in result.resultFiles())
        if (localIDs.contains(file.localID)) file,
    ];
    if (files.isEmpty) continue;
    // Without onResultTap: the original one opens the whole result.
    scoped.add(
      GenericSearchResult(
        result.type(),
        result.name(),
        files,
        params: result.params,
        hierarchicalSearchFilter: result.hierarchicalSearchFilter,
      ),
    );
  }
  return scoped;
}
