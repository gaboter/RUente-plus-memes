import "package:ente_components/ente_components.dart";
import "package:ente_components/hugeicons.dart";
import "package:ente_strings/ente_strings.dart";
import "package:flutter/material.dart";
import "package:intl/intl.dart";
import "package:photos/models/search/search_match.dart";
import "package:photos/service_locator.dart";
import "package:photos/ui/components/info_item_widget.dart";

/// How sure the network is that the photo fits the search it was opened from.
class SearchMatchItemWidget extends StatelessWidget {
  final SearchMatch match;

  const SearchMatchItemWidget(this.match, {super.key});

  @override
  Widget build(BuildContext context) {
    final strings = context.strings;
    final colors = context.componentColors;
    final similarity = match.similarity;
    final String title;
    final String details;
    if (similarity != null) {
      title = strings.searchMatchConfidence(
        percent: (SearchMatch.confidence(similarity) * 100).round(),
      );
      details = strings.searchMatchSimilarity(
        value: NumberFormat.decimalPatternDigits(
          locale: Localizations.localeOf(context).toLanguageTag(),
          decimalDigits: 3,
        ).format(similarity),
        percent: localSettings.searchMinimumConfidence,
      );
    } else {
      title = switch (match.text!) {
        ImageTextMatch.phrase => strings.searchMatchTextPhrase,
        ImageTextMatch.words => strings.searchMatchTextWords,
        ImageTextMatch.similar => strings.searchMatchTextSimilar,
      };
      details = "";
    }
    final style = TextStyles.mini.copyWith(color: colors.textLight);
    return InfoItemWidget(
      key: const ValueKey("Search match"),
      leadingIconWidget: HugeIcon(
        icon: similarity != null
            ? HugeIcons.strokeRoundedSparkles
            : HugeIcons.strokeRoundedText,
        size: IconSizes.small,
        color: colors.textLight,
      ),
      title: title,
      subtitleSection: [
        Text(
          [
            strings.searchMatchQuery(query: match.query),
            if (details.isNotEmpty) details,
          ].join("\n"),
          style: style,
        ),
      ],
      useMenuStyle: true,
    );
  }
}
