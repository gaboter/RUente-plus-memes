import "package:ente_components/ente_components.dart";
import "package:ente_components/hugeicons.dart";
import "package:ente_strings/ente_strings.dart";
import "package:flutter/material.dart";
import "package:package_info_plus/package_info_plus.dart";
import "package:photos/ui/components/gallery_mem_wordmark.dart";
import "package:url_launcher/url_launcher_string.dart";

const _sourceCodeUrl = "https://github.com/gaboter/RUente-plus-memes";
const _upstreamUrl = "https://github.com/ente/ente";
const _licenseUrl = "https://www.gnu.org/licenses/agpl-3.0.html";

class AboutUsPage extends StatelessWidget {
  const AboutUsPage({super.key});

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

  Future<void> _open(String url) =>
      launchUrlString(url, mode: LaunchMode.externalApplication);
}
