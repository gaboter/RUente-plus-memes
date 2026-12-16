import "package:ente_strings/ente_strings.dart";
import "package:flutter/material.dart";
import "package:logging/logging.dart";
import "package:photos/services/app_update_service.dart";

final _logger = Logger("AppUpdateDialog");

/// "Version X is available" with one-tap install.
Future<void> showAppUpdateDialog(BuildContext context, AppUpdateInfo update) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _AppUpdateDialog(update),
  );
}

class _AppUpdateDialog extends StatefulWidget {
  final AppUpdateInfo update;

  const _AppUpdateDialog(this.update);

  @override
  State<_AppUpdateDialog> createState() => _AppUpdateDialogState();
}

class _AppUpdateDialogState extends State<_AppUpdateDialog> {
  final _updater = AppUpdateService.instance;
  double? _progress;
  bool _installing = false;
  bool _needsPermission = false;
  String? _error;

  Future<void> _install() async {
    setState(() {
      _error = null;
      _needsPermission = false;
    });
    if (!await _updater.canInstall()) {
      setState(() => _needsPermission = true);
      return;
    }
    setState(() {
      _installing = true;
      _progress = 0;
    });
    try {
      await _updater.downloadAndInstall(
        widget.update,
        onProgress: (p) {
          if (mounted) setState(() => _progress = p);
        },
      );
      // Android either replaces the app right away or shows its own
      // "Update this app?" screen; this dialog is no longer needed.
      if (mounted) Navigator.of(context).pop();
    } catch (e, s) {
      _logger.warning("Update failed", e, s);
      if (mounted) {
        setState(() {
          _installing = false;
          _error = context.strings.appUpdateFailed;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = context.strings;
    final notes = widget.update.notes.trim();
    return AlertDialog(
      title: Text(strings.appUpdateVersion(version: widget.update.version)),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (notes.isNotEmpty) Text(notes),
            if (_needsPermission) ...[
              const SizedBox(height: 12),
              Text(strings.appUpdateNeedsPermission),
            ],
            if (_installing) ...[
              const SizedBox(height: 16),
              Text(
                _progress != null && _progress! < 1
                    ? strings.downloading
                    : strings.appUpdateInstalling,
              ),
              const SizedBox(height: 8),
              LinearProgressIndicator(
                value: _progress != null && _progress! < 1 ? _progress : null,
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
          ],
        ),
      ),
      actions: [
        if (!_installing)
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(strings.appUpdateLater),
          ),
        if (_needsPermission)
          FilledButton(
            onPressed: () async {
              await _updater.openInstallPermissionSettings();
              if (mounted) setState(() => _needsPermission = false);
            },
            child: Text(strings.appUpdateAllow),
          )
        else if (!_installing)
          FilledButton(
            onPressed: _install,
            child: Text(strings.appUpdateInstall),
          ),
      ],
    );
  }
}
