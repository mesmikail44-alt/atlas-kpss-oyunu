part of 'main.dart';

// Uygulama dili (Türkçe / İngilizce).
//
// Nasıl çalışır: Bu dosyadaki `Text` sınıfı Flutter'ın `Text`'inin yerine
// geçer (main.dart, material'ı `hide Text` ile içe aktarır). Kodda yazılan
// Türkçe metinler olduğu gibi kalır; ekrana çizilirken dil İngilizce ise
// `ceviri()` ile karşılığı bulunur. Böylece `const Text('...')` kullanımları
// bozulmaz ve oyun mantığındaki metin karşılaştırmaları etkilenmez.
//
// Yeni bir arayüz metni eklerken: Türkçesini yaz, İngilizcesini aşağıdaki
// `_ingilizce` sözlüğüne ekle. Değişken içeren metinler için `_kaliplar`
// listesine kalıp ekle ({} = herhangi bir metin, {#} = sayı). Aynı Türkçe
// metnin farklı yerlerde farklı anlamı varsa `Text('Açık', en: 'Light')`
// biçimini kullan.
//
// Soru havuzları (KPSS içeriği) Türkçe kalır; sözlükte olmayan metin
// değişmeden gösterilir.

enum UygulamaDili { tr, en }

final ValueNotifier<UygulamaDili> uygulamaDili = ValueNotifier<UygulamaDili>(
  UygulamaDili.tr,
);

bool get ingilizceMi => uygulamaDili.value == UygulamaDili.en;

void _dilAyariniOku(SharedPreferences kayit) {
  final kayitli = kayit.getString('ayar_dil');
  if (kayitli == 'en') {
    uygulamaDili.value = UygulamaDili.en;
  } else if (kayitli == 'tr') {
    uygulamaDili.value = UygulamaDili.tr;
  } else {
    // İlk açılış: telefonun dili Türkçe değilse İngilizce başla.
    final cihaz = WidgetsBinding.instance.platformDispatcher.locale;
    uygulamaDili.value = cihaz.languageCode == 'tr'
        ? UygulamaDili.tr
        : UygulamaDili.en;
  }
}

Future<void> diliAyarla(UygulamaDili dil) async {
  uygulamaDili.value = dil;
  final kayit = await SharedPreferences.getInstance();
  await kayit.setString('ayar_dil', dil == UygulamaDili.en ? 'en' : 'tr');
}

/// Dil değişince bütün `Text`'lerin (const olanlar dahil) yeniden çizilmesini
/// sağlar. KpssPusula, MaterialApp'i bununla sarar.
class DilKapsami extends InheritedNotifier<ValueNotifier<UygulamaDili>> {
  DilKapsami({super.key, required super.child})
    : super(notifier: uygulamaDili);

  static UygulamaDili izle(BuildContext context) {
    context.dependOnInheritedWidgetOfExactType<DilKapsami>();
    return uygulamaDili.value;
  }
}

/// Flutter `Text`'inin dil destekli hâli. Parametreleri aynıdır.
class Text extends StatelessWidget {
  const Text(
    this.data, {
    super.key,
    this.en,
    this.style,
    this.strutStyle,
    this.textAlign,
    this.textDirection,
    this.locale,
    this.softWrap,
    this.overflow,
    this.textScaler,
    this.maxLines,
    this.semanticsLabel,
    this.textWidthBasis,
    this.textHeightBehavior,
    this.selectionColor,
  });

  final String data;

  /// Bu metin için özel İngilizce karşılık (sözlüğü geçersiz kılar).
  final String? en;
  final TextStyle? style;
  final StrutStyle? strutStyle;
  final TextAlign? textAlign;
  final TextDirection? textDirection;
  final Locale? locale;
  final bool? softWrap;
  final TextOverflow? overflow;
  final TextScaler? textScaler;
  final int? maxLines;
  final String? semanticsLabel;
  final TextWidthBasis? textWidthBasis;
  final ui.TextHeightBehavior? textHeightBehavior;
  final Color? selectionColor;

