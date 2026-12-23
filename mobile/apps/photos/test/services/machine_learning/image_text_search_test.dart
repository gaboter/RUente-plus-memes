import "package:flutter_test/flutter_test.dart";
import "package:photos/models/search/search_match.dart";
import "package:photos/services/machine_learning/ocr/image_text_search.dart";

/// Texts as the recognizer returned them for real pictures.
const _texts = {
  1: "ДАКОНЕЧНОМЫ\nРАССМОТРЕЛИ ВАШЕРЕЗЮМЕ\nСЕЙЧАС ТОЛЬКО НАЙДУ\nЕГОВЯЩИКЕ",
  2: "Дизайнеры\n-Оно просто похоже!\nПрограммисты\n-Я украл твой код.",
  3: "СХЕМА ПРИНЯТИЯ РЕШЕНИЙ\nHET\nΔA\nHET",
  4: "Я лайкну её фото, и\noHa\nменязаметит!",
  5: "мое тело\nмашина\nкоторая\nпревращает\nголоса в голове\nв друзей",
};

void main() {
  final folded = _texts.map((id, text) => MapEntry(id, foldImageText(text)));
  List<int> find(String query) => searchImageTexts(folded, query).keys.toList();

  test("finds text whatever the case, lost spaces and look-alike letters", () {
    expect(find("да конечно мы рассмотрели"), [1]);
    expect(find("резюме"), [1]);
    expect(find("нет"), [3]);
    expect(find("она меня заметит"), [4]);
    expect(find("Моё тело"), [5]);
  });

  test("forgives another form, a typo and one wrong word of many", () {
    expect(find("программистов"), [2]);
    expect(find("дизайнер"), [2]);
    expect(find("прeврощает"), [5]);
    expect(find("машина которая превращает мысли"), [5]);
  });

  test("does not find a short word inside another one", () {
    expect(find("кот"), isEmpty);
    expect(find("код"), [2]);
    expect(find("дом"), isEmpty);
    expect(find("собака"), isEmpty);
    expect(find("!"), isEmpty);
  });

  test("the phrase itself comes before similar texts", () {
    final scores = searchImageTexts({
      1: foldImageText("украли твои коды"),
      2: foldImageText("украл твой код"),
    }, "украл твой код");
    expect(scores[2], ImageTextMatch.phrase);
    expect(scores[1], isNot(ImageTextMatch.phrase));
  });

  test("thousands of texts are searched quickly", () {
    final many = {
      for (var i = 0; i < 10000; i++) i: "${folded[i % 5 + 1]} номер $i " * 3,
    };
    final watch = Stopwatch()..start();
    searchImageTexts(many, "программистам показали резюме");
    expect(watch.elapsedMilliseconds, lessThan(3000));
  });
}
