import "dart:math";

import "package:photos/models/search/search_match.dart";

/// Latin letters (and a few symbols) that look like Russian ones. Recognition
/// mixes them up ("HET" for "НЕТ"), so both the text and the query are written
/// with one set of letters before they are compared.
const _lookalikes = {
  "a": "а",
  "b": "в",
  "c": "с",
  "e": "е",
  "h": "н",
  "k": "к",
  "m": "м",
  "o": "о",
  "p": "р",
  "t": "т",
  "x": "х",
  "y": "у",
  "0": "о",
  "δ": "д",
  "ё": "е",
  "й": "и",
};

final _separators = RegExp(r"[^\p{L}\p{N}]+", unicode: true);

/// Lower case, one alphabet, words separated by single spaces.
String foldImageText(String text) {
  final buffer = StringBuffer();
  for (final rune in text.toLowerCase().runes) {
    final char = String.fromCharCode(rune);
    buffer.write(_lookalikes[char] ?? char);
  }
  return buffer.toString().replaceAll(_separators, " ").trim();
}

/// What the user typed, ready to be compared with many texts.
class ImageTextQuery {
  final List<String> _words;
  final String _phrase;

  ImageTextQuery._(this._words) : _phrase = _words.join();

  factory ImageTextQuery(String query) => ImageTextQuery._([
    for (final word in foldImageText(query).split(" "))
      if (word.isNotEmpty) word,
  ]);

  bool get isEmpty => _phrase.length < 2;

  /// How well [foldedText] (see [foldImageText]) fits; null if it does not.
  ImageTextMatch? score(String foldedText) {
    if (isEmpty || foldedText.isEmpty) return null;
    // Recognition also loses spaces, so longer pieces are looked up without.
    final squashed = foldedText.replaceAll(" ", "");
    if (_phrase.length >= 6 && squashed.contains(_phrase)) {
      return ImageTextMatch.phrase;
    }

    // A long phrase typed from memory may have a wrong word in it.
    var missesLeft = _words.length ~/ 4;
    var result = ImageTextMatch.words;
    for (final word in _words) {
      final match = _scoreWord(word, foldedText, squashed);
      if (match == null && missesLeft-- == 0) return null;
      if (match != ImageTextMatch.words) result = ImageTextMatch.similar;
    }
    return result;
  }

  static ImageTextMatch? _scoreWord(String word, String text, String squashed) {
    if (word.length <= 3) {
      return " $text ".contains(" $word ") ? ImageTextMatch.words : null;
    }
    if (" $text".contains(" $word")) return ImageTextMatch.words;
    if (word.length <= 5) {
      return text.split(" ").any((token) => _isCloseToken(word, token))
          ? ImageTextMatch.similar
          : null;
    }
    if (squashed.contains(word)) return ImageTextMatch.words;
    // Another form of the word: "работать", "работаю".
    if (" $text".contains(" ${word.substring(0, word.length - 2)}")) {
      return ImageTextMatch.similar;
    }
    return containsApproximately(squashed, word, word.length >= 9 ? 2 : 1)
        ? ImageTextMatch.similar
        : null;
  }

  static bool _isCloseToken(String word, String token) =>
      token.isNotEmpty &&
      token[0] == word[0] &&
      (token.length - word.length).abs() <= 1 &&
      _editDistance(word, token) <= 1;
}

int _editDistance(String a, String b) {
  var row = List.generate(b.length + 1, (i) => i);
  for (var i = 1; i <= a.length; i++) {
    final next = List.filled(b.length + 1, i);
    for (var j = 1; j <= b.length; j++) {
      next[j] = min(
        min(row[j], next[j - 1]) + 1,
        row[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1),
      );
    }
    row = next;
  }
  return row.last;
}

/// Whether some part of [text] differs from [word] by at most [maxErrors]
/// letters.
bool containsApproximately(String text, String word, int maxErrors) {
  // With that few errors, one of maxErrors + 1 pieces has to be there as is.
  final piece = word.length ~/ (maxErrors + 1);
  var mayContain = false;
  for (var i = 0; i <= maxErrors && !mayContain; i++) {
    final end = i == maxErrors ? word.length : (i + 1) * piece;
    mayContain = text.contains(word.substring(i * piece, end));
  }
  if (!mayContain) return false;

  final letters = word.codeUnits;
  var column = List.generate(letters.length + 1, (i) => i);
  var next = List.filled(letters.length + 1, 0);
  for (final unit in text.codeUnits) {
    for (var i = 1; i <= letters.length; i++) {
      next[i] = min(
        min(column[i], next[i - 1]) + 1,
        column[i - 1] + (letters[i - 1] == unit ? 0 : 1),
      );
    }
    if (next.last <= maxErrors) return true;
    final previous = column;
    column = next;
    next = previous;
    next[0] = 0;
  }
  return false;
}

/// Ids of the texts that fit [query], with their scores.
Map<int, ImageTextMatch> searchImageTexts(
  Map<int, String> foldedTexts,
  String query,
) {
  final parsed = ImageTextQuery(query);
  final result = <int, ImageTextMatch>{};
  if (parsed.isEmpty) return result;
  for (final entry in foldedTexts.entries) {
    final score = parsed.score(entry.value);
    if (score != null) result[entry.key] = score;
  }
  return result;
}
