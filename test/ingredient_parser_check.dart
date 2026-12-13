import '../lib/ingredient_parser.dart';
void main() {
  for (final input in ['15 Deka Schinken','15 Deka Gramm Schinken','15 Dekagramm Schinken','15 dkg Schinken','Fünfzehn Deka Schinken','15dag Schinken','15 Decka Schinken']) {
    final actual = parseIngredient(input).join('|');
    if (actual != '15|dag|Schinken') throw StateError('$input: $actual');
  }
  if (parseIngredient('15 Gramm Schinken').join('|') != '15|g|Schinken') throw StateError('Gramm regression');
}
