import "package:ente_components/ente_components.dart";
import "package:ente_components/hugeicons.dart";
import "package:ente_pure_utils/ente_pure_utils.dart";
import "package:ente_strings/ente_strings.dart";
import "package:flutter/material.dart";
import "package:package_info_plus/package_info_plus.dart";
import "package:photos/core/error-reporting/app_errors.dart";
import "package:photos/services/app_update_service.dart";
import "package:photos/ui/components/gallery_mem_wordmark.dart";
import "package:photos/ui/notification/toast.dart";
import "package:photos/ui/settings/about/app_update_dialog.dart";
import "package:photos/ui/settings/about/error_log_page.dart";
import "package:url_launcher/url_launcher_string.dart";

const _sourceCodeUrl = "https://github.com/gaboter/RUente-plus-memes";
const _upstreamUrl = "https://github.com/ente/ente";
const _licenseUrl = "https://www.gnu.org/licenses/agpl-3.0.html";

class AboutUsPage extends StatefulWidget {
  const AboutUsPage({super.key});

  @override
  State<AboutUsPage> createState() => _AboutUsPageState();
}

class _AboutUsPageState extends State<AboutUsPage> {
  bool _autoCheck = true;

  @override
  void initState() {
    super.initState();
    AppUpdateService.instance.isAutoCheckEnabled().then((value) {
      if (mounted) setState(() => _autoCheck = value);
    });
  }

  Future<void> _checkNow() async {
    try {
      final update = await AppUpdateService.instance.checkNow();
      if (!mounted) return;
      if (update == null) {
        showShortToast(context, context.strings.youAreOnTheLatestVersion);
      } else {
        await showAppUpdateDialog(context, update);
      }
    } catch (e) {
      if (mounted) {
        showToast(
          context,
          withErrorCode(context.strings.unableToCheckForUpdatesRightNow, e),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.strings;
    final colors = context.componentColors;
    return SettingsPageScaffold(
      title: l10n.about,
      children: [
        const SizedBox(height: Spacing.lg),
        const Center(child: GalleryMemWordmark(height: 24)),
        const SizedBox(height: Spacing.sm),
        FutureBuilder<PackageInfo>(
          future: PackageInfo.fromPlatform(),
          builder: (context, snapshot) => Center(
            child: Text(
              snapshot.hasData
                  ? l10n.galleryMemVersion(version: snapshot.data!.version)
                  : "",
              style: TextStyles.mini.copyWith(color: colors.textLight),
            ),
          ),
        ),
        const SizedBox(height: Spacing.lg),
        Text(
          l10n.galleryMemAboutDescription,
          textAlign: TextAlign.center,
          style: TextStyles.body.copyWith(color: colors.textLight),
        ),
        const SizedBox(height: Spacing.xxl),
        MenuGroupComponent(
          items: [
            SettingsItem(
              title: l10n.checkForUpdates,
              icon: HugeIcons.strokeRoundedDownload04,
              showOnlyLoadingState: true,
              onTap: _checkNow,
            ),
            SettingsItem(
              title: l10n.appUpdateAutoCheck,
              subtitle: l10n.appUpdateAutoCheckHint,
              icon: HugeIcons.strokeRoundedRefresh,
              trailing: ToggleSwitchComponent.async(
                value: () => _autoCheck,
                onChanged: () async {
                  await AppUpdateService.instance.setAutoCheckEnabled(
                    !_autoCheck,
                  );
                  if (mounted) setState(() => _autoCheck = !_autoCheck);
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: Spacing.lg),
        MenuGroupComponent(
          items: [
            SettingsItem(
              title: l10n.errorLogTitle,
              subtitle: l10n.errorLogSubtitle,
              icon: HugeIcons.strokeRoundedAlert02,
              onTap: () => routeToPage(context, const ErrorLogPage()),
            ),
            SettingsItem(
              title: l10n.galleryMemSourceCode,
              icon: HugeIcons.strokeRoundedGithub,
              onTap: () => _open(_sourceCodeUrl),
            ),
            SettingsItem(
              title: l10n.galleryMemOriginalProject,
              icon: HugeIcons.strokeRoundedLink02,
              onTap: () => _open(_upstreamUrl),
            ),
            SettingsItem(
              title: l10n.galleryMemLicense,
              icon: HugeIcons.strokeRoundedLicense,
              onTap: () => _open(_licenseUrl),
            ),
          ],
        ),
      ],
    );
  }

  static Future<void> _open(String url) =>
      launchUrlString(url, mode: LaunchMode.externalApplication);
}
