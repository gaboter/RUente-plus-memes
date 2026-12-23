import "dart:math";

/// What else a picture may show. A photo is found if it fits the query better
/// than these.
const kSearchAlternatives = [
  "скриншот",
  "текст на экране",
  "скриншот переписки",
  "документ с текстом",
  "человек",
  "лицо человека",
  "машина",
  "улица",
  "здание",
  "комната",
  "еда",
  "природа",
  "небо",
  "мем с надписью",
  "рисунок",
  "предмет крупным планом",
  "животное",
  "стол",
  "экран компьютера",
  "одежда",
];

/// Different wordings of a query: their mean finds photos better than the bare
/// word.
List<String> searchWordings(String query) => [
  query,
  "фото: $query",
  "на фотографии $query",
  "картинка, на которой $query",
];

List<double> meanEmbedding(List<List<double>> embeddings) => _unit([
  for (var i = 0; i < embeddings.first.length; i++)
    embeddings.fold(0.0, (sum, embedding) => sum + embedding[i]),
]);

/// [alternatives] without those that mean the same as [query], otherwise a
/// search for screenshots would compete with itself.
List<List<double>> rivalsOf(
  List<double> query,
  List<List<double>> alternatives,
) {
  const sameMeaning = 0.4;
  final length = alternatives.length;
  final center = [
    for (var i = 0; i < query.length; i++)
      alternatives.fold(0.0, (sum, other) => sum + other[i]) / length,
  ];
  // All texts are alike, so they are compared by what differs from the mean.
  List<double> centered(List<double> text) =>
      _unit([for (var i = 0; i < text.length; i++) text[i] - center[i]]);
  final direction = centered(query);
  final rivals = [
    for (final alternative in alternatives)
      if (_dot(direction, centered(alternative)) < sameMeaning) alternative,
  ];
  return rivals.isEmpty ? alternatives : rivals;
}

double _dot(List<double> a, List<double> b) {
  var sum = 0.0;
  for (var i = 0; i < a.length; i++) {
    sum += a[i] * b[i];
  }
  return sum;
}

List<double> _unit(List<double> vector) {
  final norm = sqrt(_dot(vector, vector));
  return norm == 0 ? vector : [for (final value in vector) value / norm];
}
