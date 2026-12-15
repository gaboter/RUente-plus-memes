import "dart:io";

import "package:dio/dio.dart";
import "package:logging/logging.dart";

/// Gallery Mem works offline. All Dart-side network access is refused,
/// except inside a scope that allows a fixed set of hosts: ML model
/// downloads ([_modelHosts], user-initiated) and the app update check
/// against GitHub releases ([_updateHosts], at most daily, can be disabled).
abstract final class NetworkPolicy {
  static final _logger = Logger("NetworkPolicy");

  static const Set<String> _modelHosts = {
    "models.ente.com",
    "huggingface.co",
    "cdn-lfs.huggingface.co",
    "cdn-lfs.hf.co",
    "cas-bridge.xethub.hf.co",
    "github.com",
    "objects.githubusercontent.com",
    "release-assets.githubusercontent.com",
  };

  static const Set<String> _updateHosts = {
    "api.github.com",
    "github.com",
    "objects.githubusercontent.com",
    "release-assets.githubusercontent.com",
  };

  static final List<Set<String>> _activeScopes = [];

  static bool get isModelDownloadActive =>
      _activeScopes.any((scope) => identical(scope, _modelHosts));

  static bool isAllowed(Uri uri) => isHostAllowed(uri.host);

  static bool isHostAllowed(String host) {
    final lower = host.toLowerCase();
    final allowed = _activeScopes.any((scope) => scope.contains(lower));
    if (!allowed) {
      _logger.info("Blocked network access to $host");
    }
    return allowed;
  }

  static Future<T> _runScoped<T>(
    Set<String> hosts,
    Future<T> Function() action,
  ) async {
    _activeScopes.add(hosts);
    try {
      return await action();
    } finally {
      _activeScopes.remove(hosts);
    }
  }

  /// Runs [action] with model-host downloads allowed.
  static Future<T> runModelDownload<T>(Future<T> Function() action) =>
      _runScoped(_modelHosts, action);

  /// Runs [action] with GitHub (update check and APK download) allowed.
  static Future<T> runUpdateCheck<T>(Future<T> Function() action) =>
      _runScoped(_updateHosts, action);
}

class OfflineBlockedException implements Exception {
  final String host;

  const OfflineBlockedException(this.host);

  @override
  String toString() => "OfflineBlockedException: network access to $host";
}

/// Rejects every dio request the [NetworkPolicy] does not allow.
class OfflineGuardInterceptor extends Interceptor {
  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    if (NetworkPolicy.isAllowed(options.uri)) {
      handler.next(options);
      return;
    }
    handler.reject(
      DioException(
        requestOptions: options,
        error: OfflineBlockedException(options.uri.host),
        type: DioExceptionType.connectionError,
      ),
    );
  }
}

/// Applies the [NetworkPolicy] to every `dart:io` [HttpClient].
class OfflineHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    client.connectionFactory = (Uri uri, String? proxyHost, int? proxyPort) {
      if (!NetworkPolicy.isAllowed(uri)) {
        return Future.error(OfflineBlockedException(uri.host));
      }
      final host = proxyHost ?? uri.host;
      final port = proxyPort ?? uri.port;
      if (uri.scheme == "https" && proxyHost == null) {
        return SecureSocket.startConnect(host, port, context: context);
      }
      return Socket.startConnect(host, port);
    };
    return client;
  }
}
