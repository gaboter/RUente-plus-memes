import "dart:io";

import "package:dio/dio.dart";
import "package:flutter/services.dart";
import "package:logging/logging.dart";
import "package:package_info_plus/package_info_plus.dart";
import "package:path_provider/path_provider.dart";
import "package:photos/core/network/offline_guard.dart";
import "package:shared_preferences/shared_preferences.dart";

class AppUpdateInfo {
  final String version;
  final String notes;
  final String apkUrl;
  final int apkSize;

  const AppUpdateInfo({
    required this.version,
    required this.notes,
    required this.apkUrl,
    required this.apkSize,
  });
}

/// Checks GitHub releases of the Gallery Mem repository for a newer app
/// version (tags `app-v<version>`) and installs it in place.
///
/// Network access is allowed only inside [NetworkPolicy.runUpdateCheck] and
/// only to GitHub hosts; the automatic check runs at most once a day and can
/// be turned off.
class AppUpdateService {
  AppUpdateService._();

  static final instance = AppUpdateService._();

  static const _repo = "gaboter/RUente-plus-memes";
  static const _tagPrefix = "app-v";
  static const _kEnabled = "updates.auto_check";
  static const _kLastCheck = "updates.last_check";
  static const _checkInterval = Duration(hours: 24);
  static const _channel = MethodChannel("gallerymem/updater");

  final _logger = Logger("AppUpdateService");
  final _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(minutes: 5),
      headers: {"Accept": "application/vnd.github+json"},
    ),
  )..interceptors.add(OfflineGuardInterceptor());

  Future<bool> isAutoCheckEnabled() async =>
      (await SharedPreferences.getInstance()).getBool(_kEnabled) ?? true;

  Future<void> setAutoCheckEnabled(bool enabled) async =>
      (await SharedPreferences.getInstance()).setBool(_kEnabled, enabled);

  /// Daily check on app open. Returns an update or null.
  Future<AppUpdateInfo?> checkDaily() async {
    if (!Platform.isAndroid || !await isAutoCheckEnabled()) return null;
    final prefs = await SharedPreferences.getInstance();
    final now = DateTime.now().millisecondsSinceEpoch;
    final last = prefs.getInt(_kLastCheck) ?? 0;
    if (now - last < _checkInterval.inMilliseconds) return null;
    await prefs.setInt(_kLastCheck, now);
    try {
      return await checkNow();
    } catch (e, s) {
      _logger.info("Daily update check failed", e, s);
      return null;
    }
  }

  /// Asks GitHub for the newest app release; throws on network errors.
  Future<AppUpdateInfo?> checkNow() => NetworkPolicy.runUpdateCheck(() async {
    final response = await _dio.get<List<dynamic>>(
      "https://api.github.com/repos/$_repo/releases",
      queryParameters: {"per_page": 20},
    );
    final releases = (response.data ?? const []).cast<Map<String, dynamic>>();
    final current = (await PackageInfo.fromPlatform()).version;
    final abis = await _abis();
    // GitHub does not list releases in version order; take the newest.
    Map<String, dynamic>? newest;
    String? newestVersion;
    for (final release in releases) {
      final tag = release["tag_name"] as String? ?? "";
      if (release["draft"] == true || release["prerelease"] == true) continue;
      if (!tag.startsWith(_tagPrefix)) continue;
      final version = tag.substring(_tagPrefix.length);
      if (newestVersion == null ||
          compareVersions(version, newestVersion) > 0) {
        newest = release;
        newestVersion = version;
      }
    }
    if (newest == null || newestVersion == null) return null;
    if (compareVersions(newestVersion, current) <= 0) return null;
    final asset = _pickAsset(
      (newest["assets"] as List? ?? const []).cast<Map<String, dynamic>>(),
      abis,
    );
    if (asset == null) {
      _logger.warning("Release $newestVersion has no APK for $abis");
      return null;
    }
    return AppUpdateInfo(
      version: newestVersion,
      notes: newest["body"] as String? ?? "",
      apkUrl: asset["browser_download_url"] as String,
      apkSize: asset["size"] as int? ?? 0,
    );
  });

  /// Whether Android lets the app install packages (asked once per device).
  Future<bool> canInstall() async =>
      await _channel.invokeMethod<bool>("canInstall") ?? false;

  Future<void> openInstallPermissionSettings() =>
      _channel.invokeMethod("openInstallSettings");

  /// Downloads the APK and hands it to the system installer.
  Future<void> downloadAndInstall(
    AppUpdateInfo update, {
    void Function(double progress)? onProgress,
  }) async {
    final dir = await getTemporaryDirectory();
    final file = File("${dir.path}/gallery-mem-update.apk");
    if (await file.exists()) await file.delete();
    await NetworkPolicy.runUpdateCheck(
      () => _dio.download(
        update.apkUrl,
        file.path,
        onReceiveProgress: (received, total) {
          final size = total > 0 ? total : update.apkSize;
          if (size > 0) onProgress?.call(received / size);
        },
      ),
    );
    if (update.apkSize > 0 && await file.length() != update.apkSize) {
      throw StateError("Downloaded APK has an unexpected size");
    }
    await _channel.invokeMethod("install", {"path": file.path});
  }

  Future<List<String>> _abis() async =>
      (await _channel.invokeListMethod<String>("abis")) ?? const [];

  Map<String, dynamic>? _pickAsset(
    List<Map<String, dynamic>> assets,
    List<String> abis,
  ) {
    final apks = assets
        .where((a) => (a["name"] as String? ?? "").endsWith(".apk"))
        .toList();
    for (final abi in abis) {
      for (final asset in apks) {
        if ((asset["name"] as String).contains(abi)) return asset;
      }
    }
    for (final asset in apks) {
      if ((asset["name"] as String).contains("universal")) return asset;
    }
    return apks.length == 1 ? apks.first : null;
  }

  /// Compares dotted versions ("0.2.0" vs "0.10.1"); build suffixes ignored.
  static int compareVersions(String a, String b) {
    List<int> parts(String v) => v
        .split("+")
        .first
        .split(".")
        .map((p) => int.tryParse(p.replaceAll(RegExp(r"[^0-9]"), "")) ?? 0)
        .toList();
    final x = parts(a);
    final y = parts(b);
    for (var i = 0; i < 3; i++) {
      final dx = i < x.length ? x[i] : 0;
      final dy = i < y.length ? y[i] : 0;
      if (dx != dy) return dx.compareTo(dy);
    }
    return 0;
  }
}
