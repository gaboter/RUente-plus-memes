import "package:ente_components/ente_components.dart";
import "package:ente_strings/ente_strings.dart";
import "package:flutter/material.dart";
import "package:photos/service_locator.dart";
import "package:photos/settings/local_settings.dart";

/// From what confidence photos are found by their content. The same percents
/// are in the details of a photo opened from the search.
class SearchSensitivityWidget extends StatefulWidget {
  const SearchSensitivityWidget({super.key});

  @override
  State<SearchSensitivityWidget> createState() =>
      _SearchSensitivityWidgetState();
}

class _SearchSensitivityWidgetState extends State<SearchSensitivityWidget> {
  int _percent = localSettings.searchMinimumConfidence;

  void _set(int percent) {
    setState(() => _percent = percent);
    localSettings.setSearchMinimumConfidence(percent).ignore();
  }

  @override
  Widget build(BuildContext context) {
    final strings = context.strings;
    final colors = context.componentColors;
    const standard = LocalSettings.kDefaultSearchMinimumConfidence;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                strings.searchSensitivity(percent: _percent),
                style: TextStyles.body.copyWith(color: colors.textBase),
              ),
            ),
            if (_percent != standard)
              TextButton(
                onPressed: () => _set(standard),
                child: Text(strings.reset),
              ),
          ],
        ),
        Slider(
          value: _percent.toDouble(),
          min: 10,
          max: 95,
          divisions: 17,
          label: "$_percent%",
          onChanged: (value) => setState(() => _percent = value.round()),
          onChangeEnd: (value) => _set(value.round()),
        ),
        Text(
          strings.searchSensitivityHint,
          style: TextStyles.mini.copyWith(color: colors.textLight),
        ),
      ],
    );
  }
}
