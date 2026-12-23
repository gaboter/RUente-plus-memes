import "dart:async";
import "dart:convert";

import "package:shared_preferences/shared_preferences.dart";

/// One error, kept on the device so the user can report it.
class AppError {
  final DateTime time;

  /// Logger or screen it came from.
  final String source;
  final String message;
  final String type;
  final String details;
  final String stack;
  int count;

  AppError({
    required this.time,
    required this.source,
    required this.message,
    required this.type,
    required this.details,
    this.stack = "",
    this.count = 1,
  });

  /// Short and stable: the same failure always has the same code. Numbers
  /// (ids, sizes) are left out of it.
  late final String code = _code();

  String _code() {
    var hash = 0x811c9dc5;
    final text = "$source|$message|$type".replaceAll(RegExp(r"\d+"), "#");
    for (final unit in text.codeUnits) {
      hash = ((hash ^ unit) * 0x01000193) & 0xffffffff;
    }
    final short = (hash ^ (hash >> 16)) & 0xffff;
    return "E-${short.toRadixString(16).toUpperCase().padLeft(4, "0")}";
  }

  /// First line of what went wrong, short enough for a toast.
  String get summary {
    final line = details.trim().split("\n").first;
    final text = line.isEmpty
        ? (type.isEmpty ? message : type)
        : line.startsWith(type)
        ? line
        : "$type: $line";
    return text.length > 160 ? "${text.substring(0, 160)}…" : text;
  }

  String get report => [
    "$code · ${time.toIso8601String().split(".").first}"
        "${count > 1 ? " · ×$count" : ""}",
    "[$source] $message",
    if (type.isNotEmpty || details.isNotEmpty) "$type: $details",
    if (stack.isNotEmpty) stack,
  ].join("\n");

  Map<String, dynamic> toJson() => {
    "t": time.millisecondsSinceEpoch,
    "s": source,
    "m": message,
    "y": type,
    "d": details,
    "k": stack,
    "c": count,
  };

  static AppError fromJson(Map<String, dynamic> json) => AppError(
    time: DateTime.fromMillisecondsSinceEpoch(json["t"] as int),
    source: json["s"] as String,
    message: json["m"] as String,
    type: json["y"] as String,
    details: json["d"] as String,
    stack: json["k"] as String,
    count: json["c"] as int,
  );
}

/// The last errors of the app, newest first. Everything logged with an error
/// ends up here (see SuperLogging). Never leaves the device by itself.
class AppErrors {
  AppErrors._();

  static final instance = AppErrors._();

  static const _kErrors = "app.errors";
  static const _maxErrors = 60;
  static const _maxDetails = 1500;
  static const _maxFrames = 8;

  final List<AppError> _errors = [];
  Object? _lastObject;
  AppError? _lastRecorded;
  DateTime? _lastRecordedAt;
  SharedPreferences? _prefs;
  Timer? _saveTimer;

  List<AppError> get all => List.unmodifiable(_errors);

  /// Loads earlier errors; until then nothing is saved.
  Future<void> init() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kErrors);
      if (raw != null) {
        _errors.addAll([
          for (final entry in jsonDecode(raw) as List)
            AppError.fromJson(entry as Map<String, dynamic>),
        ]);
      }
      _prefs = prefs;
    } catch (_) {
      // The error log must never be the reason the app does not start.
    }
  }

  AppError record({
    required String source,
    required String message,
    Object? error,
    StackTrace? stack,
  }) {
    final now = DateTime.now();
    final last = _lastRecorded;
    if (error != null && identical(error, _lastObject) && last != null) {
      // The same failure passing through several handlers.
      _lastRecordedAt = now;
      return last;
    }
    final details = error?.toString() ?? "";
    var entry = AppError(
      time: now,
      source: source,
      message: message,
      type: error?.runtimeType.toString() ?? "",
      details: details.length > _maxDetails
          ? details.substring(0, _maxDetails)
          : details,
      stack: (stack ?? StackTrace.empty)
          .toString()
          .trim()
          .split("\n")
          .take(_maxFrames)
          .join("\n"),
    );
    final known = _errors.indexWhere((e) => e.code == entry.code);
    if (known >= 0) entry = entry..count = _errors.removeAt(known).count + 1;
    _errors.insert(0, entry);
    if (_errors.length > _maxErrors) _errors.removeLast();
    _lastObject = error;
    _lastRecorded = entry;
    _lastRecordedAt = now;
    _scheduleSave();
    return entry;
  }

  /// The error logged just now, if any.
  AppError? get recent {
    final at = _lastRecordedAt;
    if (at == null || DateTime.now().difference(at).inSeconds > 3) return null;
    return _lastRecorded;
  }

  Future<void> clear() async {
    _errors.clear();
    _lastRecorded = null;
    _lastObject = null;
    await _prefs?.remove(_kErrors);
  }

  void _scheduleSave() {
    final prefs = _prefs;
    if (prefs == null || (_saveTimer?.isActive ?? false)) return;
    _saveTimer = Timer(const Duration(seconds: 1), () {
      prefs
          .setString(
            _kErrors,
            jsonEncode([for (final e in _errors) e.toJson()]),
          )
          .ignore();
    });
  }
}

/// [text] plus the code and the first line of the error, for messages like
/// "Something went wrong". Without [error] it uses the error logged just
/// before; if there is none, the message itself gets a code.
String withErrorCode(String text, [Object? error]) {
  final errors = AppErrors.instance;
  final entry = error != null
      ? errors.record(source: "ui", message: text, error: error)
      : errors.recent ??
            errors.record(
              source: "ui",
              message: text,
              stack: StackTrace.current,
            );
  final summary = entry.summary;
  return summary == text
      ? "$text (${entry.code})"
      : "$text (${entry.code})\n$summary";
}

/// Like [withErrorCode], but leaves [text] alone when nothing was logged
/// (for example, the user just declined a request).
String withRecentError(String text) =>
    AppErrors.instance.recent == null ? text : withErrorCode(text);
