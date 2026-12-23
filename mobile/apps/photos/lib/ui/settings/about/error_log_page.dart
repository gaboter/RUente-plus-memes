import "package:ente_components/ente_components.dart";
import "package:ente_strings/ente_strings.dart";
import "package:flutter/material.dart";
import "package:flutter/services.dart";
import "package:package_info_plus/package_info_plus.dart";
import "package:photos/core/error-reporting/app_errors.dart";
import "package:photos/ui/folders/app_snack_bar.dart";

/// The last errors with their codes; a tap copies one for a report.
class ErrorLogPage extends StatefulWidget {
  const ErrorLogPage({super.key});

  @override
  State<ErrorLogPage> createState() => _ErrorLogPageState();
}

class _ErrorLogPageState extends State<ErrorLogPage> {
  Future<void> _copy(Iterable<AppError> errors) async {
    final messenger = ScaffoldMessenger.of(context);
    final copied = context.strings.errorLogCopied;
    final info = await PackageInfo.fromPlatform();
    await Clipboard.setData(
      ClipboardData(
        text: [
          "Gallery Mem ${info.version}+${info.buildNumber}",
          for (final e in errors) e.report,
        ].join("\n\n"),
      ),
    );
    messenger.showSnackBar(
      appSnackBar(icon: Icons.copy_rounded, content: Text(copied)),
    );
  }

  Future<void> _clear() async {
    await AppErrors.instance.clear();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final strings = context.strings;
    final colors = context.componentColors;
    final errors = AppErrors.instance.all;
    final small = TextStyles.mini.copyWith(color: colors.textLight);
    return Scaffold(
      appBar: AppBar(
        title: Text(strings.errorLogTitle),
        actions: [
          if (errors.isNotEmpty) ...[
            IconButton(
              tooltip: strings.errorLogCopyAll,
              onPressed: () => _copy(errors),
              icon: const Icon(Icons.copy_all_rounded),
            ),
            IconButton(
              tooltip: strings.errorLogClear,
              onPressed: _clear,
              icon: const Icon(Icons.delete_outline_rounded),
            ),
          ],
        ],
      ),
      body: errors.isEmpty
          ? Center(child: Text(strings.errorLogEmpty, style: small))
          : ListView.separated(
              padding: EdgeInsets.only(
                bottom: MediaQuery.viewPaddingOf(context).bottom + 16,
              ),
              itemCount: errors.length + 1,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (context, index) {
                if (index == 0) {
                  return Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(strings.errorLogHint, style: small),
                  );
                }
                final error = errors[index - 1];
                final time = MaterialLocalizations.of(context);
                return ListTile(
                  onTap: () => _copy([error]),
                  title: Text(
                    "${error.code}${error.count > 1 ? " ×${error.count}" : ""}"
                    " · ${error.source}",
                    style: TextStyles.body.copyWith(color: colors.textBase),
                  ),
                  subtitle: Text(
                    "${time.formatShortDate(error.time)} "
                    "${time.formatTimeOfDay(TimeOfDay.fromDateTime(error.time), alwaysUse24HourFormat: true)}\n"
                    "${error.message}\n${error.summary}",
                    maxLines: 6,
                    overflow: TextOverflow.ellipsis,
                    style: small,
                  ),
                );
              },
            ),
    );
  }
}