  @override
  Widget build(BuildContext context) {
    final dil = DilKapsami.izle(context);
    final metin = dil == UygulamaDili.en ? (en ?? ceviri(data)) : data;
    return flutter_metin.Text(
      metin,
      style: style,
      strutStyle: strutStyle,
      textAlign: textAlign,
      textDirection: textDirection,
      locale: locale,
      softWrap: softWrap,
      overflow: overflow,
      textScaler: textScaler,
      maxLines: maxLines,
      semanticsLabel: semanticsLabel,
      textWidthBasis: textWidthBasis,
      textHeightBehavior: textHeightBehavior,
      selectionColor: selectionColor,
    );
  }
}

/// Seçili dile göre iki metinden birini döndürür (kod içinde kullanmak için).
String dilSec(String tr, String en) => ingilizceMi ? en : tr;

final Map<String, String> _ceviriOnbellegi = <String, String>{};

/// Türkçe arayüz metnini seçili dile çevirir. Türkçe seçiliyse ya da
/// karşılığı yoksa metni aynen döndürür.
String ceviri(String metin) {
  if (!ingilizceMi || metin.isEmpty) return metin;
  final hazir = _ceviriOnbellegi[metin];
  if (hazir != null) return hazir;
  final sonuc = _cevir(metin, 0);
  if (_ceviriOnbellegi.length > 2000) _ceviriOnbellegi.clear();
  _ceviriOnbellegi[metin] = sonuc;
  return sonuc;
}

String _cevir(String metin, int derinlik) {
  final dogrudan = _ingilizce[metin];
  if (dogrudan != null) return dogrudan;
  if (derinlik > 3) return metin;
  final kirpik = metin.trim();
  if (kirpik != metin && kirpik.isNotEmpty) {
    final ic = _ingilizce[kirpik];
    if (ic != null) return metin.replaceFirst(kirpik, ic);
  }
  for (final kalip in _derlenmisKaliplar) {
    final eslesme = kalip.desen.firstMatch(metin);
    if (eslesme == null) continue;
    var sonuc = kalip.en;
    for (var i = 1; i <= eslesme.groupCount; i++) {
      final parca = eslesme.group(i) ?? '';
      sonuc = sonuc.replaceAll('{${i - 1}}', _cevir(parca, derinlik + 1));
    }
    return sonuc;
  }
  // "A • B" ya da alt alta yazılmış metinleri parça parça çevir.
  for (final ayirici in const [' • ', '\n']) {
    if (!metin.contains(ayirici)) continue;
    final parcalar = metin.split(ayirici);
    final cevrilmis = parcalar
        .map((p) => _cevir(p, derinlik + 1))
        .toList(growable: false);
    var degisti = false;
    for (var i = 0; i < parcalar.length; i++) {
      if (parcalar[i] != cevrilmis[i]) degisti = true;
    }
    if (degisti) return cevrilmis.join(ayirici);
  }
  return metin;
}

class _DerlenmisKalip {
  _DerlenmisKalip(this.desen, this.en);
  final RegExp desen;
  final String en;
}

final List<_DerlenmisKalip> _derlenmisKaliplar = [
  for (final k in _kaliplar) _DerlenmisKalip(_kalipDeseni(k.$1), k.$2),
];

/// "{} yanlış taşı seçti." → ^(.+?) yanlış taşı seçti\.$
RegExp _kalipDeseni(String kalip) {
  final yer = RegExp(r'\{#?\}');
  final desen = StringBuffer('^');
  var bas = 0;
  for (final m in yer.allMatches(kalip)) {
    desen.write(RegExp.escape(kalip.substring(bas, m.start)));
    desen.write(m.group(0) == '{#}' ? r'([0-9][0-9.,]*)' : '(.+?)');
    bas = m.end;
  }
  desen.write(RegExp.escape(kalip.substring(bas)));
  desen.write(r'$');
  return RegExp(desen.toString(), dotAll: true);
}

