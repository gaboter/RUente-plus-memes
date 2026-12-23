import "package:flutter_test/flutter_test.dart";
import "package:photos/core/error-reporting/app_errors.dart";

void main() {
  final errors = AppErrors.instance;
  setUp(errors.clear);

  test("the same failure keeps its code whatever ids are in it", () {
    final a = errors.record(
      source: "Mover",
      message: "file 12 failed",
      error: const FormatException("bad 1"),
    );
    final b = errors.record(
      source: "Mover",
      message: "file 345 failed",
      error: const FormatException("bad 2"),
    );
    expect(b.code, a.code);
    expect(a.code, matches(RegExp(r"^E-[0-9A-F]{4}$")));
    expect(errors.all, hasLength(1));
    expect(errors.all.single.count, 2);
  });

  test("a caught error is shown with the code it was logged with", () {
    final error = RangeError.index(3, <int>[]);
    final logged = errors.record(
      source: "Memes",
      message: "Failed to find memes",
      error: error,
    );
    final shown = withErrorCode("Something went wrong", error);
    expect(shown, startsWith("Something went wrong (${logged.code})\n"));
    expect(shown, contains("RangeError"));
    expect(errors.all, hasLength(1));
  });

  test("a message without any logged error still gets a code", () {
    expect(withRecentError("Not moved"), "Not moved");
    expect(
      withErrorCode("Something went wrong"),
      matches(RegExp(r"^Something went wrong \(E-[0-9A-F]{4}\)$")),
    );
  });
}
