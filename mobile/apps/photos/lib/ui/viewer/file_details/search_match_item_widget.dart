import "package:ente_components/ente_components.dart";
import "package:ente_components/hugeicons.dart";
import "package:ente_strings/ente_strings.dart";
import "package:flutter/material.dart";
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
    final confidence = match.confidence;
    final title = confidence != null
        ? strings.searchMatchConfidence(percent: (confidence * 100).round())
        : switch (match.text!) {
            ImageTextMatch.phrase => strings.searchMatchTextPhrase,
            ImageTextMatch.words => strings.searchMatchTextWords,
            ImageTextMatch.similar => strings.searchMatchTextSimilar,
          };
    final style = TextStyles.mini.copyWith(color: colors.textLight);
    return InfoItemWidget(
      key: const ValueKey("Search match"),
      leadingIconWidget: HugeIcon(
        icon: confidence != null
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
            if (confidence != null)
              strings.searchMatchMinimum(
                percent: localSettings.searchMinimumConfidence,
              ),
          ].join("\n"),
          style: style,
        ),
      ],
      useMenuStyle: true,
    );
  }
}