// ---------------------------------------------------------------------------
// Değişken içeren metinler. Sıra önemlidir: özel kalıplar genel olanlardan
// önce gelmeli. {} = herhangi metin, {#} = sayı. İngilizcede {0}, {1}…
// ---------------------------------------------------------------------------
const List<(String, String)> _kaliplar = [
  // Puan / jeton mesajları
  ('Taş işlendi! +{#} puan ve +{#} jeton.', 'Tile placed! +{0} points and +{1} chips.'),
  (
    'Doğru! +{#} puan ve +{#} jeton. Sıra sağdaki oyuncuya geçiyor.',
    'Correct! +{0} points and +{1} chips. Turn passes to the player on the right.',
  ),
  ('Doğru! +{#} puan. {} Şimdi bir kartı kenara at.', 'Correct! +{0} points. {1} Now discard a card.'),
  (
    'Havuzda {#} farklı coğrafya kartı var. Her yeni elde bunların 106 tanesi karışır.',
    'The pool has {0} different geography cards. 106 of them are shuffled into each new hand.',
  ),
  ('+{#} Atlas Jetonu kazandın!', 'You earned +{0} Atlas Chips!'),
  ('Reklam izle, {#} Atlas Jetonu kazan', 'Watch an ad, earn {0} Atlas Chips'),
  ('REKLAM İZLE +{#}', 'WATCH AD +{0}'),
  ('Kazanan ödül havuzunu alır: {} jeton', 'The winner takes the prize pool: {0} chips'),
  ('Masa ödülü: +{} Atlas Jetonu', 'Table prize: +{0} Atlas Chips'),
  ('{} jeton giriş • Ödül {}', '{0} chip entry • Prize {1}'),
  ('Ödül: {} jeton', 'Prize: {0} chips'),
  ('Ödül havuzu: {}', 'Prize pool: {0}'),
  ('Ödül: {}', 'Prize: {0}'),
  ('Deste: {}', 'Deck: {0}'),
  ('Lv {#} • {#} puan', 'Lv {0} • {1} pts'),
  ('Lv {#} ', 'Lv {0} '),
  ('{#} B', '{0}K'),
  ('{#} p', '{0} p'),

  // Rakip / yerel masa mesajları
  ('{}, “{}” kartını doğru tuttu.', '{0} got the “{1}” card right.'),
  ('{} “{}” taşını işledi.', '{0} placed the “{1}” tile.'),
  ('{} soruyu pas geçti ve elini düzenledi.', '{0} passed the question and rearranged their hand.'),
  ('{} soruyu pas geçti.', '{0} passed the question.'),
  ('{} 10 doğru karta ulaştı ve elini açtı.', '{0} reached 10 correct cards and opened their hand.'),
  ('{} 10 doğru coğrafya kartına ulaştı.', '{0} reached 10 correct geography cards.'),
  ('{} düşünüyor... {#} sn', '{0} is thinking... {1} s'),
  ('Robot {#} sn', 'Robot {0} s'),
  ('{#} sn', '{0} s'),
  ('Ortaya açılan doğru kartlar • {#} / 10', 'Correct cards laid out • {0} / 10'),
  ('Senin doğru kartların: {}', 'Your correct cards: {0}'),

  // Çevrimiçi masa mesajları (diğer oyunculardan gelenler dahil)
  ('{} yanlış taşı seçti. Sıra değişti.', '{0} chose the wrong tile. The turn has passed.'),
  ('{} yanlış taşı attı. Sıra sağdaki oyuncuya geçti.', '{0} discarded the wrong tile. Turn passed to the player on the right.'),
  ('{} doğru taşı işledi. Sıra sağdaki oyuncuya geçti.', '{0} placed the correct tile. Turn passed to the player on the right.'),
  ('{} elini açtı. Sıra sağdaki oyuncuya geçti.', '{0} opened their hand. Turn passed to the player on the right.'),
  ('{} taşı attı. Sıra sağdaki oyuncuya geçti.', '{0} discarded a tile. Turn passed to the player on the right.'),
  ('{} elini açtı. Bir taş kenara at.', '{0} opened their hand. Discard a tile.'),
  ('{} taşı attı. Sıra değişti.', '{0} discarded a tile. The turn has passed.'),
  ('{} için süre doldu. Sıra değişti.', 'Time ran out for {0}. The turn has passed.'),
  ('{} 16 doğru ile eli bitirdi!', '{0} finished the hand with 16 correct!'),
  ('{} masadan ayrıldı. {} eli kazandı.', '{0} left the table. {1} won the hand.'),
  ('{} doğru taşı üst ıstakasına işledi.', '{0} placed the correct tile on their upper rack.'),
  ('{} 10 saniye düşündü; yanlış taşı attı.', '{0} thought for 10 seconds and discarded the wrong tile.'),
  ('{} Süre başlatıldı.', '{0} Timer started.'),
  ('{} Sıra sağdaki oyuncuya geçti.', '{0} Turn passed to the player on the right.'),
  ('{} odaya katıldı.', '{0} joined the room.'),
  ('{} eli kazandı!', '{0} won the hand!'),
  ('{} elini açtı', '{0} opened their hand'),
  ('{} bitirdi', '{0} finished'),

  // Hatalar
  ('Çevrimiçi masaya girilemedi: {}', "Couldn't join the online table: {0}"),
  ('Oda oluşturulamadı: {}', "Couldn't create the room: {0}"),
  ('Odaya katılınamadı: {}', "Couldn't join the room: {0}"),
  ('Oda kodu okunamadı: {}', "Couldn't read the room code: {0}"),
  ('Oyun başlatılamadı: {}', "Couldn't start the game: {0}"),
  ('Hamle işlenemedi: {}', "Couldn't process the move: {0}"),
  ('Misafir oturumu açılamadı ({}).', "Couldn't start a guest session ({0})."),
  ('Oda kodu okunamadı ({}).', "Couldn't read the room code ({0})."),
  ('Oda etkinliği yenilenemedi ({}).', "Couldn't refresh room activity ({0})."),
  ('Masa okunamadı ({}): {}', "Couldn't read the table ({0}): {1}"),
  ('Hamle kaydedilemedi ({}): {}', "Couldn't save the move ({0}): {1}"),
  ('Masa kapatılamadı ({}).', "Couldn't close the table ({0})."),

  // Oda / oyuncu bilgileri
  ('{} • Canlı Masa', '{0} • Live Table'),
  ('Özel oda kodu: {}', 'Private room code: {0}'),
  ('{#}/4 oyuncu bağlı • {}', '{0}/4 players connected • {1}'),
  ('{#} / 4 oyuncu', '{0} / 4 players'),
  ('{} • Robot', '{0} • Robot'),
  ('{} • Yönetici', '{0} • Host'),
  ('{} (Sen)', '{0} (You)'),
  ('{} (sen)', '{0} (you)'),
  ('{#}. koltuk boş', 'Seat {0} empty'),
  ('Oyuncu {}', 'Player {0}'),
  ('{} • {#} doğru taş', '{0} • {1} correct tiles'),
  ('{#} / 10 doğru', '{0} / 10 correct'),
  ('{#} doğru kart', '{0} correct cards'),
  ('{#} doğru', '{0} correct'),
  ('{#} kart', '{0} cards'),
  ('{#} giriş', '{0} entry'),
  ('Açık {#}/16', 'Open {0}/16'),
  ('Kapalı {#}/10', 'Closed {0}/10'),
  ('Açık\n{#}/16', 'Open\n{0}/16'),
  ('Kapalı\n{#}/10', 'Closed\n{0}/10'),
  ('Doğru cevap: {}', 'Correct answer: {0}'),
  ('{}…', '{0}…'),
];

