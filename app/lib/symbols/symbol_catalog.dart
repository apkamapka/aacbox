// Biblioteka symboli (obrazki z godoMyAAC). Plik: assets/symbols/<key>.webp
// Klucz `key` trafia do pudełka jako pole `sym` karty, więc się nie zmienia.

enum SymbolCategory { needs, talk, emotions, activities, body, people, weather, things }

class AacSymbol {
  final String key;
  final SymbolCategory category;
  final String pl;
  final String en;

  const AacSymbol(this.key, this.category, this.pl, this.en);

  String get asset => 'assets/symbols/$key.webp';

  /// Podpis w języku aplikacji (polski albo angielski).
  String label(String languageCode) => languageCode == 'pl' ? pl : en;
}

class SymbolCatalog {
  SymbolCatalog._();

  static const List<AacSymbol> all = [
  AacSymbol('toaleta', SymbolCategory.needs, 'toaleta', 'toilet'),
  AacSymbol('pic', SymbolCategory.needs, 'pić', 'drink'),
  AacSymbol('jesc', SymbolCategory.needs, 'jeść', 'eat'),
  AacSymbol('spac', SymbolCategory.needs, 'spać', 'sleep'),
  AacSymbol('pampers', SymbolCategory.needs, 'pampers', 'diaper'),
  AacSymbol('myc_zeby', SymbolCategory.needs, 'myć zęby', 'brush teeth'),
  AacSymbol('myc_rece', SymbolCategory.needs, 'myć ręce', 'wash hands'),
  AacSymbol('kapac_sie', SymbolCategory.needs, 'kąpać się', 'bath'),
  AacSymbol('przerwa', SymbolCategory.needs, 'przerwa', 'break'),
  AacSymbol('tak', SymbolCategory.talk, 'tak', 'yes'),
  AacSymbol('nie', SymbolCategory.talk, 'nie', 'no'),
  AacSymbol('chce', SymbolCategory.talk, 'chcę', 'I want'),
  AacSymbol('jeszcze', SymbolCategory.talk, 'jeszcze', 'more'),
  AacSymbol('koniec', SymbolCategory.talk, 'koniec', 'finished'),
  AacSymbol('prosze', SymbolCategory.talk, 'proszę', 'please'),
  AacSymbol('dziekuje', SymbolCategory.talk, 'dziękuję', 'thank you'),
  AacSymbol('przepraszam', SymbolCategory.talk, 'przepraszam', 'sorry'),
  AacSymbol('pomocy', SymbolCategory.talk, 'potrzebuję pomocy', 'I need help'),
  AacSymbol('lubie_to', SymbolCategory.talk, 'lubię to', 'I like it'),
  AacSymbol('nie_lubie', SymbolCategory.talk, 'nie lubię', 'I don\'t like it'),
  AacSymbol('nie_wiem', SymbolCategory.talk, 'nie wiem', 'I don\'t know'),
  AacSymbol('boli', SymbolCategory.talk, 'boli', 'it hurts'),
  AacSymbol('goraco', SymbolCategory.talk, 'gorąco', 'hot'),
  AacSymbol('zimno', SymbolCategory.talk, 'zimno', 'cold'),
  AacSymbol('dzien_dobry', SymbolCategory.talk, 'dzień dobry', 'good morning'),
  AacSymbol('dobranoc', SymbolCategory.talk, 'dobranoc', 'good night'),
  AacSymbol('pa_pa', SymbolCategory.talk, 'pa pa', 'bye-bye'),
  AacSymbol('radosna', SymbolCategory.emotions, 'radosna', 'happy'),
  AacSymbol('smutna', SymbolCategory.emotions, 'smutna', 'sad'),
  AacSymbol('boje_sie', SymbolCategory.emotions, 'boję się', 'scared'),
  AacSymbol('zmeczona', SymbolCategory.emotions, 'zmęczona', 'tired'),
  AacSymbol('znudzona', SymbolCategory.emotions, 'znudzona', 'bored'),
  AacSymbol('zla', SymbolCategory.emotions, 'zła', 'angry'),
  AacSymbol('podekscytowana', SymbolCategory.emotions, 'podekscytowana', 'excited'),
  AacSymbol('przytul_mnie', SymbolCategory.emotions, 'przytul mnie', 'hug me'),
  AacSymbol('bawic_sie', SymbolCategory.activities, 'bawić się', 'play'),
  AacSymbol('spacer', SymbolCategory.activities, 'spacer', 'walk'),
  AacSymbol('siedziec', SymbolCategory.activities, 'siedzieć', 'sit'),
  AacSymbol('czytac', SymbolCategory.activities, 'czytać', 'read'),
  AacSymbol('rysowac', SymbolCategory.activities, 'rysować', 'draw'),
  AacSymbol('muzyka', SymbolCategory.activities, 'muzyka', 'music'),
  AacSymbol('spiewac', SymbolCategory.activities, 'śpiewać', 'sing'),
  AacSymbol('tanczyc', SymbolCategory.activities, 'tańczyć', 'dance'),
  AacSymbol('chodzic', SymbolCategory.activities, 'chodzić', 'go'),
  AacSymbol('biegac', SymbolCategory.activities, 'biegać', 'run'),
  AacSymbol('skakac', SymbolCategory.activities, 'skakać', 'jump'),
  AacSymbol('stac', SymbolCategory.activities, 'stać', 'stand'),
  AacSymbol('brac', SymbolCategory.activities, 'brać', 'take'),
  AacSymbol('dawac', SymbolCategory.activities, 'dawać', 'give'),
  AacSymbol('otwierac', SymbolCategory.activities, 'otwierać', 'open'),
  AacSymbol('zamykac', SymbolCategory.activities, 'zamykać', 'close'),
  AacSymbol('trzymac', SymbolCategory.activities, 'trzymać', 'hold'),
  AacSymbol('upuscic', SymbolCategory.activities, 'upuścić', 'drop'),
  AacSymbol('wkladac', SymbolCategory.activities, 'wkładać', 'put in'),
  AacSymbol('wyciagac', SymbolCategory.activities, 'wyciągać', 'take out'),
  AacSymbol('byc', SymbolCategory.activities, 'być', 'be'),
  AacSymbol('glowa', SymbolCategory.body, 'głowa', 'head'),
  AacSymbol('oko', SymbolCategory.body, 'oko', 'eye'),
  AacSymbol('ucho', SymbolCategory.body, 'ucho', 'ear'),
  AacSymbol('nos', SymbolCategory.body, 'nos', 'nose'),
  AacSymbol('usta', SymbolCategory.body, 'usta', 'mouth'),
  AacSymbol('reka', SymbolCategory.body, 'ręka', 'hand'),
  AacSymbol('brzuch', SymbolCategory.body, 'brzuch', 'tummy'),
  AacSymbol('nogi', SymbolCategory.body, 'nogi', 'legs'),
  AacSymbol('stopy', SymbolCategory.body, 'stopy', 'feet'),
  AacSymbol('ja', SymbolCategory.people, 'ja', 'me'),
  AacSymbol('ty', SymbolCategory.people, 'ty', 'you'),
  AacSymbol('slonce', SymbolCategory.weather, 'słońce', 'sun'),
  AacSymbol('chmury', SymbolCategory.weather, 'chmury', 'clouds'),
  AacSymbol('deszcz', SymbolCategory.weather, 'pada deszcz', 'it\'s raining'),
  AacSymbol('snieg', SymbolCategory.weather, 'śnieg', 'snow'),
  AacSymbol('wiatr', SymbolCategory.weather, 'wiatr', 'wind'),
  AacSymbol('wiosna', SymbolCategory.weather, 'wiosna', 'spring'),
  AacSymbol('lato', SymbolCategory.weather, 'lato', 'summer'),
  AacSymbol('jesien', SymbolCategory.weather, 'jesień', 'autumn'),
  AacSymbol('zima', SymbolCategory.weather, 'zima', 'winter'),
  AacSymbol('krzeslo', SymbolCategory.things, 'krzesło', 'chair'),
  AacSymbol('stol', SymbolCategory.things, 'stół', 'table'),
  AacSymbol('lozko', SymbolCategory.things, 'łóżko', 'bed'),
  AacSymbol('kubek', SymbolCategory.things, 'kubek', 'cup'),
  AacSymbol('butelka', SymbolCategory.things, 'butelka', 'bottle'),
  AacSymbol('szklanka', SymbolCategory.things, 'szklanka', 'glass'),
  AacSymbol('talerz', SymbolCategory.things, 'talerz', 'plate'),
  AacSymbol('miska', SymbolCategory.things, 'miska', 'bowl'),
  AacSymbol('lyzka', SymbolCategory.things, 'łyżka', 'spoon'),
  AacSymbol('widelec', SymbolCategory.things, 'widelec', 'fork'),
  AacSymbol('pilka', SymbolCategory.things, 'piłka', 'ball'),
  AacSymbol('lalka', SymbolCategory.things, 'lalka', 'doll'),
  AacSymbol('ksiazka', SymbolCategory.things, 'książka', 'book'),
  AacSymbol('olowek', SymbolCategory.things, 'ołówek', 'pencil'),
  ];

  static final Map<String, AacSymbol> _byKey = {for (final s in all) s.key: s};

  static AacSymbol? byKey(String? key) => key == null || key.isEmpty ? null : _byKey[key];

  static List<AacSymbol> inCategory(SymbolCategory category) =>
      all.where((s) => s.category == category).toList(growable: false);
}
