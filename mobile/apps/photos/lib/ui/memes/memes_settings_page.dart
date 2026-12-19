import "dart:io";

import "package:ente_components/ente_components.dart";
import "package:ente_components/hugeicons.dart";
import "package:ente_pure_utils/ente_pure_utils.dart";
import "package:ente_strings/ente_strings.dart";
import "package:flutter/material.dart";
import "package:intl/intl.dart";
import "package:photos/services/memes/meme_classifier_service.dart";
import "package:photos/services/memes/meme_move_service.dart";
import "package:photos/services/notification_service.dart";
import "package:photos/ui/folders/app_snack_bar.dart";
import "package:photos/ui/memes/meme_preview_page.dart";

class MemesSettingsPage extends StatefulWidget {
  const MemesSettingsPage({super.key});

  @override
  State<MemesSettingsPage> createState() => _MemesSettingsPageState();
}

class _MemesSettingsPageState extends State<MemesSettingsPage>
    with WidgetsBindingObserver {
  final _classifier = MemeClassifierService.instance;
  double? _threshold;
  bool? _auto;
  bool _askDownloads = false;
  bool _canManageMedia = true;
  bool _batteryFree = true;
  int _labels = 0;
  List<MemeMoveBatch> _journal = const [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _reload();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Back from a system settings screen: show the new state.
    if (state == AppLifecycleState.resumed) _reload();
  }

  Future<void> _reload() async {
    await MemeMoveService.instance.importNotificationInbox();
    final askDownloads = await MemeMoveService.instance
        .isDownloadWatchEnabled();
    final canManageMedia =
        !Platform.isAndroid || await MemeMoveService.instance.canManageMedia();
    final batteryFree =
        !Platform.isAndroid ||
        await MemeMoveService.instance.isIgnoringBatteryOptimizations();
    final threshold = await _classifier.getThreshold();
    final auto = await _classifier.isAutoAfterIndexingEnabled();
    final labels = await _classifier.labelCount();
    final journal = await MemeMoveService.instance.getJournal();
    if (!mounted) return;
    setState(() {
      _threshold = threshold;
      _auto = auto;
      _askDownloads = askDownloads;
      _canManageMedia = canManageMedia;
      _batteryFree = batteryFree;
      _labels = labels;
      _journal = journal;
    });
  }

  @override
  Widget build(BuildContext context) {
    final strings = context.strings;
    final colors = context.componentColors;
    final threshold = _threshold;
    final dateFormat = DateFormat.yMMMd(
      Localizations.localeOf(context).toString(),
    ).add_Hm();
    return SettingsPageScaffold(
      title: strings.memesTitle,
      children: [
        Text(
          strings.memesDescription,
          style: TextStyles.body.copyWith(color: colors.textLight),
        ),
        const SizedBox(height: 16),
        ButtonComponent(
          label: strings.memesFind,
          shouldSurfaceExecutionStates: false,
          onTap: () async {
            await routeToPage(context, const MemePreviewPage());
            await _reload();
          },
        ),
        const SizedBox(height: 16),
        SettingsItem(
          title: strings.memesAutoAfterIndexing,
          icon: HugeIcons.strokeRoundedMagicWand01,
          trailing: ToggleSwitchComponent.async(
            value: () => _auto ?? false,
            onChanged: () async {
              await _classifier.setAutoAfterIndexing(!(_auto ?? false));
              await _reload();
            },
          ),
        ),
        const SizedBox(height: 8),
        SettingsItem(
          title: strings.memesAskDownloads,
          icon: HugeIcons.strokeRoundedNotification01,
          trailing: ToggleSwitchComponent.async(
            value: () => _askDownloads,
            onChanged: () async {
              final enable = !_askDownloads;
              if (enable) {
                await NotificationService.instance.requestPermissions(context);
              }
              await MemeMoveService.instance.setDownloadWatchEnabled(enable);
              await _reload();
            },
          ),
        ),
        const SizedBox(height: 4),
        Text(
          strings.memesAskDownloadsHint,
          style: TextStyles.mini.copyWith(color: colors.textLight),
        ),
        if (_askDownloads && !_canManageMedia) ...[
          const SizedBox(height: 8),
          SettingsItem(
            title: strings.memesAllowWithoutConfirmation,
            subtitle: strings.memesAllowWithoutConfirmationHint,
            icon: HugeIcons.strokeRoundedSecurityCheck,
            onTap: () async {
              await MemeMoveService.instance.requestManageMedia();
            },
          ),
        ],
        if (_askDownloads && !_batteryFree) ...[
          const SizedBox(height: 8),
          SettingsItem(
            title: strings.memesBatteryTitle,
            subtitle: strings.memesBatteryHint,
            icon: HugeIcons.strokeRoundedBatteryFull,
            onTap: () =>
                MemeMoveService.instance.requestIgnoreBatteryOptimizations(),
          ),
        ],
        if (_askDownloads) ...[
          const SizedBox(height: 8),
          SettingsItem(
            title: strings.memesAutostartTitle,
            subtitle: strings.memesAutostartHint,
            icon: HugeIcons.strokeRoundedRepeat,
            onTap: () => MemeMoveService.instance.openAutostartSettings(),
          ),
        ],
        const SizedBox(height: 16),
        if (threshold != null) ...[
          Text(
            "${strings.memesSensitivity}: ${threshold.toStringAsFixed(2)}",
            style: TextStyles.body,
          ),
          Slider(
            value: threshold,
            min: 0.3,
            max: 0.9,
            divisions: 12,
            label: threshold.toStringAsFixed(2),
            onChanged: (value) => setState(() => _threshold = value),
            onChangeEnd: _classifier.setThreshold,
          ),
          Text(
            strings.memesSensitivityHint,
            style: TextStyles.mini.copyWith(color: colors.textLight),
          ),
        ],
        const SizedBox(height: 24),
        SettingsItem(
          title: strings.memesTrainingInfo(count: _labels),
          icon: HugeIcons.strokeRoundedAiBrain01,
        ),
        if (_labels > 0) ...[
          const SizedBox(height: 8),
          SettingsItem(
            title: strings.memesResetTraining,
            icon: HugeIcons.strokeRoundedDelete02,
            isDestructive: true,
            onTap: () async {
              await _classifier.resetTraining();
              await _reload();
            },
          ),
        ],
        const SizedBox(height: 24),
        Text(strings.memesHistory, style: TextStyles.body),
        const SizedBox(height: 8),
        if (_journal.isEmpty)
          Text(
            strings.memesHistoryEmpty,
            style: TextStyles.mini.copyWith(color: colors.textLight),
          ),
        for (final batch in _journal) ...[
          SettingsItem(
            title: strings.memesHistoryEntry(
              count: batch.sources.length,
              date: dateFormat.format(batch.time),
            ),
            icon: HugeIcons.strokeRoundedFolderTransfer,
            trailing: TextButton(
              onPressed: () async {
                final messenger = ScaffoldMessenger.of(context);
                final restored = await MemeMoveService.instance.undo(batch.id);
                messenger.showSnackBar(
                  appSnackBar(
                    content: Text(strings.memesUndone(count: restored)),
                  ),
                );
                await _reload();
              },
              child: Text(strings.undo),
            ),
          ),
          const SizedBox(height: 8),
        ],
        const SizedBox(height: 60),
      ],
    );
  }
}
