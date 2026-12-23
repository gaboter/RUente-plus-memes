import "package:flutter/foundation.dart";
import "package:flutter/material.dart";
import "package:fluttertoast/fluttertoast.dart";
import "package:logging/logging.dart";
import "package:photos/core/error-reporting/app_errors.dart";
import "package:photos/core/exceptions.dart";
import "package:photos/core/network/offline_guard.dart";

final _logger = Logger("Unhandled");
final _shownAt = <String, DateTime>{};

/// Errors nobody caught: they go to the error log, and the user sees a code
/// instead of nothing (or of an empty grey box).
void installUnhandledErrorReporting() {
  final previousFlutterError = FlutterError.onError;
  FlutterError.onError = (details) {
    previousFlutterError?.call(details);
    _logger.severe(
      details.context?.toString() ?? "Flutter error",
      details.exception,
      details.stack,
    );
  };

  final dispatcher = WidgetsBinding.instance.platformDispatcher;
  final previousPlatformError = dispatcher.onError;
  dispatcher.onError = (error, stack) {
    _logger.severe("Unhandled error", error, stack);
    _show(error);
    return previousPlatformError?.call(error, stack) ?? false;
  };

  if (kReleaseMode) {
    ErrorWidget.builder = (details) {
      final entry = AppErrors.instance.record(
        source: "Unhandled",
        message: details.context?.toString() ?? "Flutter error",
        error: details.exception,
        stack: details.stack,
      );
      return Directionality(
        textDirection: TextDirection.ltr,
        child: ColoredBox(
          color: const Color(0xFF3A2A2A),
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Text(
              "${entry.code}\n${entry.summary}",
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                decoration: TextDecoration.none,
              ),
            ),
          ),
        ),
      );
    };
  }
}

void _show(Object error) {
  // Expected: the offline guard at work, or handled where it happened.
  if (error is LocallyHandledError ||
      error is OfflineBlockedException ||
      error.toString().contains("OfflineBlockedException")) {
    return;
  }
  if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
    return;
  }
  final entry = AppErrors.instance.recent;
  if (entry == null) return;
  final now = DateTime.now();
  final last = _shownAt[entry.code];
  if (last != null && now.difference(last) < const Duration(minutes: 5)) {
    return;
  }
  _shownAt[entry.code] = now;
  Fluttertoast.showToast(
    msg: "${entry.code}: ${entry.summary}",
    toastLength: Toast.LENGTH_LONG,
  ).ignore();
}