// ---------------------------------------------------------------------------
// Sabit arayüz metinleri.
// ---------------------------------------------------------------------------
const Map<String, String> _ingilizce = {
  // Genel
  'Atlas Masası': 'Atlas Table',
  'Atlas Masası Okey': 'Atlas Table Okey',
  'ATLAS MASASI': 'ATLAS TABLE',
  'KPSS Bilgi Okeyi': 'KPSS Quiz Okey',
  ' ATLAS MASASI  •  KPSS  • ': ' ATLAS TABLE  •  KPSS  • ',
  'Sen': 'You',
  'Bir oyuncu': 'A player',
  'Oyuncu': 'Player',
  'Bekleniyor': 'Waiting',
  'Vazgeç': 'Cancel',
  'Kaydet': 'Save',
  'Kapat': 'Close',
  'TAMAM': 'OK',
  'Katıl': 'Join',
  'KATIL': 'JOIN',
  'Açık': 'Open',
  'AÇIK': 'OPEN',
  'Kapalı': 'Closed',
  'Hazır': 'Ready',
  'Doluyor': 'Filling',
  'Kilitli': 'Locked',
  'Boş': 'Empty',
  'El': 'Hand',
  'Henüz yok': 'None yet',
  'Hazırlanıyor...': 'Preparing...',

  // Açılış
  'Masa kuruluyor': 'Setting up the table',
  'Türkiye haritası çiziliyor': 'Drawing the map of Türkiye',
  'Çevrimiçi salona bağlanılıyor': 'Connecting to the online lounge',

  // Dersler
  'Coğrafya': 'Geography',
  'Tarih': 'History',
  'Vatandaşlık': 'Citizenship',
  'Güncel Bilgiler': 'Current Affairs',
  'Karma': 'Mixed',
  'YDS Kelime': 'YDS Vocabulary',
  'Ders': 'Subject',
  'Tüm konular': 'All topics',
  'Konu seç': 'Choose topic',
  'Sık Sorulan Sorular': 'Frequently Asked',
  'Fiiller': 'Verbs',
  'Sıfatlar': 'Adjectives',
  'İsimler': 'Nouns',
  'Bağlaçlar ve Zarflar': 'Conjunctions & Adverbs',

  // Ayarlar
  'Ayarlar': 'Settings',
  'Ses efektleri': 'Sound effects',
  'Taş, doğru-yanlış ve sıra sesleri': 'Tile, right/wrong and turn sounds',
  'Titreşim': 'Vibration',
  'Doğru, yanlış ve süre bitiminde titreşim':
      'Vibrate on right, wrong and time-out',
  'Tema': 'Theme',
  'Koyu': 'Dark',
  'Sistem': 'System',
  'Dil': 'Language',
  'Reklam gizlilik seçenekleri': 'Ad privacy options',

  // Profil
  'Profili düzenle': 'Edit profile',
  'Profilini özelleştir': 'Customize your profile',
  'Oyuncu adın': 'Your player name',
  'Örn. Atlas Avcısı': 'e.g. Atlas Hunter',
  'Simge': 'Icon',
  'Renk': 'Color',

  // Jeton / reklam
  'Bu masa için yeterli Atlas Jetonun yok.':
      "You don't have enough Atlas Chips for this table.",
  'Jeton için reklamı sonuna kadar izlemelisin.':
      'You need to watch the whole ad to earn chips.',
  'Reklam hazırlanıyor, birkaç saniye sonra tekrar dene.':
      'The ad is loading, try again in a few seconds.',
  'REKLAM': 'AD',
  'SPONSOR ALANI  •  REKLAM': 'SPONSORED  •  AD',

  // Lobi
  'Çevrimiçi Kahve Okey Salonu • Canlı masalar':
      'Online Coffeehouse Okey Lounge • Live tables',
  'Yerel Kahve Okey Salonu • Bağlantı bekleniyor':
      'Local Coffeehouse Okey Lounge • Waiting for connection',
  'ÇEVRİMİÇİ OYNA': 'PLAY ONLINE',
  'BİLGİSAYARLA OYNA': 'PLAY VS COMPUTER',
  'Açık odalar': 'Open rooms',
  'Bölge masasını seç': 'Choose a region table',
  'Canlı eşleştirme • Gerçek para yok': 'Live matchmaking • No real money',
  'Sanal jeton • Gerçek para yok': 'Virtual chips • No real money',
  'Gerçek para yok • Güvenli eşleştirme': 'No real money • Safe matchmaking',
  'Açık odaları görmek için çevrimiçi bağlantı gerekli.':
      'An online connection is needed to see open rooms.',
  'TEKRAR BAĞLAN': 'RECONNECT',
  'Çevrimiçi bağlantı kurulamadı.': "Couldn't connect online.",
  'Çevrimiçi bağlantı kurulamadı. İnternetini kontrol edip tekrar dene.':
      "Couldn't connect online. Check your internet and try again.",
  'Çevrimiçi bağlantı kurulamadı. Yerel oyun kullanılabilir.':
      "Couldn't connect online. You can still play locally.",
  'Yatay kaydırarak diğer odaları gör veya kendi masanı kur.':
      'Swipe sideways to see other rooms or set up your own table.',
  'ODA KODUYLA KATIL': 'JOIN WITH ROOM CODE',
  'ODA OLUŞTUR': 'CREATE ROOM',
  'Başlamayı bekliyor': 'Waiting to start',
  'Açık oda yok': 'No open rooms',
  'İlk masayı sen kurabilir veya oda koduyla arkadaşına katılabilirsin.':
      'You can set up the first table or join a friend with a room code.',
  'KODLA KATIL': 'JOIN BY CODE',
  'ODA KUR': 'NEW ROOM',

  // Bölge masaları
  'Çevrimiçi Masa': 'Online Table',
  'Tüm Türkiye': 'All of Türkiye',
  'Türkiye': 'Türkiye',
  'Ege Masası': 'Aegean Table',
  'Kıyı ve horst-graben': 'Coast and horst-graben',
  'Akdeniz Masası': 'Mediterranean Table',
  'Karst ve Toroslar': 'Karst and the Taurus',
  'Karadeniz Masası': 'Black Sea Table',
  'Dağlar ve akarsular': 'Mountains and rivers',
  'Marmara Masası': 'Marmara Table',
  'Nüfus ve ulaşım': 'Population and transport',
  'İç Anadolu Masası': 'Central Anatolia Table',
  'Ova ve platolar': 'Plains and plateaus',
  'Doğu Anadolu Masası': 'Eastern Anatolia Table',
  'Yüksek dağlar': 'High mountains',
  'Güneydoğu Masası': 'Southeast Table',
  'GAP ve platolar': 'GAP and plateaus',
  'KARADENİZ': 'BLACK SEA',
  'AKDENİZ': 'MEDITERRANEAN',
  'EGE\nDENİZİ': 'AEGEAN\nSEA',

  // Oda kurma / katılma
  'Oda adı en az 3 harf olmalı.': 'The room name must be at least 3 letters.',
  'Yeni oda oluştur': 'Create a new room',
  'Masayı kur, arkadaşlarını davet et veya herkese aç.':
      'Set up the table, invite friends or open it to everyone.',
  'Oda adı': 'Room name',
  'Odanın adını yaz (örn. KPSS Ege grubu)':
      'Type a room name (e.g. KPSS Aegean group)',
  'Giriş ücreti': 'Entry fee',
  'Oda erişimi': 'Room access',
  'Açık oda': 'Open room',
  'Herkes katılabilir': 'Anyone can join',
  'Özel oda': 'Private room',
  'Kodla katılım': 'Join by code',
  'ODAYI KUR': 'CREATE THE ROOM',
  'Özel odaya katıl': 'Join a private room',
  'Oda kodu': 'Room code',
  'Örn. ATLAS7': 'e.g. ATLAS7',
  'Bu kodla açık bir oda bulunamadı.': 'No open room found with this code.',
  '4 kişi hazır': '4 players ready',
  'Oyun sürüyor': 'Game in progress',
  'Oyun sürüyor.': 'Game in progress.',
  'El bitti': 'Hand over',
  'Canlı açık': 'Live and open',
  'Oyuncu kimliği bulunamadı.': 'Player ID not found.',
  'Geçerli oyuncu kimliği alınamadı.': "Couldn't get a valid player ID.",
  'Bu canlı masa dolu.': 'This live table is full.',
  'Yalnızca masa sahibi oyunu başlatabilir.':
      'Only the table owner can start the game.',
  'Başlamak için dört oyuncu gerekli.': 'Four players are needed to start.',
  'Başlamak için en az bir oyuncu gerekli.':
      'At least one player is needed to start.',
  'Oda kuruldu. Yönetici oyunu başlatabilir.':
      'Room created. The host can start the game.',
  'Oda artık açık değil.': 'The room is no longer open.',
  'Oda sahibi artık çevrimiçi değil.': 'The room owner is no longer online.',
  'Bu oda için oyun zaten başladı.':
      'The game has already started in this room.',
  'Oda kodu doğru değil.': 'The room code is incorrect.',
  'Bu oda dolu.': 'This room is full.',
  'Başka bir hamleyle çakıştı, lütfen tekrar dene.':
      'This clashed with another move, please try again.',
  'Çevrimiçi sunucunun günlük kapasitesi doldu. Biraz sonra tekrar dene; bu sırada bilgisayarla oynayabilirsin.':
      'The online server has reached its daily limit. Try again later; meanwhile you can play against the computer.',
  'İnternet bağlantısı kurulamadı. Bağlantını kontrol edip tekrar dene.':
      "Couldn't connect to the internet. Check your connection and try again.",
  'Odalar şu an yüklenemedi. Yeni oda kurabilirsin.':
      "Rooms couldn't be loaded right now. You can create a new room.",

  // Bekleme ekranı
  'Oyuncular bekleniyor': 'Waiting for players',
  '20 saniye içinde masa dolmadı. Kalan koltukları robotlarla doldurup oyunu başlatmak ister misin?':
      "The table didn't fill within 20 seconds. Fill the empty seats with robots and start?",
  'Biraz daha bekle': 'Wait a bit longer',
  'ROBOTLARLA BAŞLAT': 'START WITH ROBOTS',
  'Bağlantı kesildi • Salona dön': 'Disconnected • Back to lounge',
  'Oyun başladı. Masaya geçebilirsin.':
      'The game has started. You can go to the table.',
  'Masaya geç': 'Go to table',
  'Oyunu başlat': 'Start game',
  'Robotlarla başlat': 'Start with robots',
  'Oyuncular için 20 sn bekleniyor': 'Waiting 20 s for players',
  'Masadaki oyuncular': 'Players at the table',
  'Tüm oyuncular aynı masayı ve sıra durumunu anlık görür.':
      'All players see the same table and turn in real time.',
  'Masa artık açık değil.': 'The table is no longer open.',
  'Bu cihazdaki oturum, odadaki koltuğunla eşleşmiyor.':
      "This device's session doesn't match your seat in the room.",
  'Salona dön': 'Back to lounge',
  'SALONA DÖN': 'BACK TO LOUNGE',
  'Canlı masa bağlantısı kesildi.': 'Lost connection to the live table.',
  'İnternetini kontrol et. Bağlantı yeniden geldiğinde salondan tekrar odaya girebilirsin.':
      'Check your internet. When the connection is back, you can rejoin the room from the lounge.',
  'Masadan çık': 'Leave table',
  'MASADAN ÇIK': 'LEAVE TABLE',

  // Masa (oyun)
  'İlk soru masada. Doğru taşı bul!': 'The first question is on the table. Find the right tile!',
  '10 doğru tamamlandı. Elini açabilirsin.':
      '10 correct reached. You can open your hand.',
  'Doğru! Şimdi bir taşı kenara at.': 'Correct! Now discard a tile.',
  'Ortada taş kalmadı. El sona erdi.': 'No tiles left. The hand is over.',
  'Sıra sende. Cevap taşını kutuya sürükle.':
      'Your turn. Drag the answer tile into the box.',
  'Masa güncellendi. Cevaplanan taş otomatik tamamlanacak.':
      'Table updated. The answered tile will be replaced automatically.',
  'Ortadaki deste tükendi. El sona erdi.': 'The deck is empty. The hand is over.',
  'Ortadaki deste tükendi.': 'The deck is empty.',
  'Taş çekildi. Cevap taşını üst kutuya sürükle.':
      'Tile drawn. Drag the answer tile into the top box.',
  'Süre doldu ve ortada taş kalmadı. El sona erdi.':
      'Time is up and no tiles are left. The hand is over.',
  'Eli sen kazandın!': 'You won the hand!',
  'YANLIŞ CEVAP': 'WRONG ANSWER',
  'CEVAP TAŞINI BURAYA BIRAK': 'DROP THE ANSWER TILE HERE',
  'Sıra diğer oyuncuya geçti': 'Turn passed to the next player',
  'Sıra rakiplere geçti': 'Turn passed to the opponents',
  'Bırak: cevap kontrol ediliyor': 'Drop: checking the answer',
  'Taşı sürükle ve kutuya bırak': 'Drag the tile and drop it in the box',
  '10 DOĞRU TAMAM!': '10 CORRECT!',
  'ELİNİ AÇ': 'OPEN HAND',
  'EL AÇILDI!': 'HAND OPENED!',
  'EL AÇILDI': 'HAND OPENED',
  'KAPALI EL': 'CLOSED HAND',
  'Taşın otomatik tamamlanıyor...': 'Your tile is being replaced...',
  '10 doğruya ulaştın. Elini aç ve doğru taşlarını göster.':
      'You reached 10 correct. Open your hand and show your correct tiles.',
  'Sıra sende: sorunun cevabını taşı seçerek ver.':
      'Your turn: answer the question by choosing a tile.',
  'MASA HAZIRLANIYOR': 'PREPARING TABLE',
  'Süre doldu. Bu turda doğru taş işlenmedi.':
      'Time is up. No correct tile was placed this turn.',
  'Yanlış taş atıldı. Doğru cevabı incele, sıra rakiplere geçiyor.':
      'Wrong tile discarded. Check the correct answer; the turn passes to the opponents.',
  '10 doğru tamamlandı. Elini Aç seçeneğine dokun.':
      '10 correct reached. Tap Open Hand.',
  '16. doğru taş işlendi.': '16th correct tile placed.',
  'Elin açıldı. Sıra sağdaki oyuncuya geçiyor.':
      'Your hand is open. Turn passes to the player on the right.',
  'Rakipler soruyu inceliyor...': 'Opponents are studying the question...',
  'Sen masadan ayrıldın. Bu eli kaybettin.':
      'You left the table. You lost this hand.',
  'SORU': 'QUESTION',
  'DESTE': 'DECK',
  'KENAR': 'DISCARD',
  'TAŞI': 'TILE',
  'Kart yok': 'No cards',
  'Yanlış atılan taşlar': 'Wrongly discarded tiles',
  'Henüz yanlış atılan taş yok.': 'No wrong tiles discarded yet.',
  'YANLIŞ CEVAPLAR': 'WRONG ANSWERS',
  'İŞLENEN': 'PLACED',
  'DOĞRU CEVAPLAR': 'CORRECT ANSWERS',
  'Rakip sırası': "Opponent's turn",
  'Hazır\n10/10': 'Ready\n10/10',
  'Elini açtın!': 'You opened your hand!',
  'AYNI MASADA YENİ EL': 'NEW HAND, SAME TABLE',
  'Masa skoru': 'Table score',
  'Senin işlediğin taşlar': 'Tiles you placed',
  'El açıldıktan sonra işlenen taş yok.':
      'No tiles placed after opening the hand.',
  'Rakipler hamle yapıyor...': 'Opponents are making their moves...',

  // Eski tek kişilik ekran
  'KPSS Coğrafyayı okey esintili dört kişilik kart masasında öğren.':
      'Learn KPSS Geography at a four-player, okey-style card table.',
  'Oyun düzeni': 'How to play',
  '106 cevap kartı': '106 answer cards',
  '4 oyuncu': '4 players',
  '20 saniye': '20 seconds',
  'Sadece coğrafya': 'Geography only',
  'Soru otomatik gelir': 'Questions come automatically',
  'Ortadaki soru; dağ, ova, plato, akarsu, maden, iklim veya numaralı harita bilgisini sorar.':
      'The question in the middle asks about mountains, plains, plateaus, rivers, mines, climate or the numbered map.',
  'Kartını seç, birini kenara at': 'Pick your card, discard one',
  'Deste veya kenar kartından al. Elindeki doğru cevap kartını ortaya koy; ardından bir kartı kenara bırak.':
      'Draw from the deck or the discard pile. Put the correct answer card in the middle, then discard a card.',
  '10 doğruya ulaş': 'Reach 10 correct',
  'İlk 10 doğru cevap kartını toplayan elini açar. Doğru cevap puanı, kalan süreyle yükselir.':
      'The first to collect 10 correct answer cards opens their hand. Faster answers score more.',
  'Masaya otur': 'Take a seat',
  'Soru hazır. Deste veya kenardan bir cevap kartı al.':
      'The question is ready. Take an answer card from the deck or the discard pile.',
  'Süre doldu. Bu turda puan kazanamadın.':
      "Time is up. You didn't score this turn.",
  'Bu kaynakta kart kalmadı.': 'No cards left here.',
  'Doğru cevap kartını elinden seç.': 'Pick the correct answer card from your hand.',
  'Bu kart soruyu karşılamıyor. Konu etiketini ve haritayı yeniden incele.':
      "This card doesn't answer the question. Check the topic tag and the map again.",
  'Yeni soru hazır. Deste veya kenardan bir kart al.':
      'A new question is ready. Take a card from the deck or the discard pile.',
  'Önce kart kaynağını seç': 'First choose where to draw from',
  'Doğru cevap kartını tut': 'Hold the correct answer card',
  'Bir kartı kenara at': 'Discard a card',
  'Elindeki cevap kartları': 'Answer cards in your hand',
  'Rakiplerin sırası': "Opponents' turn",
  'Senin süren': 'Your time',
  'Harika, elini açtın!': 'Great, you opened your hand!',
  'Yeni el başlat': 'Start a new hand',
  'Ana menüye dön': 'Back to main menu',
};
