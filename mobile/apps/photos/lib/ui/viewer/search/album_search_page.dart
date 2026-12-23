import "dart:async";

import "package:ente_components/ente_components.dart";
import "package:ente_components/hugeicons.dart";
import "package:ente_pure_utils/ente_pure_utils.dart";
import "package:ente_strings/ente_strings.dart";
import "package:flutter/material.dart";
import "package:logging/logging.dart";
import "package:photos/core/error-reporting/app_errors.dart";
import "package:photos/models/device_collection.dart";
import "package:photos/models/search/generic_search_result.dart";
import "package:photos/models/search/hierarchical/magic_filter.dart";
import "package:photos/models/search/scoped_search_results.dart";
import "package:photos/models/search/search_match.dart";
import "package:photos/models/search/search_result.dart";
import "package:photos/services/folders/device_album_files.dart";
import "package:photos/services/search_query_service.dart";
import "package:photos/services/search_service.dart";
import "package:photos/ui/viewer/search/result/magic_result_screen.dart";
import "package:photos/ui/viewer/search/result/search_result_page.dart";
import "package:photos/ui/viewer/search/search_suggestions.dart";

/// The app's search, but only for the files of one album.
class AlbumSearchPage extends StatefulWidget {
  final DeviceCollection album;

  const AlbumSearchPage(this.album, {super.key});

  @override
  State<AlbumSearchPage> createState() => _AlbumSearchPageState();
}

class _AlbumSearchPageState extends State<AlbumSearchPage> {
  final _logger = Logger("AlbumSearchPage");
  final _searchService = SearchQueryService(SearchService.instance);
  final _debouncer = Debouncer(const Duration(milliseconds: 314));
  final _text = TextEditingController();
  StreamSubscription<List<SearchResult>>? _subscription;
  String _query = "";
  int _generation = 0;
  bool _isSearching = false;
  Object? _error;
  List<GenericSearchResult> _results = [];

  @override
  void initState() {
    super.initState();
    _text.addListener(_onTextChanged);
  }

  @override
  void dispose() {
    _debouncer.cancelDebounceTimer();
    _subscription?.cancel();
    _text.dispose();
    super.dispose();
  }

  void _onTextChanged() {
    final query = _text.text.trim();
    if (query == _query) return;
    final generation = ++_generation;
    _subscription?.cancel();
    setState(() {
      _query = query;
      _results = [];
      _error = null;
      _isSearching = query.isNotEmpty;
    });
    _debouncer.run(() async {
      if (query.isNotEmpty) await _search(query, generation);
    });
  }

  Future<void> _search(String query, int generation) async {
    bool isCurrent() => mounted && generation == _generation;
    if (!isCurrent()) return;
    try {
      final files = await loadDeviceAlbum(widget.album);
      if (!mounted || !isCurrent()) return;
      final localIDs = files.map((file) => file.localID).nonNulls.toSet();
      _subscription = _searchService
          .search(
            context,
            query,
            // Other albums are not a part of this one.
            deviceAlbumSearch: () async => const [],
          )
          .listen(
            (batch) {
              final results = searchResultsWithin(batch, localIDs);
              if (!isCurrent() || results.isEmpty) return;
              setState(() => _results = [..._results, ...results]);
            },
            onDone: () {
              if (isCurrent()) setState(() => _isSearching = false);
            },
          );
    } catch (e, s) {
      _logger.severe("Could not search in the album", e, s);
      if (!isCurrent()) return;
      setState(() {
        _error = e;
        _isSearching = false;
      });
    }
  }

  Future<void> _open(GenericSearchResult result) async {
    FocusScope.of(context).unfocus();
    final filter = result.hierarchicalSearchFilter;
    await routeToPage(
      context,
      filter is MagicFilter
          ? MagicResultScreen(
              result.resultFiles(),
              name: result.name(),
              heroTag: result.heroTag(),
              magicFilter: filter,
              matches:
                  result.params[kSearchMatches] as Map<String, SearchMatch>? ??
                  const {},
            )
          : SearchResultPage(result),
    );
    if (!mounted) return;
    // Files deleted there are gone from the result as well.
    setState(
      () => _results = [
        for (final result in _results)
          if (result.fileCount() > 0) result,
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final strings = context.strings;
    final colors = context.componentColors;
    return Scaffold(
      backgroundColor: colors.backgroundBase,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 8, 16, 12),
              child: Row(
                children: [
                  BackButton(color: colors.textBase),
                  Expanded(
                    child: TextInputComponent(
                      controller: _text,
                      autofocus: true,
                      hintText: strings.albumSearchHint(
                        name: widget.album.name,
                      ),
                      prefix: HugeIcon(
                        icon: HugeIcons.strokeRoundedSearch01,
                        size: 18,
                        color: colors.textLight,
                      ),
                      suffix: _suffix(colors.textLight),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(child: _body(context)),
          ],
        ),
      ),
    );
  }

  Widget _suffix(Color color) {
    if (_isSearching) {
      return SizedBox.square(
        dimension: 18,
        child: CircularProgressIndicator(strokeWidth: 2, color: color),
      );
    }
    if (_query.isEmpty) return const SizedBox.square(dimension: 18);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _text.clear,
      child: HugeIcon(
        icon: HugeIcons.strokeRoundedCancel01,
        size: 18,
        color: color,
      ),
    );
  }

  Widget _body(BuildContext context) {
    final strings = context.strings;
    final colors = context.componentColors;
    if (_results.isEmpty) {
      final error = _error;
      final message = _query.isEmpty
          ? strings.albumSearchTip
          : error != null
          ? withErrorCode(strings.somethingWentWrong, error)
          : _isSearching
          ? null
          : strings.noResultsFound;
      if (message == null) return const SizedBox.shrink();
      return Align(
        alignment: const Alignment(0, -0.5),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Text(
            message,
            textAlign: TextAlign.center,
            style: TextStyles.body.copyWith(color: colors.textLight),
          ),
        ),
      );
    }
    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: EdgeInsets.fromLTRB(
        16,
        0,
        16,
        24 + MediaQuery.paddingOf(context).bottom,
      ),
      children: [
        SearchResultsSectionsWidget(
          results: _results,
          query: _query,
          resultBuilder: (result) => SearchResultsWidgetGenerator(
            result,
            onResultTap: () => _open(result as GenericSearchResult),
          ),
        ),
      ],
    );
  }
}
