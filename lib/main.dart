import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart' hide Text;
import 'package:flutter/widgets.dart' as flutter_metin show Text;
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'ag_baglanti.dart';
import 'guncelleme.dart';
import 'reklam.dart';

part 'ayarlar.dart';
part 'ders_sorulari.dart';
part 'dil.dart';
part 'yds_sorulari.dart';

bool firebaseHazir = false;
String? firebaseBaslatmaSorunu;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);
  try {
    await ayarlariYukle();
  } catch (_) {
    // Kayıt okunamazsa varsayılan profil ve Coğrafya dersiyle açılır.
  }
  // Harita ve çevrimiçi bağlantı açılış ekranında hazırlanır.
  reklamlariBaslat();
  runApp(const KpssPusula());
  // İlk kare çizildikten sonra Play'de yeni sürüm var mı bakılır; varsa
  // güncelleme ekranı kendiliğinden açılır.
  WidgetsBinding.instance.addPostFrameCallback((_) {
    unawaited(guncellemeyiDenetle());
  });
}

class KpssPusula extends StatelessWidget {
  const KpssPusula({super.key});

  ThemeData _tema(Brightness parlaklik) => ThemeData(
    useMaterial3: true,
    brightness: parlaklik,
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: const Color(0xff0d6d77),
        foregroundColor: Colors.white,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        // Lobi iki temada da renkli zemin üstünde; kenarlı düğmeler beyaz.
        foregroundColor: Colors.white,
        side: const BorderSide(color: Color(0xccffffff), width: 1.4),
      ),
    ),
    colorScheme: ColorScheme.fromSeed(
      seedColor: const Color(0xff123d4c),
      brightness: parlaklik,
      primary: parlaklik == Brightness.dark
          ? const Color(0xff7fd6c8)
          : const Color(0xff123d4c),
      secondary: const Color(0xffffc857),
    ),
  );

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<ThemeMode>(
    valueListenable: temaModu,
    builder: (context, mod, _) => DilKapsami(
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        title: 'Atlas Masası Okey',
        theme: _tema(Brightness.light),
        darkTheme: _tema(Brightness.dark),
        themeMode: mod,
        home: const AcilisEkrani(),
      ),
    ),
  );
}

const int desteKartSayisi = 106;
const int hedefDogru = 10;
const int turSuresi = 30;
const int acmaDogru = 10;
const int bitisDogru = 16;
const int okeyElTasSayisi = 10;
const int robotBeklemeSuresi = 10;

/// Oyun masası açıldığında Android'in durum ve gezinme çubukları oyunun
/// üzerine yer kaplamaz. Salon ve diğer ekranlara dönülünce normal davranış
/// geri gelir; sistem düğmeleri kenardan kaydırılırsa geçici olarak görünür.
Future<void> oyunMasasiTamEkranAc() =>
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);

Future<void> oyunMasasiTamEkranKapat() =>
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);

class GeoCard {
  const GeoCard({
    required this.id,
    required this.konu,
    required this.cevap,
    required this.soru,
    required this.aciklama,
    this.harita,
    this.ders = Ders.cografya,
  });

  final String id;
  final String konu;
  final String cevap;
  final String soru;
  final String aciklama;
  final MapPin? harita;
  final Ders ders;
}

/// Numaralı harita sorusundaki işaretin gerçek konumu (derece cinsinden).
class MapPin {
  const MapPin(this.boylam, this.enlem, this.isaret);

  final double boylam;
  final double enlem;
  final String isaret;
}

enum CografiEfektTuru { akarsu, dag, ova, plato, gol, karstik, maden, bitki }

class CografiEfekt {
  const CografiEfekt({
    required this.boylam,
    required this.enlem,
    required this.tur,
    required this.baslik,
    this.ogeler = const [],
  });

  final double boylam;
  final double enlem;
  final CografiEfektTuru tur;
  final String baslik;

  /// Haritada kabartılacak ya da akıtılacak gerçek yerler (il, nehir, dağ…).
  final List<HaritaOgesi> ogeler;
}

/// Doğru cevap efektinin (nehrin akışı, kabartma) ekranda kalma süresi.
const cografiEfektSuresi = Duration(milliseconds: 3400);

/// Doğru cevap işlendiğinde masadaki Türkiye haritasında gösterilecek
/// coğrafi şekli belirler. Cevapta ya da açıklamada gerçek bir yer (il,
/// nehir, dağ, ova, göl) geçiyorsa o yer haritada kabartılır; geçmiyorsa
/// coğrafya sorularında konunun ilişkili olduğu noktada simge açılır.
CografiEfekt? cografiEfektIcin(GeoCard kart) {
  final metin = trKucuk('${kart.cevap} ${kart.soru} ${kart.aciklama}');
  final tur = _cografiEfektTuru(metin);
  final ogeler = cevapVurgulari(kart);
  if (ogeler.isNotEmpty) {
    return CografiEfekt(
      boylam: 0,
      enlem: 0,
      tur: tur,
      baslik: kart.cevap,
      ogeler: ogeler,
    );
  }
  if (kart.ders != Ders.cografya) return null;
  final bilinenYerler = <String, List<double>>{
    'gediz': [27.90, 38.60],
    'büyük menderes': [27.60, 37.80],
    'küçük menderes': [27.70, 38.10],
    'kızılırmak': [34.90, 40.00],
    'yeşilırmak': [36.50, 40.60],
    'sakarya': [30.50, 40.40],
    'fırat': [39.00, 38.50],
    'dicle': [40.40, 37.70],
    'çoruh': [41.60, 40.90],
    'seyhan': [35.30, 37.30],
    'ceyhan': [36.00, 37.20],
    'asi nehri': [36.20, 36.30],
    'aras': [43.50, 40.00],
    'ağrı dağı': [44.30, 39.70],
    'kaçkar': [41.15, 40.85],
    'toros': [33.50, 37.00],
    'uludağ': [29.15, 40.07],
    'erciyes': [35.45, 38.53],
    'konya': [32.50, 37.90],
    'çukurova': [35.30, 36.90],
    'harran': [39.00, 36.85],
    'bafra': [35.90, 41.60],
    'samsun': [36.33, 41.29],
    'çarşamba': [36.70, 41.20],
    'van gölü': [42.90, 38.65],
    'tuz gölü': [33.40, 38.80],
    'erzurum-kars': [42.00, 40.30],
    'istranca': [27.60, 41.80],
    'zonguldak': [31.80, 41.45],
    'menteşe': [28.40, 37.20],
  };
  for (final yer in bilinenYerler.entries) {
    if (metin.contains(yer.key)) {
      return CografiEfekt(
        boylam: yer.value[0],
        enlem: yer.value[1],
        tur: tur,
        baslik: kart.cevap,
      );
    }
  }
  final pin = kart.harita;
  if (pin != null) {
    return CografiEfekt(
      boylam: pin.boylam,
      enlem: pin.enlem,
      tur: tur,
      baslik: kart.cevap,
    );
  }
  final bolge = _bolgeNoktasi(metin);
  return CografiEfekt(
    boylam: bolge[0],
    enlem: bolge[1],
    tur: tur,
    baslik: kart.cevap,
  );
}

CografiEfektTuru _cografiEfektTuru(String metin) {
  const akarsular = [
    'akarsu',
    'nehri',
    'ırmak',
    'çay',
    'gediz',
    'menderes',
    'fırat',
    'dicle',
    'çoruh',
    'seyhan',
    'ceyhan',
    'yeşilırmak',
    'kızılırmak',
    'sakarya',
    'aras',
    'asi',
  ];
  if (akarsular.any(metin.contains)) return CografiEfektTuru.akarsu;
  if (metin.contains('dağ') || metin.contains('horst')) {
    return CografiEfektTuru.dag;
  }
  if (metin.contains('ova') || metin.contains('delta')) {
    return CografiEfektTuru.ova;
  }
  if (metin.contains('plato')) return CografiEfektTuru.plato;
  if (metin.contains('göl') || metin.contains('deniz')) {
    return CografiEfektTuru.gol;
  }
  if (metin.contains('karst') ||
      metin.contains('obruk') ||
      metin.contains('düden') ||
      metin.contains('mağara')) {
    return CografiEfektTuru.karstik;
  }
  if (metin.contains('maden') ||
      metin.contains('bor') ||
      metin.contains('linyit') ||
      metin.contains('petrol')) {
    return CografiEfektTuru.maden;
  }
  return CografiEfektTuru.bitki;
}

List<double> _bolgeNoktasi(String metin) {
  if (metin.contains('ege') ||
      metin.contains('izmir') ||
      metin.contains('manisa') ||
      metin.contains('aydın'))
    return [28.0, 38.4];
  if (metin.contains('marmara') ||
      metin.contains('trakya') ||
      metin.contains('bursa'))
    return [28.6, 40.4];
  if (metin.contains('karadeniz') ||
      metin.contains('samsun') ||
      metin.contains('trabzon'))
    return [37.0, 41.0];
  if (metin.contains('akdeniz') ||
      metin.contains('antalya') ||
      metin.contains('adana'))
    return [33.5, 36.9];
  if (metin.contains('doğu anadolu') ||
      metin.contains('erzurum') ||
      metin.contains('van'))
    return [42.0, 39.3];
  if (metin.contains('güneydoğu') ||
      metin.contains('şanlıurfa') ||
      metin.contains('gaziantep'))
    return [39.6, 37.4];
  if (metin.contains('iç anadolu') ||
      metin.contains('ankara') ||
      metin.contains('konya'))
    return [33.0, 39.0];
  return [34.0, 39.2];
}

/// Masada ve harita sorularında kullanılan gerçek Türkiye haritası: 81 ilin
/// sınırları assets/data/turkiye_iller.json içindedir. Koordinatlar boylamı
/// cos(39°) ile düzeltilmiş eşdikdörtgen izdüşümde, genişlik 1 olacak
/// biçimde ölçeklenmiştir; yükseklik [oran] kadardır. İl sınırlarının altında
/// aynı izdüşümde üretilmiş fiziki harita (turkiye_fiziki.png) durur;
/// nehir, göl, dağ, ova ve platolar turkiye_fiziki.json içindedir.
class TurkiyeIli {
  const TurkiyeIli({
    required this.ad,
    required this.plaka,
    required this.bolge,
    required this.merkez,
    required this.yol,
  });

  final String ad;
  final int plaka;
  final int bolge;
  final Offset merkez;
  final Path yol;
}

/// Haritada kabartma ya da akış olarak vurgulanabilen yer türleri.
enum HaritaOgesiTuru { il, bolge, nehir, dag, zirve, ova, plato, gol }

class HaritaOgesi {
  HaritaOgesi({
    required this.ad,
    required this.tur,
    required this.anahtarlar,
    required this.yol,
    required this.etiket,
    this.kollar = const [],
  });

  final String ad;
  final HaritaOgesiTuru tur;

  /// Soru metninde aranan küçük harfli adlar.
  final List<String> anahtarlar;

  /// Birim koordinatlarda alan ya da çizgi; nehirlerde kaynaktan ağza doğru.
  final Path yol;

  /// Nehrin ana koldan ayrı çizilen parçaları.
  final List<Path> kollar;
  final Offset etiket;

  bool get alanMi => switch (tur) {
    HaritaOgesiTuru.nehir ||
    HaritaOgesiTuru.dag ||
    HaritaOgesiTuru.zirve => false,
    _ => true,
  };
}

/// Dart'ın toLowerCase'i Türkçe I/İ harflerini yanlış çevirir.
String trKucuk(String metin) =>
    metin.replaceAll('I', 'ı').replaceAll('İ', 'i').toLowerCase();

const _turkceHarfler = 'abcçdefgğhıijklmnoöpqrsştuüvwxyzâîû';

bool _harfMi(String metin, int i) =>
    i >= 0 && i < metin.length && _turkceHarfler.contains(metin[i]);

int _kelimeAra(String metin, String anahtar, {required bool tamKelime}) {
  var bas = 0;
  while (true) {
    final i = metin.indexOf(anahtar, bas);
    if (i < 0) return -1;
    if (!_harfMi(metin, i - 1) &&
        (!tamKelime || !_harfMi(metin, i + anahtar.length))) {
      return i;
    }
    bas = i + 1;
  }
}

/// [metin] içinde adı geçen yerleri bulur. Özel adlar (Konya Ovası, Ağrı
/// Dağı) önce eşleşip metinden düşülür; böylece Konya ayrıca il olarak
/// boyanmaz. İl adları yalnız büyük harfle yazıldığında sayılır ki "ordu"
/// gibi sıradan kelimeler il sanılmasın.
List<HaritaOgesi> haritaOgeleriniBul(String metin) {
  final harita = TurkiyeHaritasi.yuklu;
  if (harita == null || metin.isEmpty) return const [];
  var kalan = trKucuk(metin);
  final bulunan = <HaritaOgesi>[];
  for (final oge in harita.aranabilirOgeler) {
    final il = oge.tur == HaritaOgesiTuru.il;
    for (final anahtar in oge.anahtarlar) {
      final konum = _kelimeAra(
        kalan,
        anahtar,
        tamKelime: il || anahtar.length <= 4,
      );
      if (konum < 0) continue;
      if (il && metin[konum] == trKucuk(metin[konum])) continue;
      kalan = kalan.replaceRange(
        konum,
        konum + anahtar.length,
        ' ' * anahtar.length,
      );
      bulunan.add(oge);
      break;
    }
  }
  return bulunan;
}

/// Soru gösterilirken metinde geçen yerler kabartılır; cevabı ele veren yer
/// (cevapta da geçen) vurgulanmaz.
List<HaritaOgesi> soruVurgulari(GeoCard soru) {
  if (soru.ders == Ders.yds) return const [];
  final cevapta = haritaOgeleriniBul(soru.cevap).toSet();
  return [
    for (final oge in haritaOgeleriniBul(soru.soru))
      if (!cevapta.contains(oge)) oge,
  ];
}

/// Doğru cevap gösterilirken önce cevabın kendisi, yoksa soru ve açıklamada
/// geçen yerler vurgulanır.
List<HaritaOgesi> cevapVurgulari(GeoCard kart) {
  if (kart.ders == Ders.yds) return const [];
  final cevap = haritaOgeleriniBul(kart.cevap);
  if (cevap.isNotEmpty) return cevap;
  return haritaOgeleriniBul('${kart.soru} ${kart.aciklama}').take(3).toList();
}

class TurkiyeHaritasi {
  TurkiyeHaritasi._({
    required this.oran,
    required this.iller,
    required this.ogeler,
    required this.fiziki,
    required double kx,
    required double minX,
    required double minY,
    required double w,
  }) : _kx = kx,
       _minX = minX,
       _minY = minY,
       _w = w,
       tumu = Path() {
    for (final il in iller) {
      tumu.addPath(il.yol, Offset.zero);
    }
    final bolgeler = <HaritaOgesi>[];
    for (var b = 0; b < bolgeAdlari.length; b++) {
      final yol = Path();
      var merkez = Offset.zero;
      var sayi = 0;
      for (final il in iller.where((il) => il.bolge == b)) {
        yol.addPath(il.yol, Offset.zero);
        merkez += il.merkez;
        sayi++;
      }
      bolgeler.add(
        HaritaOgesi(
          ad: '${bolgeAdlari[b]} Bölgesi',
          tur: HaritaOgesiTuru.bolge,
          anahtarlar: _bolgeAnahtarlari[b],
          yol: yol,
          etiket: merkez / max(1, sayi).toDouble(),
        ),
      );
    }
    aranabilirOgeler = [
      ...ogeler,
      ...bolgeler,
      for (final il in iller)
        HaritaOgesi(
          ad: il.ad,
          tur: HaritaOgesiTuru.il,
          anahtarlar: [trKucuk(il.ad), ...?_ilEkAdlari[il.ad]],
          yol: il.yol,
          etiket: il.merkez,
        ),
    ];
  }

  static TurkiyeHaritasi? yuklu;

  static const bolgeAdlari = [
    'Marmara',
    'Ege',
    'Akdeniz',
    'İç Anadolu',
    'Karadeniz',
    'Doğu Anadolu',
    'Güneydoğu Anadolu',
  ];

  static const _bolgeAnahtarlari = [
    ['marmara bölge'],
    ['ege bölge', 'ege kıyı', 'egede'],
    ['akdeniz bölge'],
    ['iç anadolu'],
    ['karadeniz bölge', 'karadeniz kıyı'],
    ['doğu anadolu'],
    ['güneydoğu anadolu'],
  ];

  static const _ilEkAdlari = {
    'Afyonkarahisar': ['afyon'],
    'Kahramanmaraş': ['maraş'],
    'Şanlıurfa': ['urfa'],
    'Mersin': ['içel'],
  };

  static const bolgeRenkleri = [
    Color(0xfff2b880),
    Color(0xffa8cf8e),
    Color(0xffee9277),
    Color(0xfff3dc96),
    Color(0xff74c0a0),
    Color(0xffbfa3d4),
    Color(0xffd6a86e),
  ];

  final double oran;
  final List<TurkiyeIli> iller;

  /// Fiziki verideki nehir, göl, dağ, zirve, ova ve platolar.
  final List<HaritaOgesi> ogeler;
  late final List<HaritaOgesi> aranabilirOgeler;
  final ui.Image? fiziki;
  final Path tumu;
  final double _kx;
  final double _minX;
  final double _minY;
  final double _w;

  static Future<void> yukle() async {
    if (yuklu != null) return;
    final veri =
        jsonDecode(
              await rootBundle.loadString('assets/data/turkiye_iller.json'),
            )
            as Map<String, dynamic>;
    final iller = <TurkiyeIli>[];
    for (final ham in veri['iller'] as List<dynamic>) {
      final il = ham as Map<String, dynamic>;
      final yol = Path()..fillType = PathFillType.evenOdd;
      for (final halka in il['p'] as List<dynamic>) {
        _yolaEkle(yol, halka as List<dynamic>, kapali: true);
      }
      final merkez = (il['m'] as List<dynamic>).cast<num>();
      iller.add(
        TurkiyeIli(
          ad: il['ad'] as String,
          plaka: il['plaka'] as int,
          bolge: il['bolge'] as int,
          merkez: Offset(merkez[0].toDouble(), merkez[1].toDouble()),
          yol: yol,
        ),
      );
    }
    var ogeler = <HaritaOgesi>[];
    ui.Image? fiziki;
    try {
      ogeler = _ogeleriOku(
        jsonDecode(
              await rootBundle.loadString('assets/data/turkiye_fiziki.json'),
            )
            as Map<String, dynamic>,
      );
      final bayt = await rootBundle.load('assets/data/turkiye_fiziki.png');
      final codec = await ui.instantiateImageCodec(bayt.buffer.asUint8List());
      fiziki = (await codec.getNextFrame()).image;
    } catch (_) {
      // Fiziki katman yüklenemezse il haritası bölge renkleriyle çizilir.
    }
    yuklu = TurkiyeHaritasi._(
      oran: (veri['oran'] as num).toDouble(),
      iller: iller,
      ogeler: ogeler,
      fiziki: fiziki,
      kx: (veri['kx'] as num).toDouble(),
      minX: (veri['minX'] as num).toDouble(),
      minY: (veri['minY'] as num).toDouble(),
      w: (veri['W'] as num).toDouble(),
    );
  }

  static void _yolaEkle(Path yol, List<dynamic> ham, {required bool kapali}) {
    final sayilar = ham.cast<num>();
    if (sayilar.length < 2) return;
    yol.moveTo(sayilar[0].toDouble(), sayilar[1].toDouble());
    for (var i = 2; i + 1 < sayilar.length; i += 2) {
      yol.lineTo(sayilar[i].toDouble(), sayilar[i + 1].toDouble());
    }
    if (kapali) yol.close();
  }

  static List<HaritaOgesi> _ogeleriOku(Map<String, dynamic> veri) {
    const turler = {
      'nehir': HaritaOgesiTuru.nehir,
      'dag': HaritaOgesiTuru.dag,
      'zirve': HaritaOgesiTuru.zirve,
      'ova': HaritaOgesiTuru.ova,
      'plato': HaritaOgesiTuru.plato,
      'gol': HaritaOgesiTuru.gol,
    };
    final sonuc = <HaritaOgesi>[];
    for (final ham in veri['ogeler'] as List<dynamic>) {
      final oge = ham as Map<String, dynamic>;
      final tur = turler[oge['tur']];
      if (tur == null) continue;
      final p = (oge['p'] as List<dynamic>).cast<num>();
      final cizgi = tur == HaritaOgesiTuru.nehir || tur == HaritaOgesiTuru.dag;
      final yol = Path()..fillType = PathFillType.evenOdd;
      final kollar = <Path>[];
      Offset etiket;
      if (tur == HaritaOgesiTuru.zirve) {
        etiket = Offset(p[0].toDouble(), p[1].toDouble());
      } else {
        _yolaEkle(yol, p, kapali: !cizgi);
        final ekler = (oge['p2'] as List<dynamic>?) ?? const [];
        for (final ek in ekler) {
          if (tur == HaritaOgesiTuru.nehir) {
            final kol = Path();
            _yolaEkle(kol, ek as List<dynamic>, kapali: false);
            kollar.add(kol);
          } else {
            _yolaEkle(yol, ek as List<dynamic>, kapali: true);
          }
        }
        if (cizgi) {
          final orta = (p.length ~/ 4) * 2;
          etiket = Offset(p[orta].toDouble(), p[orta + 1].toDouble());
        } else {
          var x = 0.0, y = 0.0;
          for (var i = 0; i + 1 < p.length; i += 2) {
            x += p[i];
            y += p[i + 1];
          }
          etiket = Offset(x, y) / (p.length / 2);
        }
      }
      sonuc.add(
        HaritaOgesi(
          ad: oge['ad'] as String,
          tur: tur,
          anahtarlar: (oge['a'] as List<dynamic>).cast<String>(),
          yol: yol,
          etiket: etiket,
          kollar: kollar,
        ),
      );
    }
    return sonuc;
  }

  /// Masadaki harita yer kaplasın diye en fazla bu oranda enine uzatılır.
  static const double enineEsneme = 1.3;

  /// Haritayı [kutu] içine ortalar. Önce en-boy oranı korunarak sığdırılır,
  /// sonra yan boşluk varsa genişlik [enineEsneme] katına kadar uzatılır.
  Rect yerlesim(Rect kutu) {
    final sigan = min(kutu.width, kutu.height / oran);
    return Rect.fromCenter(
      center: kutu.center,
      width: min(kutu.width, sigan * enineEsneme),
      height: sigan * oran,
    );
  }

  /// [alan] içindeki dikey ölçek; yatay ölçek her zaman alan.width'tir.
  double _dikeyOlcek(Rect alan) => alan.height / oran;

  /// Boylam/enlemi [alan] içindeki ekran noktasına çevirir.
  Offset konum(Rect alan, double boylam, double enlem) => Offset(
    alan.left + alan.width * ((boylam * _kx - _minX) / _w),
    alan.top + _dikeyOlcek(alan) * ((-enlem - _minY) / _w),
  );

  /// Birim koordinatlı bir yolu [alan] ölçeğindeki ekran yoluna çevirir.
  Path ekranYolu(Path yol, Rect alan) {
    final s = alan.width;
    final sy = _dikeyOlcek(alan);
    return yol.transform(
      Float64List.fromList([
        s, 0, 0, 0, //
        0, sy, 0, 0, //
        0, 0, 1, 0, //
        alan.left, alan.top, 0, 1,
      ]),
    );
  }

  Offset ekranNoktasi(Offset birim, Rect alan) => Offset(
    alan.left + birim.dx * alan.width,
    alan.top + birim.dy * _dikeyOlcek(alan),
  );

  /// Fiziki görüntüyü [alan] ölçeğinde çizer; kırpma çağırana aittir.
  void fizikiCiz(Canvas canvas, Rect alan) {
    final resim = fiziki;
    if (resim == null) return;
    canvas.drawImageRect(
      resim,
      Rect.fromLTWH(0, 0, resim.width.toDouble(), resim.height.toDouble()),
      alan,
      Paint()..filterQuality = FilterQuality.medium,
    );
  }

  /// Haritayı birim koordinatlardan [alan] ölçeğine taşıyarak çizer.
  void ciz(
    Canvas canvas,
    Rect alan, {
    double dolguOpakligi = .78,
    bool plakalar = false,
    bool golgeli = true,
  }) {
    final olcek = alan.width;
    final resim = fiziki;
    canvas.save();
    canvas.translate(alan.left, alan.top);
    canvas.scale(olcek, _dikeyOlcek(alan));
    if (golgeli) {
      canvas.drawPath(
        tumu.shift(const Offset(.004, .006)),
        Paint()
          ..color = const Color(0x8c06181b)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, 6 / olcek),
      );
    }
    // Kalın dış çizgi dolgunun altında kalır; böylece yalnız ülke sınırı
    // ve kıyılar belirgin görünür, iller arası sınırlar ince kalır.
    canvas.drawPath(
      tumu,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.2 / olcek
        ..strokeJoin = StrokeJoin.round
        ..color = const Color(0xfffff4dc).withValues(alpha: .85),
    );
    if (resim != null) {
      // Fiziki harita il sınırlarının altında durur; bölge renkleri yalnız
      // hafif bir tül olarak kalır ki yükselti renkleri okunsun.
      canvas.save();
      canvas.clipPath(tumu);
      canvas.drawImageRect(
        resim,
        Rect.fromLTWH(0, 0, resim.width.toDouble(), resim.height.toDouble()),
        Rect.fromLTWH(0, 0, 1, oran),
        Paint()..filterQuality = FilterQuality.medium,
      );
      canvas.restore();
      for (final il in iller) {
        canvas.drawPath(
          il.yol,
          Paint()
            ..color = bolgeRenkleri[il.bolge].withValues(
              alpha: dolguOpakligi * .14,
            ),
        );
      }
      final nehir = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = max(.7, olcek * .0016) / olcek
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = const Color(0xff2f7fc4).withValues(alpha: .8);
      for (final oge in ogeler) {
        if (oge.tur != HaritaOgesiTuru.nehir) continue;
        canvas.drawPath(oge.yol, nehir);
        for (final kol in oge.kollar) {
          canvas.drawPath(kol, nehir);
        }
      }
    } else {
      for (final il in iller) {
        final renk = bolgeRenkleri[il.bolge];
        canvas.drawPath(
          il.yol,
          Paint()..color = renk.withValues(alpha: dolguOpakligi),
        );
      }
    }
    final ilSiniri = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = max(.7, olcek * .0013) / olcek
      ..strokeJoin = StrokeJoin.round
      ..color = const Color(0xff3a2a1c).withValues(alpha: .55);
    for (final il in iller) {
      canvas.drawPath(il.yol, ilSiniri);
    }
    canvas.restore();

    if (plakalar && olcek > 360) {
      final yaziBoyu = (olcek * .0125).clamp(6.0, 11.0).toDouble();
      for (final il in iller) {
        final yazi = TextPainter(
          text: TextSpan(
            text: il.plaka.toString().padLeft(2, '0'),
            style: TextStyle(
              color: const Color(0xff2b1d12).withValues(alpha: .5),
              fontSize: yaziBoyu,
              fontWeight: FontWeight.w800,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        final merkez = ekranNoktasi(il.merkez, alan);
        yazi.paint(canvas, merkez - Offset(yazi.width / 2, yazi.height / 2));
      }
    }
  }

  /// Bir yeri haritadan kalkmış (kabartma) gibi çizer. Alanlarda o parçanın
  /// fiziki haritası yukarı kalkar ve altına gölge düşer; dağlar sırt olarak
  /// yükselir; nehirler kaynaktan ağza doğru akarak çizilir. [ilerleme]
  /// 0→1 giriş animasyonu, [nabiz] 0→1 hafif soluma, [opaklik] çıkıştır.
  void kabartmaCiz(
    Canvas canvas,
    Rect alan,
    HaritaOgesi oge, {
    required double ilerleme,
    double nabiz = 0,
    double opaklik = 1,
    bool etiketli = true,
  }) {
    if (opaklik <= 0) return;
    final g = alan.width;
    switch (oge.tur) {
      case HaritaOgesiTuru.nehir:
        _nehirCiz(canvas, alan, oge, ilerleme, nabiz, opaklik);
      case HaritaOgesiTuru.dag:
        _sirtCiz(canvas, alan, oge, ilerleme, opaklik);
      case HaritaOgesiTuru.zirve:
        _zirveCiz(canvas, alan, oge, ilerleme, nabiz, opaklik);
      case _:
        _alanKabart(canvas, alan, oge, ilerleme, nabiz, opaklik);
    }
    if (etiketli && ilerleme > .35) {
      final kalk = oge.alanMi ? 3.5 * ilerleme : 0.0;
      final nokta = oge.tur == HaritaOgesiTuru.zirve
          ? ekranNoktasi(oge.etiket, alan) - Offset(0, g * .045)
          : ekranNoktasi(oge.etiket, alan) - Offset(kalk * .3, kalk);
      _etiketCiz(
        canvas,
        oge,
        nokta,
        (g * .026).clamp(8.0, 13.0).toDouble(),
        opaklik * ((ilerleme - .35) / .3).clamp(0.0, 1.0),
      );
    }
  }

  static Color vurguRengi(HaritaOgesiTuru tur) => switch (tur) {
    HaritaOgesiTuru.il || HaritaOgesiTuru.bolge => const Color(0xffffd166),
    HaritaOgesiTuru.ova => const Color(0xff8ef08a),
    HaritaOgesiTuru.plato => const Color(0xffffb35c),
    HaritaOgesiTuru.gol || HaritaOgesiTuru.nehir => const Color(0xff7fe3ff),
    HaritaOgesiTuru.dag || HaritaOgesiTuru.zirve => const Color(0xffffc08a),
  };

  void _alanKabart(
    Canvas canvas,
    Rect alan,
    HaritaOgesi oge,
    double ilerleme,
    double nabiz,
    double opaklik,
  ) {
    final yol = ekranYolu(oge.yol, alan);
    final renk = vurguRengi(oge.tur);
    final kalk =
        (alan.width * .009).clamp(2.5, 7.0) * ilerleme * (1 + .2 * nabiz);
    final kayma = Offset(-kalk * .3, -kalk);
    canvas.drawPath(
      yol.shift(Offset(kalk * .5, kalk * 1.1)),
      Paint()
        ..color = const Color(0xff04161a).withValues(alpha: .62 * opaklik)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, 1.5 + kalk * .8),
    );
    canvas.save();
    canvas.translate(kayma.dx, kayma.dy);
    canvas.save();
    canvas.clipPath(yol);
    canvas.saveLayer(
      null,
      Paint()..color = Colors.white.withValues(alpha: opaklik),
    );
    if (fiziki != null) {
      fizikiCiz(canvas, alan);
    } else {
      canvas.drawPath(yol, Paint()..color = const Color(0xffe8d6a8));
    }
    final ton = switch (oge.tur) {
      HaritaOgesiTuru.gol => .5,
      HaritaOgesiTuru.ova || HaritaOgesiTuru.plato => .34,
      HaritaOgesiTuru.bolge => .1,
      _ => .16,
    };
    canvas.drawPath(yol, Paint()..color = renk.withValues(alpha: ton));
    // Sol üst kenarda ışık, sağ alt kenarda gölge: kabartma hissi.
    final kenar = max(2.0, kalk * .7);
    canvas.drawPath(
      yol.shift(Offset(kenar * .5, kenar * .5)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = kenar
        ..color = Colors.white.withValues(alpha: .55),
    );
    canvas.drawPath(
      yol.shift(Offset(-kenar * .5, -kenar * .5)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = kenar
        ..color = const Color(0xff2b1a0c).withValues(alpha: .45),
    );
    canvas.restore();
    canvas.restore();
    canvas.drawPath(
      yol,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.5 + 2 * nabiz
        ..strokeJoin = StrokeJoin.round
        ..color = renk.withValues(alpha: (.45 + .25 * nabiz) * opaklik)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
    );
    canvas.drawPath(
      yol,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..strokeJoin = StrokeJoin.round
        ..color = renk.withValues(alpha: opaklik),
    );
    canvas.restore();
  }

  Path _kismiYol(Path yol, double oran) {
    final sonuc = Path();
    final metrikler = yol.computeMetrics().toList();
    final toplam = metrikler.fold<double>(0, (t, m) => t + m.length);
    var kalan = toplam * oran.clamp(0.0, 1.0);
    for (final m in metrikler) {
      if (kalan <= 0) break;
      sonuc.addPath(m.extractPath(0, min(kalan, m.length)), Offset.zero);
      kalan -= m.length;
    }
    return sonuc;
  }

  void _nehirCiz(
    Canvas canvas,
    Rect alan,
    HaritaOgesi oge,
    double ilerleme,
    double nabiz,
    double opaklik,
  ) {
    final kalin = (alan.width * .0075).clamp(2.2, 5.0).toDouble();
    final parcalar = [oge.yol, ...oge.kollar];
    for (var i = 0; i < parcalar.length; i++) {
      final ekran = ekranYolu(parcalar[i], alan);
      // Ana kol önce akar, kollar ona yetişir.
      final oran = i == 0 ? ilerleme : ((ilerleme - .15) / .85);
      final yol = _kismiYol(ekran, oran);
      canvas.drawPath(
        yol,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = kalin * 3.2
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..color = const Color(0xff7fe3ff).withValues(alpha: .5 * opaklik)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, kalin),
      );
      canvas.drawPath(
        yol.shift(Offset(kalin * .3, kalin * .5)),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = kalin
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..color = const Color(0xff07243a).withValues(alpha: .45 * opaklik),
      );
      canvas.drawPath(
        yol,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = kalin
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..color = const Color(0xff1b7fdc).withValues(alpha: opaklik),
      );
      canvas.drawPath(
        yol,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = kalin * .38
          ..strokeCap = StrokeCap.round
          ..color = const Color(0xffd8f6ff).withValues(alpha: .8 * opaklik),
      );
      if (i != 0) continue;
      final metrikler = ekran.computeMetrics().toList();
      final toplam = metrikler.fold<double>(0, (t, m) => t + m.length);
      Offset? konumu(double mesafe) {
        for (final m in metrikler) {
          if (mesafe <= m.length) {
            return m.getTangentForOffset(mesafe)?.position;
          }
          mesafe -= m.length;
        }
        return null;
      }

      if (ilerleme < 1) {
        // Akışın başı: suyun ilerlediği nokta parlar.
        final bas = konumu(toplam * ilerleme);
        if (bas != null) {
          canvas.drawCircle(
            bas,
            kalin * 2.4,
            Paint()
              ..color = const Color(0xffb8f4ff).withValues(alpha: .8 * opaklik)
              ..maskFilter = MaskFilter.blur(BlurStyle.normal, kalin),
          );
          canvas.drawCircle(bas, kalin * .9, Paint()..color = Colors.white);
        }
      } else {
        // Akış tamamlanınca su, kaynaktan ağza doğru akmaya devam eder.
        for (var k = 0; k < 7; k++) {
          final nokta = konumu(toplam * ((k / 7 + nabiz * .5) % 1));
          if (nokta == null) continue;
          canvas.drawCircle(
            nokta,
            kalin * .55,
            Paint()..color = Colors.white.withValues(alpha: .9 * opaklik),
          );
        }
      }
    }
    final bas = oge.yol.computeMetrics().firstOrNull?.getTangentForOffset(0);
    if (bas != null && ilerleme > .05) {
      // Kaynak noktası
      final kaynak = ekranNoktasi(bas.position, alan);
      canvas.drawCircle(
        kaynak,
        kalin * 1.3,
        Paint()..color = const Color(0xff0d4f8f).withValues(alpha: opaklik),
      );
      canvas.drawCircle(
        kaynak,
        kalin * 1.3,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2
          ..color = Colors.white.withValues(alpha: opaklik),
      );
    }
  }

  void _sirtCiz(
    Canvas canvas,
    Rect alan,
    HaritaOgesi oge,
    double ilerleme,
    double opaklik,
  ) {
    final ekran = ekranYolu(oge.yol, alan);
    final yol = _kismiYol(ekran, ilerleme);
    final kalin = (alan.width * .02).clamp(6.0, 15.0).toDouble();
    Paint cizgi(double kalinlik, Color renk) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = kalinlik
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = renk;
    canvas.drawPath(
      yol.shift(Offset(kalin * .25, kalin * .45)),
      cizgi(kalin, const Color(0xff1c0f06).withValues(alpha: .6 * opaklik))
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, kalin * .3),
    );
    canvas.drawPath(
      yol,
      cizgi(kalin, const Color(0xff8a5129).withValues(alpha: opaklik)),
    );
    canvas.drawPath(
      yol.shift(Offset(-kalin * .12, -kalin * .2)),
      cizgi(
        kalin * .45,
        const Color(0xffe9bf85).withValues(alpha: .9 * opaklik),
      ),
    );
    // Sırt boyunca küçük doruklar
    final adim = kalin * 1.8;
    for (final m in yol.computeMetrics()) {
      for (var d = adim * .5; d < m.length; d += adim) {
        final t = m.getTangentForOffset(d);
        if (t == null) continue;
        final p = t.position - Offset(0, kalin * .2);
        final r = kalin * .42;
        final tepe = Path()
          ..moveTo(p.dx - r, p.dy + r * .5)
          ..lineTo(p.dx, p.dy - r)
          ..lineTo(p.dx + r, p.dy + r * .5)
          ..close();
        canvas.drawPath(
          tepe,
          Paint()..color = const Color(0xff5e3417).withValues(alpha: opaklik),
        );
        final kar = Path()
          ..moveTo(p.dx - r * .4, p.dy - r * .4)
          ..lineTo(p.dx, p.dy - r)
          ..lineTo(p.dx + r * .4, p.dy - r * .4)
          ..close();
        canvas.drawPath(
          kar,
          Paint()..color = Colors.white.withValues(alpha: .9 * opaklik),
        );
      }
    }
  }

  void _zirveCiz(
    Canvas canvas,
    Rect alan,
    HaritaOgesi oge,
    double ilerleme,
    double nabiz,
    double opaklik,
  ) {
    final p = ekranNoktasi(oge.etiket, alan);
    final buyume = Curves.easeOutBack.transform(ilerleme.clamp(0.0, 1.0));
    final r = (alan.width * .03).clamp(8.0, 20.0) * buyume;
    if (r <= 0) return;
    canvas.drawCircle(
      p,
      r * (1.4 + .35 * nabiz),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = const Color(0xffffc08a).withValues(alpha: .7 * opaklik),
    );
    canvas.drawOval(
      Rect.fromCenter(
        center: p + Offset(r * .25, r * .15),
        width: r * 2.4,
        height: r * .8,
      ),
      Paint()
        ..color = const Color(0xff1c0f06).withValues(alpha: .55 * opaklik)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, r * .25),
    );
    final govde = Path()
      ..moveTo(p.dx - r, p.dy)
      ..lineTo(p.dx - r * .1, p.dy - r * 1.5)
      ..lineTo(p.dx + r, p.dy)
      ..close();
    canvas.drawPath(
      govde,
      Paint()
        ..shader = LinearGradient(
          colors: [
            const Color(0xffc98c55).withValues(alpha: opaklik),
            const Color(0xff6a3b1b).withValues(alpha: opaklik),
          ],
        ).createShader(Rect.fromLTRB(p.dx - r, p.dy - r * 1.5, p.dx + r, p.dy)),
    );
    final kar = Path()
      ..moveTo(p.dx - r * .45, p.dy - r * .82)
      ..lineTo(p.dx - r * .1, p.dy - r * 1.5)
      ..lineTo(p.dx + r * .38, p.dy - r * .9)
      ..lineTo(p.dx + r * .1, p.dy - r * .75)
      ..close();
    canvas.drawPath(
      kar,
      Paint()..color = Colors.white.withValues(alpha: opaklik),
    );
    canvas.drawPath(
      govde,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.3
        ..color = const Color(0xffffe4c4).withValues(alpha: opaklik),
    );
  }

  void _etiketCiz(
    Canvas canvas,
    HaritaOgesi oge,
    Offset nokta,
    double boy,
    double opaklik,
  ) {
    if (opaklik <= 0) return;
    final yazi = TextPainter(
      text: TextSpan(
        text: oge.ad,
        style: TextStyle(
          color: Colors.white.withValues(alpha: opaklik),
          fontSize: boy,
          fontWeight: FontWeight.w900,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    final kutu = Rect.fromCenter(
      center: nokta,
      width: yazi.width + boy * 1.6,
      height: yazi.height + boy * .5,
    );
    final cerceve = RRect.fromRectAndRadius(kutu, Radius.circular(boy));
    canvas.drawRRect(
      cerceve.shift(const Offset(0, 1.5)),
      Paint()..color = Colors.black.withValues(alpha: .35 * opaklik),
    );
    canvas.drawRRect(
      cerceve,
      Paint()..color = const Color(0xff0c2b30).withValues(alpha: .88 * opaklik),
    );
    canvas.drawRRect(
      cerceve,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..color = vurguRengi(oge.tur).withValues(alpha: opaklik),
    );
    yazi.paint(canvas, Offset(kutu.left + boy * .8, kutu.top + boy * .25));
  }
}

/// Masa çerçevesinin üst rayı, ekran yüksekliğine oranla: `dis` rayın dış
/// (üst) kenarı, `ic` keçenin başladığı iç kenar. Gerçek afiş reklamı
/// sığan ekranlarda ray dışa, ekranın tepesine doğru genişletilir ve afiş
/// rayın içine sabit oturur. AdMob kuralları gereği gerçek reklam kaydırılmaz,
/// döndürülmez ve üstüne efekt çizilmez; yan raylardaki kayan yazı süstür.
({double dis, double ic}) masaUstRayi(Size boyut) {
  final afis = MasaDuzeni.afisBoyutu(boyut);
  if (afis == null || boyut.height <= 0) return (dis: .035, ic: .118);
  final icPx = max(
    boyut.height * .118,
    MasaDuzeni.afisUst + afis.height + 6,
  );
  return (dis: 1 / boyut.height, ic: icPx / boyut.height);
}

/// Masanın orta alanı: üstte soru şeridi, ortada harita, altta cevap
/// bırakma kutusu (doğru cevap taşlarının hemen üstünde). Harita üstünde
/// soru ya da kutu kalmaz. Masa çizimi, efektler ve iki oyun modu aynı
/// ölçüleri kullanır.
class MasaDuzeni {
  factory MasaDuzeni(Size boyut) {
    final g = boyut.width;
    final y = boyut.height;
    final compact = y < 430 || g < 740;
    final yan = compact ? max(112.0, g * .14) : max(150.0, g * .15);
    // Üst raya gerçek afiş reklamı yerleşiyorsa ray kalınlaşır; soru keçenin
    // başladığı yerin hemen altına iner.
    final soruUst = afisBoyutu(boyut) != null
        ? y * masaUstRayi(boyut).ic + (compact ? 3.0 : 6.0)
        : (compact ? 34.0 : 54.0);
    final soruYuk = compact ? 40.0 : 58.0;
    final altAlan = compact ? 92.0 : 132.0;
    final kutuYuk = compact ? 28.0 : 40.0;
    final kutuUst = y - altAlan - kutuYuk - (compact ? 2 : 6);
    final soru = Rect.fromLTRB(yan, soruUst, g - yan, soruUst + soruYuk);
    return MasaDuzeni._(
      compact: compact,
      soru: soru,
      harita: Rect.fromLTRB(
        yan - 20,
        soru.bottom + (compact ? 1 : 3),
        g - yan + 20,
        kutuUst - (compact ? 1 : 3),
      ),
      kutu: Rect.fromCenter(
        center: Offset(g / 2, kutuUst + kutuYuk / 2),
        width: compact ? 270 : 380,
        height: kutuYuk,
      ),
    );
  }

  /// Masa üst rayına yerleşecek gerçek AdMob afişinin boyutu (dp). Dar
  /// ekranlarda `null`: reklam yeri ayrılmaz, masa eski düzeniyle kalır.
  /// Geniş ekranlarda daha büyük standart boylar kullanılır (468×60, 728×90).
  static Size? afisBoyutu(Size boyut) {
    if (boyut.width < 760) return null;
    if (boyut.width >= 1200 && boyut.height >= 600) return const Size(728, 90);
    if (boyut.width >= 1050) return const Size(468, 60);
    return const Size(320, 50);
  }

  /// Afişin ekran tepesinden uzaklığı.
  static const double afisUst = 4;

  const MasaDuzeni._({
    required this.compact,
    required this.soru,
    required this.harita,
    required this.kutu,
  });

  final bool compact;
  final Rect soru;
  final Rect harita;
  final Rect kutu;

  /// Taşın bırakılabildiği alan: haritanın tamamı ve alttaki kutu. Küçük
  /// kutuya isabet ettirmek telefonda zor olduğundan harita da kabul eder.
  Rect get birakmaAlani => Rect.fromLTRB(
    min(harita.left, kutu.left),
    soru.bottom,
    max(harita.right, kutu.right),
    kutu.bottom,
  );
}

/// Bırakma alanı: sürüklenen taş alanın üstündeyken harita hafifçe parlar,
/// görünür kutu yine altta kendi yerinde durur.
class _BirakmaAlani extends StatelessWidget {
  const _BirakmaAlani({
    required this.duzen,
    required this.adaylarVar,
    required this.child,
  });

  final MasaDuzeni duzen;
  final bool adaylarVar;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final alan = duzen.birakmaAlani;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: AnimatedOpacity(
              opacity: adaylarVar ? 1 : 0,
              duration: const Duration(milliseconds: 160),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(color: const Color(0xccffc83d), width: 3),
                  gradient: const RadialGradient(
                    colors: [Color(0x33ffc83d), Color(0x08ffc83d)],
                  ),
                  boxShadow: const [
                    BoxShadow(color: Color(0x66ffc83d), blurRadius: 24),
                  ],
                ),
              ),
            ),
          ),
        ),
        Positioned.fromRect(
          rect: duzen.kutu.shift(-alan.topLeft),
          child: child,
        ),
      ],
    );
  }
}

/// Keçe üzerinde haritanın yerleşeceği kutu; masa çizimi ve coğrafi efektler
/// aynı kutuyu kullanır ki efekt gerçek konumun üstünde açılsın.
Rect masaHaritaKutusu(Size size) => MasaDuzeni(size).harita;

/// KPSS Genel Kültür dersleri. Karma, tüm derslerden dengeli bir deste kurar.
/// YDS Kelime KPSS dışıdır; Karma desteye katılmaz.
enum Ders { cografya, tarih, vatandaslik, guncel, yds, karma }

extension DersBilgisi on Ders {
  String get ad => switch (this) {
    Ders.cografya => 'Coğrafya',
    Ders.tarih => 'Tarih',
    Ders.vatandaslik => 'Vatandaşlık',
    Ders.guncel => 'Güncel Bilgiler',
    Ders.yds => 'YDS Kelime',
    Ders.karma => 'Karma',
  };

  IconData get simge => switch (this) {
    Ders.cografya => Icons.public_rounded,
    Ders.tarih => Icons.account_balance_rounded,
    Ders.vatandaslik => Icons.gavel_rounded,
    Ders.guncel => Icons.newspaper_rounded,
    Ders.yds => Icons.translate_rounded,
    Ders.karma => Icons.shuffle_rounded,
  };

  Color get renk => switch (this) {
    Ders.cografya => const Color(0xff22c55e),
    Ders.tarih => const Color(0xffff7a1a),
    Ders.vatandaslik => const Color(0xff2f80ff),
    Ders.guncel => const Color(0xffff3d8b),
    Ders.yds => const Color(0xff8b5cf6),
    Ders.karma => const Color(0xffffb800),
  };
}

Ders dersAdindan(String? ad) => Ders.values.firstWhere(
  (ders) => ders.name == ad,
  orElse: () => Ders.cografya,
);

final ValueNotifier<Ders> seciliDers = ValueNotifier<Ders>(Ders.cografya);

/// Lobide seçilen konu; null tüm konular demektir. Ders değişince sıfırlanır.
final ValueNotifier<String?> seciliKonu = ValueNotifier<String?>(null);

const sikSorulanKonu = 'Sık Sorulan Sorular';

/// Dersin konuları, havuzdaki sırasıyla. Sık Sorulan Sorular en başta durur.
List<String> dersKonulari(Ders ders) {
  final konular = <String>[];
  for (final kart in dersHavuzu(ders)) {
    if (kart.harita != null || konular.contains(kart.konu)) continue;
    konular.add(kart.konu);
  }
  if (konular.remove(sikSorulanKonu)) konular.insert(0, sikSorulanKonu);
  return konular;
}

/// Bir dersin tüm kartları. Karma bütün havuzları içerir.
List<GeoCard> dersHavuzu(Ders ders) => switch (ders) {
  Ders.cografya => cografyaSoruHavuzu,
  Ders.tarih => tarihSoruHavuzu,
  Ders.vatandaslik => vatandaslikSoruHavuzu,
  Ders.guncel => guncelSoruHavuzu,
  Ders.yds => ydsSoruHavuzu,
  Ders.karma => tumSoruHavuzu,
};

final List<GeoCard> tumSoruHavuzu = List<GeoCard>.unmodifiable([
  ...cografyaSoruHavuzu,
  ...tarihSoruHavuzu,
  ...vatandaslikSoruHavuzu,
  ...guncelSoruHavuzu,
]);

/// Oyuncunun kendine seçtiği ad, simge ve renk. Cihazda saklanır; çevrimiçi
/// masalarda da diğer oyunculara bu ad ve simge görünür.
class OyuncuProfili {
  const OyuncuProfili({this.ad = '', this.avatar = 0, this.renk = 0});

  final String ad;
  final int avatar;
  final int renk;

  String get gorunenAd => ad.trim().isEmpty ? 'Sen' : ad.trim();
  IconData get simge => profilAvatarlari[avatar % profilAvatarlari.length];
  Color get renkDegeri => profilRenkleri[renk % profilRenkleri.length];

  OyuncuProfili kopya({String? ad, int? avatar, int? renk}) => OyuncuProfili(
    ad: ad ?? this.ad,
    avatar: avatar ?? this.avatar,
    renk: renk ?? this.renk,
  );
}

const List<IconData> profilAvatarlari = [
  Icons.person_rounded,
  Icons.face_rounded,
  Icons.face_3_rounded,
  Icons.face_6_rounded,
  Icons.school_rounded,
  Icons.explore_rounded,
  Icons.auto_stories_rounded,
  Icons.emoji_events_rounded,
  Icons.rocket_launch_rounded,
  Icons.landscape_rounded,
  Icons.pets_rounded,
  Icons.star_rounded,
];

const List<Color> profilRenkleri = [
  Color(0xffffc857),
  Color(0xffe76f51),
  Color(0xff2a9d8f),
  Color(0xff8ab17d),
  Color(0xff6c8ead),
  Color(0xffb185c9),
  Color(0xffef8fa8),
  Color(0xfff4a261),
];

const int profilAdiAzamiUzunluk = 14;

final ValueNotifier<OyuncuProfili> profil = ValueNotifier<OyuncuProfili>(
  const OyuncuProfili(),
);

/// Profil ve son seçilen ders cihazda saklanır.
Future<void> ayarlariYukle() async {
  final kayit = await SharedPreferences.getInstance();
  profil.value = OyuncuProfili(
    ad: kayit.getString('profil_ad') ?? '',
    avatar: kayit.getInt('profil_avatar') ?? 0,
    renk: kayit.getInt('profil_renk') ?? 0,
  );
  _oyunAyarlariniOku(kayit);
  _dilAyariniOku(kayit);
  _jetonuOku(kayit);
  seciliDers.value = dersAdindan(kayit.getString('secili_ders'));
  final konu = kayit.getString('secili_konu');
  seciliKonu.value =
      konu != null && dersKonulari(seciliDers.value).contains(konu)
      ? konu
      : null;
}

Future<void> profiliKaydet(OyuncuProfili yeni) async {
  profil.value = yeni;
  final kayit = await SharedPreferences.getInstance();
  await kayit.setString('profil_ad', yeni.ad.trim());
  await kayit.setInt('profil_avatar', yeni.avatar);
  await kayit.setInt('profil_renk', yeni.renk);
}

Future<void> dersiSec(Ders ders) async {
  if (seciliDers.value != ders) seciliKonu.value = null;
  seciliDers.value = ders;
  final kayit = await SharedPreferences.getInstance();
  await kayit.setString('secili_ders', ders.name);
  await kayit.remove('secili_konu');
}

Future<void> konuyuSec(String? konu) async {
  seciliKonu.value = konu;
  final kayit = await SharedPreferences.getInstance();
  if (konu == null) {
    await kayit.remove('secili_konu');
  } else {
    await kayit.setString('secili_konu', konu);
  }
}

class MasaOyuncusu {
  MasaOyuncusu({
    required this.ad,
    required this.renk,
    required this.simge,
    this.basari = 0,
    this.jeton = 0,
    this.ben = false,
  });

  final String ad;
  final Color renk;
  final IconData simge;
  final int basari;

  /// Masada herkesin gördüğü jeton bakiyesi. [ben] ise canlı bakiye
  /// ([atlasJetonu]) gösterilir.
  int jeton;
  final bool ben;
  final List<GeoCard> el = [];
  final List<GeoCard> dogruKartlar = [];
  final List<GeoCard> islenenKartlar = [];
  int kapaliTasSayisi = okeyElTasSayisi;
  int puan = 0;
  bool acildi = false;
  bool acmaHazir = false;
}

enum OyunAsamasi { kaynakSec, cevapSec, eliAc, kartAt, rakipler, bitti }

List<GeoCard> yeniDeste(
  Random random, {
  SanalMasa? masa,
  Ders ders = Ders.cografya,
  String? konu,
}) {
  if (konu != null) return _konuDestesi(random, ders, konu);
  if (ders == Ders.karma) return _karmaDeste(random);
  final kartlar = List<GeoCard>.of(dersHavuzu(ders))..shuffle(random);
  // Her bölge masasında destenin çoğu o bölgeyle bağlantılı olur; ancak
  // KPSS'nin genel coğrafya soruları da elde kalmaya devam eder.
  if (masa != null && ders == Ders.cografya) {
    final bolgesel = kartlar.where((kart) {
      final metin = '${kart.cevap} ${kart.soru} ${kart.aciklama}'.toLowerCase();
      return masa.anahtarlar.any(metin.contains);
    }).toList()..shuffle(random);
    final digerleri = kartlar.where((kart) => !bolgesel.contains(kart)).toList()
      ..shuffle(random);
    final agirlikli = <GeoCard>[...bolgesel.take(74), ...digerleri];
    kartlar
      ..clear()
      ..addAll(agirlikli);
  }
  final kullanilanCevaplar = <String>{};
  final deste = <GeoCard>[];
  for (final kart in kartlar) {
    if (kullanilanCevaplar.add(kart.cevap)) {
      deste.add(kart);
    }
    if (deste.length == desteKartSayisi) {
      break;
    }
  }
  return deste;
}

/// Konu seçiliyse destede önce o konunun bütün kartları yer alır, kalan
/// yer aynı dersten doldurulur. Konu kartları ilk dağıtılan ellere eşit
/// yayılır ki her oyuncu çoğunlukla seçilen konudan soru alsın.
List<GeoCard> _konuDestesi(Random random, Ders ders, String konu) {
  final havuz = dersHavuzu(ders);
  final kartlar = [
    ...havuz.where((kart) => kart.konu == konu).toList()..shuffle(random),
    ...havuz.where((kart) => kart.konu != konu).toList()..shuffle(random),
  ];
  final kullanilanCevaplar = <String>{};
  final deste = <GeoCard>[];
  for (final kart in kartlar) {
    if (kullanilanCevaplar.add(kart.cevap)) deste.add(kart);
    if (deste.length == desteKartSayisi) break;
  }
  final ilkEller = deste.take(4 * okeyElTasSayisi).toList()..shuffle(random);
  return [...ilkEller, ...deste.skip(4 * okeyElTasSayisi)];
}

/// Karma destede dört ders sırayla eşit pay alır; aynı cevap iki kez gelmez.
List<GeoCard> _karmaDeste(Random random) {
  final kullanilanCevaplar = <String>{};
  final gruplar = <List<GeoCard>>[];
  for (final ders in const [
    Ders.cografya,
    Ders.tarih,
    Ders.vatandaslik,
    Ders.guncel,
  ]) {
    final grup = <GeoCard>[];
    for (final kart in List<GeoCard>.of(dersHavuzu(ders))..shuffle(random)) {
      if (kullanilanCevaplar.add(kart.cevap)) grup.add(kart);
    }
    gruplar.add(grup);
  }
  final deste = <GeoCard>[];
  for (var sira = 0; deste.length < desteKartSayisi; sira++) {
    var eklendi = false;
    for (final grup in gruplar) {
      if (sira < grup.length && deste.length < desteKartSayisi) {
        deste.add(grup[sira]);
        eklendi = true;
      }
    }
    if (!eklendi) break;
  }
  return deste..shuffle(random);
}

/// Cevaplanan ya da yanlış atılan taşın boşluğunu desteden anında doldurur.
/// Aynı yardımcı hem çevrimiçi kimlik listelerinde hem çevrimdışı kart
/// nesnelerinde kullanılır; böylece iki oyun modu aynı kurala bağlı kalır.
void eliOtomatikTamamla<T>(List<T> el, List<T> deste) {
  while (el.length < okeyElTasSayisi && deste.isNotEmpty) {
    el.add(deste.removeLast());
  }
}

class AtlasAnaEkrani extends StatelessWidget {
  const AtlasAnaEkrani({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            colors: [Color(0xffeef6f1), Color(0xfff8f0e2)],
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
          ),
        ),
        child: SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 24, 20, 32),
            children: [
              Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(30),
                  gradient: const LinearGradient(
                    colors: [Color(0xff123d4c), Color(0xff1d7169)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                ),
                child: const Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CircleAvatar(
                      radius: 25,
                      backgroundColor: Color(0xffffc857),
                      child: Icon(
                        Icons.map_rounded,
                        color: Color(0xff123d4c),
                        size: 30,
                      ),
                    ),
                    SizedBox(height: 20),
                    Text(
                      'Atlas Masası',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 30,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    SizedBox(height: 7),
                    Text(
                      'KPSS Coğrafyayı okey esintili dört kişilik kart masasında öğren.',
                      style: TextStyle(color: Color(0xffe0f2ec), height: 1.4),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 22),
              const Text(
                'Oyun düzeni',
                style: TextStyle(fontSize: 21, fontWeight: FontWeight.w900),
              ),
              const SizedBox(height: 10),
              const Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _Rozet(icon: Icons.style_rounded, text: '106 cevap kartı'),
                  _Rozet(icon: Icons.groups_rounded, text: '4 oyuncu'),
                  _Rozet(icon: Icons.timer_outlined, text: '20 saniye'),
                  _Rozet(icon: Icons.public_rounded, text: 'Sadece coğrafya'),
                ],
              ),
              const SizedBox(height: 18),
              const _Kural(
                no: '1',
                title: 'Soru otomatik gelir',
                text:
                    'Ortadaki soru; dağ, ova, plato, akarsu, maden, iklim veya numaralı harita bilgisini sorar.',
              ),
              const _Kural(
                no: '2',
                title: 'Kartını seç, birini kenara at',
                text:
                    'Deste veya kenar kartından al. Elindeki doğru cevap kartını ortaya koy; ardından bir kartı kenara bırak.',
              ),
              const _Kural(
                no: '3',
                title: '10 doğruya ulaş',
                text:
                    'İlk 10 doğru cevap kartını toplayan elini açar. Doğru cevap puanı, kalan süreyle yükselir.',
              ),
              const SizedBox(height: 20),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xff123d4c),
                  foregroundColor: Colors.white,
                  minimumSize: const Size.fromHeight(58),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(18),
                  ),
                ),
                onPressed: () {
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => masaTemasiyla(const AtlasMasasiEkrani()),
                    ),
                  );
                },
                icon: const Icon(Icons.play_arrow_rounded),
                label: const Text(
                  'Masaya otur',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
                ),
              ),
              const SizedBox(height: 14),
              Text(
                'Havuzda ' +
                    cografyaSoruHavuzu.length.toString() +
                    ' farklı coğrafya kartı var. Her yeni elde bunların 106 tanesi karışır.',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Color(0xff52636a), height: 1.4),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Rozet extends StatelessWidget {
  const _Rozet({required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xffd5e2dd)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 17, color: const Color(0xff1d7169)),
          const SizedBox(width: 6),
          Text(text, style: const TextStyle(fontWeight: FontWeight.w800)),
        ],
      ),
    );
  }
}

class _Kural extends StatelessWidget {
  const _Kural({required this.no, required this.title, required this.text});
  final String no;
  final String title;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xffd5e2dd)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 16,
            backgroundColor: const Color(0xffe0f1ec),
            foregroundColor: const Color(0xff1d7169),
            child: Text(
              no,
              style: const TextStyle(fontWeight: FontWeight.w900),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(fontWeight: FontWeight.w900),
                ),
                const SizedBox(height: 3),
                Text(text, style: const TextStyle(height: 1.35)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class AtlasMasasiEkrani extends StatefulWidget {
  const AtlasMasasiEkrani({super.key});

  @override
  State<AtlasMasasiEkrani> createState() => _AtlasMasasiEkraniState();
}

class _AtlasMasasiEkraniState extends State<AtlasMasasiEkrani> {
  final Random _random = Random();
  Timer? _timer;
  late List<MasaOyuncusu> _oyuncular;
  List<GeoCard> _deste = [];
  final List<GeoCard> _kenar = [];
  late GeoCard _soru;
  OyunAsamasi _asama = OyunAsamasi.kaynakSec;
  int _sure = turSuresi;
  int? _aktifRakip;
  String _mesaj = '';
  String? _yanlisKart;
  MasaOyuncusu? _kazanan;

  MasaOyuncusu get _sen => _oyuncular.first;
  List<MasaOyuncusu> get _rakipler => _oyuncular.skip(1).toList();

  @override
  void initState() {
    super.initState();
    unawaited(oyunMasasiTamEkranAc());
    _yeniEl();
    _sayaciBaslat();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _yeniEl() {
    _timer?.cancel();
    _oyuncular = [
      MasaOyuncusu(
        ad: 'Sen',
        renk: const Color(0xffffc857),
        simge: Icons.person_rounded,
      ),
      MasaOyuncusu(
        ad: 'Rota',
        renk: const Color(0xffe76f51),
        simge: Icons.explore_rounded,
        basari: 37,
      ),
      MasaOyuncusu(
        ad: 'Zirve',
        renk: const Color(0xff9ca7b8),
        simge: Icons.landscape_rounded,
        basari: 44,
      ),
      MasaOyuncusu(
        ad: 'Delta',
        renk: const Color(0xff68a5ad),
        simge: Icons.water_rounded,
        basari: 31,
      ),
    ];
    _deste = yeniDeste(_random)..shuffle(_random);
    _kenar.clear();
    for (final oyuncu in _oyuncular) {
      _eliTamamla(oyuncu);
    }
    _asama = OyunAsamasi.kaynakSec;
    _aktifRakip = null;
    _kazanan = null;
    _yanlisKart = null;
    _insanSorusuSec();
    _mesaj = 'Soru hazır. Deste veya kenardan bir cevap kartı al.';
  }

  GeoCard? _destedenAl() {
    if (_deste.isEmpty && _kenar.length > 1) {
      final ust = _kenar.removeLast();
      _deste.addAll(_kenar);
      _kenar
        ..clear()
        ..add(ust);
      _deste.shuffle(_random);
    }
    return _deste.isEmpty ? null : _deste.removeLast();
  }

  void _eliTamamla(MasaOyuncusu oyuncu) {
    while (oyuncu.el.length < 7) {
      final kart = _destedenAl();
      if (kart == null) return;
      oyuncu.el.add(kart);
    }
  }

  void _insanSorusuSec() {
    if (_sen.el.isEmpty) _eliTamamla(_sen);
    final yeniKartlar = _sen.el
        .where((kart) => !_sen.dogruKartlar.any((dogru) => dogru.id == kart.id))
        .toList();
    final secenekler = yeniKartlar.isEmpty ? _sen.el : yeniKartlar;
    _soru = secenekler[_random.nextInt(secenekler.length)];
  }

  void _sayaciBaslat() {
    _timer?.cancel();
    _sure = turSuresi;
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted ||
          _asama == OyunAsamasi.rakipler ||
          _asama == OyunAsamasi.bitti)
        return;
      if (_sure <= 1) {
        timer.cancel();
        setState(() {
          _sure = 0;
          _mesaj = 'Süre doldu. Bu turda puan kazanamadın.';
          _yanlisKart = null;
        });
        _sureBitti();
      } else {
        setState(() => _sure--);
      }
    });
  }

  void _sureBitti() {
    Future<void>.delayed(const Duration(milliseconds: 700), () async {
      if (!mounted || _asama == OyunAsamasi.bitti) return;
      if (_sen.el.length > 7)
        _kenar.add(_sen.el.removeAt(_random.nextInt(_sen.el.length)));
      await _rakipTurlari();
    });
  }

  void _kaynaktanAl(bool kenardan) {
    if (_asama != OyunAsamasi.kaynakSec) return;
    GeoCard? kart;
    if (kenardan && _kenar.isNotEmpty) {
      kart = _kenar.removeLast();
    } else if (!kenardan) {
      kart = _destedenAl();
    }
    if (kart == null) {
      setState(() => _mesaj = 'Bu kaynakta kart kalmadı.');
      return;
    }
    setState(() {
      _sen.el.add(kart!);
      _asama = OyunAsamasi.cevapSec;
      _mesaj = 'Doğru cevap kartını elinden seç.';
    });
  }

  void _cevapSec(GeoCard kart) {
    if (_asama != OyunAsamasi.cevapSec) return;
    if (kart.id != _soru.id) {
      setState(() {
        _yanlisKart = kart.id;
        _mesaj =
            'Bu kart soruyu karşılamıyor. Konu etiketini ve haritayı yeniden incele.';
      });
      return;
    }
    _timer?.cancel();
    final ekPuan = 100 + (_sure * 5);
    setState(() {
      _sen.el.remove(kart);
      _sen.dogruKartlar.add(kart);
      _sen.puan += ekPuan;
      _yanlisKart = null;
      _asama = OyunAsamasi.kartAt;
      _mesaj =
          'Doğru! +' +
          ekPuan.toString() +
          ' puan. ' +
          kart.aciklama +
          ' Şimdi bir kartı kenara at.';
    });
  }

  void _kartAt(GeoCard kart) {
    if (_asama != OyunAsamasi.kartAt) return;
    setState(() {
      _sen.el.remove(kart);
      _kenar.add(kart);
      _eliTamamla(_sen);
    });
    if (_sen.dogruKartlar.length >= hedefDogru) {
      _eliBitir(_sen);
    } else {
      _rakipTurlari();
    }
  }

  Future<void> _rakipTurlari() async {
    if (!mounted || _asama == OyunAsamasi.bitti) return;
    _timer?.cancel();
    setState(() {
      _asama = OyunAsamasi.rakipler;
      _aktifRakip = 1;
      _mesaj = 'Rakipler hamle yapıyor...';
    });
    for (var i = 1; i < _oyuncular.length; i++) {
      if (!mounted || _asama == OyunAsamasi.bitti) return;
      setState(() => _aktifRakip = i);
      await Future<void>.delayed(const Duration(milliseconds: 760));
      _rakipHamlesi(_oyuncular[i]);
      if (_kazanan != null) return;
    }
    if (!mounted) return;
    setState(() {
      _aktifRakip = null;
      _asama = OyunAsamasi.kaynakSec;
      _yanlisKart = null;
      _insanSorusuSec();
      _mesaj = 'Yeni soru hazır. Deste veya kenardan bir kart al.';
    });
    _sayaciBaslat();
  }

  void _rakipHamlesi(MasaOyuncusu rakip) {
    if (rakip.el.isEmpty) _eliTamamla(rakip);
    final kenardanAlir = _kenar.isNotEmpty && _random.nextInt(100) < 28;
    final alinan = kenardanAlir ? _kenar.removeLast() : _destedenAl();
    if (alinan != null) rakip.el.add(alinan);
    final hedef = rakip.el[_random.nextInt(rakip.el.length)];
    _soru = hedef;
    final bilir = _random.nextInt(100) < rakip.basari;
    if (bilir) {
      rakip.el.remove(hedef);
      rakip.dogruKartlar.add(hedef);
      rakip.puan += 100 + (_random.nextInt(13) * 5);
      _mesaj = rakip.ad + ', “' + hedef.cevap + '” kartını doğru tuttu.';
    } else {
      _mesaj = rakip.ad + ' soruyu pas geçti ve elini düzenledi.';
    }
    if (rakip.el.isNotEmpty)
      _kenar.add(rakip.el.removeAt(_random.nextInt(rakip.el.length)));
    _eliTamamla(rakip);
    if (rakip.dogruKartlar.length >= hedefDogru) {
      _eliBitir(rakip);
    } else {
      setState(() {});
    }
  }

  void _eliBitir(MasaOyuncusu kazanan) {
    _timer?.cancel();
    setState(() {
      _kazanan = kazanan;
      _aktifRakip = null;
      _asama = OyunAsamasi.bitti;
      _mesaj = kazanan.ad + ' 10 doğru karta ulaştı ve elini açtı.';
    });
  }

  void _yenidenBaslat() {
    setState(_yeniEl);
    _sayaciBaslat();
  }

  @override
  Widget build(BuildContext context) {
    if (_asama == OyunAsamasi.bitti && _kazanan != null) {
      return _SonucSayfasi(
        oyuncular: _oyuncular,
        kazanan: _kazanan!,
        tekrar: _yenidenBaslat,
        cikis: () => Navigator.of(context).pop(),
      );
    }
    final oran = _sure / turSuresi;
    return Scaffold(
      backgroundColor: const Color(0xff103e3e),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 5),
              child: Row(
                children: [
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(
                      Icons.arrow_back_rounded,
                      color: Colors.white,
                    ),
                  ),
                  Expanded(
                    child: Text(
                      'Atlas Masası',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 21,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                  _Puan(puan: _sen.puan, dogru: _sen.dogruKartlar.length),
                ],
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(14, 6, 14, 24),
                child: Column(
                  children: [
                    Row(
                      children: List.generate(_rakipler.length, (index) {
                        return Expanded(
                          child: Padding(
                            padding: EdgeInsets.only(right: index == 2 ? 0 : 7),
                            child: _Rakip(
                              oyuncu: _rakipler[index],
                              aktif: _aktifRakip == index + 1,
                            ),
                          ),
                        );
                      }),
                    ),
                    const SizedBox(height: 12),
                    _SoruKart(soru: _soru),
                    const SizedBox(height: 10),
                    _Masa(
                      deste: _deste.length,
                      kenar: _kenar.isEmpty ? null : _kenar.last,
                      desteAktif: _asama == OyunAsamasi.kaynakSec,
                      kenarAktif:
                          _asama == OyunAsamasi.kaynakSec && _kenar.isNotEmpty,
                      onDeste: () => _kaynaktanAl(false),
                      onKenar: () => _kaynaktanAl(true),
                    ),
                    const SizedBox(height: 10),
                    _SureMesaj(
                      sure: _sure,
                      oran: oran,
                      rakipler: _asama == OyunAsamasi.rakipler,
                      mesaj: _mesaj,
                    ),
                    const SizedBox(height: 16),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        _asama == OyunAsamasi.kaynakSec
                            ? 'Önce kart kaynağını seç'
                            : _asama == OyunAsamasi.cevapSec
                            ? 'Doğru cevap kartını tut'
                            : _asama == OyunAsamasi.kartAt
                            ? 'Bir kartı kenara at'
                            : 'Elindeki cevap kartları',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 17,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    _ElKartlari(
                      kartlar: _sen.el,
                      asama: _asama,
                      yanlisId: _yanlisKart,
                      onKart: (kart) {
                        if (_asama == OyunAsamasi.cevapSec) _cevapSec(kart);
                        if (_asama == OyunAsamasi.kartAt) _kartAt(kart);
                      },
                    ),
                    const SizedBox(height: 15),
                    _DogruSayaci(kartlar: _sen.dogruKartlar),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Puan extends StatelessWidget {
  const _Puan({required this.puan, required this.dogru});
  final int puan;
  final int dogru;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: const Color(0xffffc857),
        borderRadius: BorderRadius.circular(15),
      ),
      child: Column(
        children: [
          Text(
            puan.toString() + ' P',
            style: const TextStyle(fontWeight: FontWeight.w900),
          ),
          Text(
            dogru.toString() + ' / 10 doğru',
            style: const TextStyle(fontSize: 11),
          ),
        ],
      ),
    );
  }
}

class _Rakip extends StatelessWidget {
  const _Rakip({required this.oyuncu, required this.aktif});
  final MasaOyuncusu oyuncu;
  final bool aktif;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: aktif ? const Color(0xfffff0c2) : const Color(0xff1c5755),
        borderRadius: BorderRadius.circular(15),
        border: Border.all(
          color: aktif ? const Color(0xffffc857) : const Color(0xff5b9088),
          width: aktif ? 2 : 1,
        ),
      ),
      child: Column(
        children: [
          Icon(
            oyuncu.simge,
            color: aktif ? const Color(0xff123d4c) : Colors.white,
            size: 21,
          ),
          const SizedBox(height: 3),
          Text(
            oyuncu.ad,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: aktif ? const Color(0xff123d4c) : Colors.white,
              fontWeight: FontWeight.w900,
            ),
          ),
          Text(
            oyuncu.dogruKartlar.length.toString() +
                '/10 • ' +
                oyuncu.el.length.toString() +
                ' kart',
            style: TextStyle(
              color: aktif ? const Color(0xff425c5c) : const Color(0xffc9e2dd),
              fontSize: 10,
            ),
          ),
        ],
      ),
    );
  }
}

class _SoruKart extends StatelessWidget {
  const _SoruKart({required this.soru});
  final GeoCard soru;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xfffcfaf4),
        borderRadius: BorderRadius.circular(23),
        border: Border.all(color: const Color(0xffffc857), width: 2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                decoration: BoxDecoration(
                  color: const Color(0xffe0f1ec),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  soru.konu,
                  style: const TextStyle(
                    color: Color(0xff155d58),
                    fontSize: 12,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
              const Spacer(),
              const Icon(Icons.auto_awesome_rounded, color: Color(0xffffa600)),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            soru.soru,
            style: const TextStyle(
              fontSize: 17,
              height: 1.34,
              fontWeight: FontWeight.w800,
            ),
          ),
          if (soru.harita != null) ...[
            const SizedBox(height: 12),
            SizedBox(
              height: 112,
              width: double.infinity,
              child: CustomPaint(painter: _TurkiyeCizici(soru.harita!)),
            ),
          ],
        ],
      ),
    );
  }
}

class _TurkiyeCizici extends CustomPainter {
  const _TurkiyeCizici(this.nokta);
  final MapPin nokta;

  @override
  void paint(Canvas canvas, Size size) {
    final harita = TurkiyeHaritasi.yuklu;
    if (harita == null) return;
    final alan = harita.yerlesim((Offset.zero & size).deflate(4));
    harita.ciz(canvas, alan, dolguOpakligi: .9, golgeli: false);
    final konum = harita.konum(alan, nokta.boylam, nokta.enlem);
    final isaretYaricapi = (min(size.width, size.height) * .17)
        .clamp(8.0, 18.0)
        .toDouble();
    canvas.drawCircle(
      konum,
      isaretYaricapi,
      Paint()..color = const Color(0xffd1495b),
    );
    final yazi = TextPainter(
      text: TextSpan(
        text: nokta.isaret,
        style: TextStyle(
          color: Colors.white,
          fontSize: (isaretYaricapi * .9).clamp(9.0, 16.0).toDouble(),
          fontWeight: FontWeight.w900,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    yazi.paint(canvas, konum - Offset(yazi.width / 2, yazi.height / 2));
  }

  @override
  bool shouldRepaint(_TurkiyeCizici oldDelegate) => oldDelegate.nokta != nokta;
}

class _Masa extends StatelessWidget {
  const _Masa({
    required this.deste,
    required this.kenar,
    required this.desteAktif,
    required this.kenarAktif,
    required this.onDeste,
    required this.onKenar,
  });
  final int deste;
  final GeoCard? kenar;
  final bool desteAktif;
  final bool kenarAktif;
  final VoidCallback onDeste;
  final VoidCallback onKenar;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: _MasaKart(
            baslik: 'DESTE',
            bilgi: deste.toString() + ' kart',
            icon: Icons.style_rounded,
            renk: const Color(0xff245e66),
            aktif: desteAktif,
            onTap: onDeste,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _MasaKart(
            baslik: 'KENAR',
            bilgi: kenar?.cevap ?? 'Kart yok',
            icon: Icons.reply_rounded,
            renk: const Color(0xff9d6037),
            aktif: kenarAktif,
            onTap: onKenar,
          ),
        ),
      ],
    );
  }
}

class _MasaKart extends StatelessWidget {
  const _MasaKart({
    required this.baslik,
    required this.bilgi,
    required this.icon,
    required this.renk,
    required this.aktif,
    required this.onTap,
  });
  final String baslik;
  final String bilgi;
  final IconData icon;
  final Color renk;
  final bool aktif;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: aktif ? renk : renk.withValues(alpha: .7),
      borderRadius: BorderRadius.circular(17),
      child: InkWell(
        borderRadius: BorderRadius.circular(17),
        onTap: aktif ? onTap : null,
        child: Container(
          height: 76,
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Icon(icon, color: Colors.white),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      baslik,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      bilgi,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, height: 1.1),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SureMesaj extends StatelessWidget {
  const _SureMesaj({
    required this.sure,
    required this.oran,
    required this.rakipler,
    required this.mesaj,
  });
  final int sure;
  final double oran;
  final bool rakipler;
  final String mesaj;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0xfff8f4e9),
            borderRadius: BorderRadius.circular(17),
          ),
          child: Column(
            children: [
              Row(
                children: [
                  const Icon(Icons.timer_outlined, size: 18),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      rakipler ? 'Rakiplerin sırası' : 'Senin süren',
                      style: const TextStyle(fontWeight: FontWeight.w900),
                    ),
                  ),
                  Text(
                    rakipler ? '—' : sure.toString() + ' sn',
                    style: const TextStyle(fontWeight: FontWeight.w900),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              LinearProgressIndicator(
                value: rakipler ? 1 : oran,
                minHeight: 7,
                borderRadius: BorderRadius.circular(99),
                color: sure <= 5
                    ? const Color(0xffd1495b)
                    : const Color(0xff1d7169),
                backgroundColor: const Color(0xffdfe6df),
              ),
            ],
          ),
        ),
        const SizedBox(height: 9),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: rakipler ? const Color(0xffdbeaf1) : const Color(0xfffff1c7),
            borderRadius: BorderRadius.circular(15),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                rakipler ? Icons.groups_rounded : Icons.lightbulb_rounded,
                color: const Color(0xff274c50),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  mesaj,
                  style: const TextStyle(
                    height: 1.35,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ElKartlari extends StatelessWidget {
  const _ElKartlari({
    required this.kartlar,
    required this.asama,
    required this.yanlisId,
    required this.onKart,
  });
  final List<GeoCard> kartlar;
  final OyunAsamasi asama;
  final String? yanlisId;
  final ValueChanged<GeoCard> onKart;

  @override
  Widget build(BuildContext context) {
    final dokunulabilir =
        asama == OyunAsamasi.cevapSec || asama == OyunAsamasi.kartAt;
    return LayoutBuilder(
      builder: (context, constraints) {
        final genislik = (constraints.maxWidth - 8) / 2;
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final kart in kartlar)
              SizedBox(
                width: genislik,
                child: _ElKarti(
                  kart: kart,
                  aktif: dokunulabilir,
                  atiliyor: asama == OyunAsamasi.kartAt,
                  yanlis: yanlisId == kart.id,
                  onTap: () => onKart(kart),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _ElKarti extends StatelessWidget {
  const _ElKarti({
    required this.kart,
    required this.aktif,
    required this.atiliyor,
    required this.yanlis,
    required this.onTap,
  });
  final GeoCard kart;
  final bool aktif;
  final bool atiliyor;
  final bool yanlis;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cizgi = yanlis
        ? const Color(0xffd1495b)
        : atiliyor
        ? const Color(0xffef9b53)
        : const Color(0xffb9d5cf);
    return Material(
      color: aktif ? const Color(0xfffdfcf8) : const Color(0xffe5ece8),
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: aktif ? onTap : null,
        child: Container(
          height: 107,
          padding: const EdgeInsets.all(11),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: cizgi, width: yanlis || atiliyor ? 2 : 1),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                kart.konu.toUpperCase(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Color(0xff5e7772),
                  fontSize: 10,
                  fontWeight: FontWeight.w900,
                ),
              ),
              const Spacer(),
              Text(
                kart.cevap,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 15,
                  height: 1.15,
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(height: 4),
              Icon(
                atiliyor
                    ? Icons.north_east_rounded
                    : Icons.pan_tool_alt_rounded,
                size: 16,
                color: cizgi,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DogruSayaci extends StatelessWidget {
  const _DogruSayaci({required this.kartlar});
  final List<GeoCard> kartlar;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xff194c4b),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xff5fa39b)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Ortaya açılan doğru kartlar • ' +
                kartlar.length.toString() +
                ' / 10',
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w900,
            ),
          ),
          const SizedBox(height: 9),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: List.generate(hedefDogru, (i) {
              final acik = i < kartlar.length;
              return Container(
                width: 24,
                height: 31,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: acik
                      ? const Color(0xffffc857)
                      : const Color(0xff2f6966),
                  borderRadius: BorderRadius.circular(5),
                ),
                child: acik
                    ? const Icon(
                        Icons.check_rounded,
                        size: 16,
                        color: Color(0xff123d4c),
                      )
                    : null,
              );
            }),
          ),
        ],
      ),
    );
  }
}

class _SonucSayfasi extends StatelessWidget {
  const _SonucSayfasi({
    required this.oyuncular,
    required this.kazanan,
    required this.tekrar,
    required this.cikis,
  });
  final List<MasaOyuncusu> oyuncular;
  final MasaOyuncusu kazanan;
  final VoidCallback tekrar;
  final VoidCallback cikis;

  @override
  Widget build(BuildContext context) {
    final sirali = List<MasaOyuncusu>.of(oyuncular)
      ..sort((a, b) {
        final fark = b.dogruKartlar.length.compareTo(a.dogruKartlar.length);
        return fark == 0 ? b.puan.compareTo(a.puan) : fark;
      });
    final senKazandin = kazanan == oyuncular.first;
    return Scaffold(
      backgroundColor: const Color(0xff103e3e),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            const SizedBox(height: 16),
            Icon(
              senKazandin ? Icons.emoji_events_rounded : Icons.school_rounded,
              color: const Color(0xffffc857),
              size: 66,
            ),
            const SizedBox(height: 12),
            Text(
              senKazandin ? 'Harika, elini açtın!' : kazanan.ad + ' elini açtı',
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 27,
                fontWeight: FontWeight.w900,
              ),
            ),
            const SizedBox(height: 7),
            Text(
              kazanan.ad + ' 10 doğru coğrafya kartına ulaştı.',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Color(0xffcde3df)),
            ),
            const SizedBox(height: 24),
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: const Color(0xfff9f5eb),
                borderRadius: BorderRadius.circular(24),
              ),
              child: Column(
                children: [
                  const Text(
                    'Masa skoru',
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900),
                  ),
                  const SizedBox(height: 10),
                  for (var i = 0; i < sirali.length; i++)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: CircleAvatar(
                        backgroundColor: sirali[i].renk,
                        child: Text(
                          (i + 1).toString(),
                          style: const TextStyle(fontWeight: FontWeight.w900),
                        ),
                      ),
                      title: Text(
                        sirali[i].ad,
                        style: const TextStyle(fontWeight: FontWeight.w900),
                      ),
                      subtitle: Text(
                        sirali[i].dogruKartlar.length.toString() +
                            ' doğru kart',
                      ),
                      trailing: Text(
                        sirali[i].puan.toString() + ' P',
                        style: const TextStyle(fontWeight: FontWeight.w900),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            if (oyuncular.first.dogruKartlar.isNotEmpty)
              Container(
                padding: const EdgeInsets.all(15),
                decoration: BoxDecoration(
                  color: const Color(0xffe0f1ec),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  'Senin doğru kartların: ' +
                      oyuncular.first.dogruKartlar
                          .map((kart) => kart.cevap)
                          .join(' • '),
                  style: const TextStyle(height: 1.35),
                ),
              ),
            const SizedBox(height: 22),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xffffc857),
                foregroundColor: const Color(0xff123d4c),
                minimumSize: const Size.fromHeight(56),
              ),
              onPressed: tekrar,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text(
                'Yeni el başlat',
                style: TextStyle(fontWeight: FontWeight.w900),
              ),
            ),
            TextButton(
              onPressed: cikis,
              child: const Text(
                'Ana menüye dön',
                style: TextStyle(color: Color(0xffd4e9e5)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class SanalMasa {
  const SanalMasa({
    required this.ad,
    required this.seviye,
    required this.odak,
    required this.anahtarlar,
    required this.giris,
    required this.odul,
    required this.durum,
    required this.doluluk,
    required this.renk,
  });

  final String ad;
  final String seviye;
  final String odak;
  final List<String> anahtarlar;
  final int giris;
  final int odul;
  final String durum;
  final String doluluk;
  final Color renk;
}

/// Çevrimiçi odaların ortak masası. Bölgeye bağlı değildir; oda kaydında
/// regionIndex -1 olarak tutulur.
const SanalMasa cevrimiciMasa = SanalMasa(
  ad: 'Çevrimiçi Masa',
  seviye: 'Tüm Türkiye',
  odak: 'Türkiye',
  anahtarlar: [],
  giris: 50,
  odul: 200,
  durum: 'Açık',
  doluluk: '',
  renk: Color(0xff0d6d77),
);

/// Oda kurarken seçilebilen giriş ücretleri (Atlas Jetonu).
const List<int> odaUcretleri = [50, 500, 1000, 5000, 25000, 50000];

/// Seçilen ücretle çevrimiçi masa. Kazanan dört oyuncunun girişini alır.
SanalMasa ucretliMasa(int ucret) => SanalMasa(
  ad: cevrimiciMasa.ad,
  seviye: cevrimiciMasa.seviye,
  odak: cevrimiciMasa.odak,
  anahtarlar: cevrimiciMasa.anahtarlar,
  giris: ucret,
  odul: ucret * 4,
  durum: cevrimiciMasa.durum,
  doluluk: cevrimiciMasa.doluluk,
  renk: cevrimiciMasa.renk,
);

/// 25000 -> "25.000"
String binlikAyir(int sayi) => sayi.toString().replaceAllMapped(
  RegExp(r'\B(?=(\d{3})+(?!\d))'),
  (_) => '.',
);

/// Oda kaydındaki masayı bulur; eski bölge odaları da açılabilir.
SanalMasa? odaMasasi(Map<String, dynamic> oda) {
  final indeks = (oda['regionIndex'] as num?)?.toInt() ?? -1;
  final ucret = (oda['entryFee'] as num?)?.toInt();
  if (indeks == -1) {
    return ucret == null ? cevrimiciMasa : ucretliMasa(ucret);
  }
  if (indeks < 0 || indeks >= sanalMasalar.length) return null;
  return sanalMasalar[indeks];
}

const List<SanalMasa> sanalMasalar = [
  SanalMasa(
    ad: 'Ege Masası',
    seviye: 'Kıyı ve horst-graben',
    odak: 'Ege',
    anahtarlar: [
      'ege',
      'gediz',
      'menderes',
      'izmir',
      'aydın',
      'manisa',
      'muğla',
      'horst',
      'graben',
      'zeytin',
      'incir',
    ],
    giris: 50,
    odul: 200,
    durum: 'Açık',
    doluluk: '2/4',
    renk: Color(0xff4f8f6d),
  ),
  SanalMasa(
    ad: 'Akdeniz Masası',
    seviye: 'Karst ve Toroslar',
    odak: 'Akdeniz',
    anahtarlar: [
      'akdeniz',
      'toros',
      'antalya',
      'mersin',
      'adana',
      'hatay',
      'çukurova',
      'karst',
      'traverten',
      'narenciye',
      'seracılık',
    ],
    giris: 100,
    odul: 400,
    durum: 'Doluyor',
    doluluk: '3/4',
    renk: Color(0xff3e8c9e),
  ),
  SanalMasa(
    ad: 'Karadeniz Masası',
    seviye: 'Dağlar ve akarsular',
    odak: 'Karadeniz',
    anahtarlar: [
      'karadeniz',
      'bafra',
      'çarşamba',
      'kaşkar',
      'çoruh',
      'yeşilırmak',
      'kızılırmak',
      'heyelan',
      'çay',
      'fındık',
      'samsun',
      'artvin',
    ],
    giris: 250,
    odul: 1000,
    durum: 'Açık',
    doluluk: '1/4',
    renk: Color(0xff7967b2),
  ),
  SanalMasa(
    ad: 'Marmara Masası',
    seviye: 'Nüfus ve ulaşım',
    odak: 'Marmara',
    anahtarlar: [
      'marmara',
      'trakya',
      'boğaz',
      'istanbul',
      'bursa',
      'sapanca',
      'ergene',
      'sanayi',
      'ulaşım',
      'nüfus',
    ],
    giris: 500,
    odul: 2000,
    durum: 'Hazır',
    doluluk: '4/4',
    renk: Color(0xffca7656),
  ),
  SanalMasa(
    ad: 'İç Anadolu Masası',
    seviye: 'Ova ve platolar',
    odak: 'İç Anadolu',
    anahtarlar: [
      'iç anadolu',
      'konya',
      'tuz gölü',
      'haymana',
      'cihanbeyli',
      'obruk',
      'bozkır',
      'kapadokya',
      'ercıyes',
      'tahıl',
    ],
    giris: 1000,
    odul: 4000,
    durum: 'Açık',
    doluluk: '2/4',
    renk: Color(0xffb78b32),
  ),
  SanalMasa(
    ad: 'Doğu Anadolu Masası',
    seviye: 'Yüksek dağlar',
    odak: 'Doğu Anadolu',
    anahtarlar: [
      'doğu anadolu',
      'ağrı',
      'van',
      'erzurum',
      'kars',
      'ığdır',
      'muş',
      'araz',
      'süphan',
      'nemrut',
      'büyükbaş',
    ],
    giris: 2500,
    odul: 10000,
    durum: 'Açık',
    doluluk: '—',
    renk: Color(0xff485564),
  ),
  SanalMasa(
    ad: 'Güneydoğu Masası',
    seviye: 'GAP ve platolar',
    odak: 'Güneydoğu Anadolu',
    anahtarlar: [
      'güneydoğu',
      'fırat',
      'dicle',
      'gap',
      'harran',
      'gaziantep',
      'şanlıurfa',
      'diyarbakır',
      'pistachio',
      'fıstık',
      'sulama',
    ],
    giris: 5000,
    odul: 20000,
    durum: 'Kilitli',
    doluluk: '—',
    renk: Color(0xff7b4d34),
  ),
];

class OkeyOyunuKabugu extends StatefulWidget {
  const OkeyOyunuKabugu({super.key});

  @override
  State<OkeyOyunuKabugu> createState() => _OkeyOyunuKabuguState();
}

class _OkeyOyunuKabuguState extends State<OkeyOyunuKabugu> {
  final ValueNotifier<int> _jeton = atlasJetonu;
  final ValueNotifier<bool> _bilgisayarla = ValueNotifier<bool>(false);
  var _onlineBaglaniyor = false;

  Future<bool> _onlineBaglan() async {
    if (_onlineBaglaniyor) return firebaseHazir;
    if (mounted) setState(() => _onlineBaglaniyor = true);
    try {
      await OnlineMasaServisi.baslat().timeout(const Duration(seconds: 12));
      firebaseHazir = OnlineMasaServisi.oturumAcik;
      firebaseBaslatmaSorunu = null;
    } catch (error) {
      firebaseHazir = false;
      firebaseBaslatmaSorunu = error.toString();
    } finally {
      if (mounted) setState(() => _onlineBaglaniyor = false);
    }
    return firebaseHazir;
  }

  @override
  void dispose() {
    _bilgisayarla.dispose();
    super.dispose();
  }

  Future<void> _masayaGir(
    BuildContext context,
    SanalMasa masa,
    bool bilgisayarla,
  ) async {
    if (masa.durum == 'Kilitli' || _jeton.value < masa.giris) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('Bu masa için yeterli Atlas Jetonun yok.'),
          action: kIsWeb
              ? null
              : SnackBarAction(
                  label: ceviri('REKLAM İZLE +$reklamJetonOdulu'),
                  onPressed: () => reklamlaJetonKazan(context, _jeton),
                ),
        ),
      );
      return;
    }
    if (!bilgisayarla) {
      if (!await _onlineBaglan()) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Çevrimiçi bağlantı kurulamadı. İnternetini kontrol edip tekrar dene.',
            ),
          ),
        );
        return;
      }
      try {
        final odaId = await OnlineMasaServisi.masayaKatil(masa);
        if (!mounted) return;
        _jeton.value -= masa.giris;
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => masaTemasiyla(
              OnlineBeklemeEkrani(masa: masa, odaId: odaId, jeton: _jeton),
            ),
          ),
        );
        unawaited(gecisReklamiGoster());
      } catch (error) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Çevrimiçi masaya girilemedi: $error')),
        );
      }
      return;
    }
    // Masaya oturmadan önce (doğal geçiş anı) geçiş reklamı; en az 30 sn
    // aralık kuralı reklam_io.dart içinde korunur.
    await gecisReklamiGoster();
    if (!mounted || !context.mounted) return;
    _jeton.value -= masa.giris;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            masaTemasiyla(OkeyMasasiEkrani(masa: masa, jeton: _jeton)),
      ),
    );
    unawaited(gecisReklamiGoster());
  }

  Future<void> _odaOlustur(
    BuildContext context,
    SanalMasa masa,
    String odaAdi,
    bool ozel,
  ) async {
    if (_jeton.value < masa.giris) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Bu masa için yeterli Atlas Jetonun yok.'),
        ),
      );
      return;
    }
    if (!await _onlineBaglan()) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Çevrimiçi bağlantı kurulamadı.')),
      );
      return;
    }
    try {
      final odaId = await OnlineMasaServisi.odaOlustur(
        masa,
        odaAdi: odaAdi,
        ozel: ozel,
      );
      if (!mounted) return;
      _jeton.value -= masa.giris;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => masaTemasiyla(
            OnlineBeklemeEkrani(masa: masa, odaId: odaId, jeton: _jeton),
          ),
        ),
      );
      unawaited(gecisReklamiGoster());
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Oda oluşturulamadı: $error')));
    }
  }

  Future<void> _odayaKatil(
    BuildContext context,
    String odaId,
    SanalMasa masa,
    String? kod,
  ) async {
    if (_jeton.value < masa.giris) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Bu masa için yeterli Atlas Jetonun yok.'),
        ),
      );
      return;
    }
    if (!await _onlineBaglan()) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Çevrimiçi bağlantı kurulamadı.')),
      );
      return;
    }
    try {
      await OnlineMasaServisi.odayaKatil(odaId, odaKodu: kod);
      if (!mounted) return;
      _jeton.value -= masa.giris;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => masaTemasiyla(
            OnlineBeklemeEkrani(masa: masa, odaId: odaId, jeton: _jeton),
          ),
        ),
      );
      unawaited(gecisReklamiGoster());
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Odaya katılınamadı: $error')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return OkeyLobiEkrani(
      jeton: _jeton,
      masayaGir: _masayaGir,
      odaOlustur: _odaOlustur,
      odayaKatil: _odayaKatil,
      bilgisayarla: _bilgisayarla,
      online: firebaseHazir,
      onlineSorun: firebaseBaslatmaSorunu,
      onOnlineYenile: () async {
        await _onlineBaglan();
        if (firebaseHazir) _bilgisayarla.value = false;
      },
    );
  }
}

class OkeyLobiEkrani extends StatelessWidget {
  const OkeyLobiEkrani({
    super.key,
    required this.jeton,
    required this.masayaGir,
    required this.odaOlustur,
    required this.odayaKatil,
    required this.bilgisayarla,
    required this.online,
    required this.onOnlineYenile,
    this.onlineSorun,
  });

  final ValueNotifier<int> jeton;
  final Future<void> Function(
    BuildContext context,
    SanalMasa masa,
    bool bilgisayarla,
  )
  masayaGir;
  final Future<void> Function(
    BuildContext context,
    SanalMasa masa,
    String odaAdi,
    bool ozel,
  )
  odaOlustur;
  final Future<void> Function(
    BuildContext context,
    String odaId,
    SanalMasa masa,
    String? odaKodu,
  )
  odayaKatil;
  final ValueNotifier<bool> bilgisayarla;
  final bool online;
  final Future<void> Function() onOnlineYenile;
  final String? onlineSorun;

  @override
  Widget build(BuildContext context) {
    final r = Renkler.of(context);
    return Scaffold(
      backgroundColor: r.zemin,
      bottomNavigationBar: const SafeArea(
        top: false,
        child: Center(heightFactor: 1, child: ReklamAfisi()),
      ),
      body: YarismaZemini(
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 12, 22, 0),
            child: ListView(
              padding: const EdgeInsets.only(bottom: 16),
              children: [
                Row(
                  children: [
                    const AtlasLogo(boyut: 54),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Atlas Masası',
                            style: TextStyle(
                              color: r.yazi,
                              fontSize: 25,
                              fontWeight: FontWeight.w900,
                              letterSpacing: .5,
                              shadows: const [
                                Shadow(
                                  color: Color(0x88000000),
                                  offset: Offset(0, 2),
                                  blurRadius: 4,
                                ),
                              ],
                            ),
                          ),
                          Text(
                            online
                                ? 'Çevrimiçi Kahve Okey Salonu • Canlı masalar'
                                : 'Yerel Kahve Okey Salonu • Bağlantı bekleniyor',
                            style: TextStyle(color: r.ikincil),
                          ),
                        ],
                      ),
                    ),
                    const _AyarlarDugmesi(),
                    const SizedBox(width: 8),
                    const _ProfilDugmesi(),
                    const SizedBox(width: 8),
                    if (!kIsWeb) ...[
                      _ReklamIzleDugmesi(jeton: jeton),
                      const SizedBox(width: 8),
                    ],
                    ValueListenableBuilder<int>(
                      valueListenable: jeton,
                      builder: (context, deger, _) {
                        return _JetonKutusu(jeton: deger);
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                ValueListenableBuilder<bool>(
                  valueListenable: bilgisayarla,
                  builder: (context, yerel, _) => Row(
                    children: [
                      Expanded(
                        child: ParlakDugme(
                          renk: const Color(0xffff8a1f),
                          simge: Icons.public_rounded,
                          yazi: 'ÇEVRİMİÇİ OYNA',
                          secili: !yerel,
                          onTap: () async {
                            SesEfektleri.cal(Ses.dokunma);
                            // Yerel moddan çıkış bağlantı hatasına bağlı kalmaz.
                            // Bağlantı yeniden kurulurken lobi çevrimiçi sekmede
                            // kalır ve kullanıcı aynı düğmeyle tekrar deneyebilir.
                            bilgisayarla.value = false;
                            if (!online) await onOnlineYenile();
                          },
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: ParlakDugme(
                          renk: const Color(0xff22c55e),
                          simge: Icons.smart_toy_rounded,
                          yazi: 'BİLGİSAYARLA OYNA',
                          secili: yerel,
                          onTap: () {
                            SesEfektleri.cal(Ses.dokunma);
                            bilgisayarla.value = true;
                          },
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                const _DersSecici(),
                const SizedBox(height: 8),
                ValueListenableBuilder<bool>(
                  valueListenable: bilgisayarla,
                  builder: (context, yerel, _) => Row(
                    children: [
                      Expanded(
                        child: Text(
                          !yerel ? 'Açık odalar' : 'Bölge masasını seç',
                          style: TextStyle(
                            color: r.yazi,
                            fontSize: 20,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                      Text(
                        !yerel
                            ? 'Canlı eşleştirme • Gerçek para yok'
                            : 'Sanal jeton • Gerçek para yok',
                        style: TextStyle(color: r.ikincil, fontSize: 12),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                KeyedSubtree(
                  child: ValueListenableBuilder<bool>(
                    valueListenable: bilgisayarla,
                    builder: (context, yerel, _) {
                      if (!yerel && online) {
                        // Odalar yatay kayar; yükseklik sabit, sayfa dikey kayar.
                        return SizedBox(
                          height: 250,
                          child: _OnlineOdalarBolumu(
                            jeton: jeton,
                            odaOlustur: odaOlustur,
                            odayaKatil: odayaKatil,
                          ),
                        );
                      }
                      if (!yerel) {
                        return Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.wifi_off_rounded, color: r.ikincil),
                              const SizedBox(height: 6),
                              Text(
                                'Açık odaları görmek için çevrimiçi bağlantı gerekli.',
                                textAlign: TextAlign.center,
                                style: TextStyle(color: r.ikincil),
                              ),
                              const SizedBox(height: 10),
                              FilledButton.icon(
                                onPressed: onOnlineYenile,
                                icon: const Icon(Icons.refresh_rounded),
                                label: const Text('TEKRAR BAĞLAN'),
                              ),
                            ],
                          ),
                        );
                      }
                      return GridView.builder(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        itemCount: sanalMasalar.length,
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 3,
                              crossAxisSpacing: 12,
                              mainAxisSpacing: 12,
                              childAspectRatio: 1.48,
                            ),
                        itemBuilder: (context, index) {
                          final masa = sanalMasalar[index];
                          if (yerel || !online) {
                            return ValueListenableBuilder<int>(
                              valueListenable: jeton,
                              builder: (context, bakiye, _) => _LobiMasaKarti(
                                masa: masa,
                                uygun:
                                    masa.durum != 'Kilitli' &&
                                    bakiye >= masa.giris,
                                onTap: () => masayaGir(context, masa, true),
                              ),
                            );
                          }
                          return StreamBuilder<Map<String, dynamic>?>(
                            stream: OnlineMasaServisi.oda(masa).snapshots(),
                            builder: (context, snapshot) {
                              final veri = snapshot.data;
                              final oyuncuSayisi = OnlineMasaServisi.oyuncular(
                                veri,
                              ).length;
                              final durum =
                                  veri?['status'] as String? ?? 'waiting';
                              return ValueListenableBuilder<int>(
                                valueListenable: jeton,
                                builder: (context, bakiye, _) => _LobiMasaKarti(
                                  masa: masa,
                                  uygun:
                                      masa.durum != 'Kilitli' &&
                                      bakiye >= masa.giris &&
                                      (oyuncuSayisi < 4 ||
                                          OnlineMasaServisi.benOturuyorum(
                                            veri,
                                          )),
                                  onTap: () => masayaGir(context, masa, false),
                                  onlineDoluluk: '$oyuncuSayisi/4',
                                  onlineDurum: OnlineMasaServisi.durumMetni(
                                    durum,
                                  ),
                                ),
                              );
                            },
                          );
                        },
                      );
                    },
                  ),
                ),
                if (!online && onlineSorun != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      'Çevrimiçi bağlantı kurulamadı. Yerel oyun kullanılabilir.',
                      style: TextStyle(color: r.ikincil, fontSize: 11),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Lobide ders seçimi. Seçim bilgisayara karşı masalarda ve yeni açılan
/// çevrimiçi odalarda destenin hangi dersten kurulacağını belirler.
class _DersSecici extends StatelessWidget {
  const _DersSecici();

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<Ders>(
    valueListenable: seciliDers,
    builder: (context, secili, _) => SizedBox(
      height: 36,
      child: Row(
        children: [
          Expanded(
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Center(
                    child: Text(
                      'Ders',
                      style: TextStyle(
                        color: Renkler.of(context).ikincil,
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
                for (final ders in Ders.values)
                  Padding(
                    padding: const EdgeInsets.only(right: 7),
                    child: _DersCipi(
                      ders: ders,
                      secili: ders == secili,
                      onTap: () {
                        SesEfektleri.cal(Ses.dokunma);
                        unawaited(dersiSec(ders));
                      },
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          _KonuSecici(ders: secili),
        ],
      ),
    ),
  );
}

class _DersCipi extends StatelessWidget {
  const _DersCipi({
    required this.ders,
    required this.secili,
    required this.onTap,
  });

  final Ders ders;
  final bool secili;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: onTap,
    child: AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: secili
              ? [Color.lerp(ders.renk, Colors.white, .3)!, ders.renk]
              : [
                  ders.renk.withValues(alpha: .82),
                  Color.lerp(
                    ders.renk,
                    Colors.black,
                    .25,
                  )!.withValues(alpha: .8),
                ],
        ),
        border: Border.all(
          color: secili ? Colors.white : Colors.white.withValues(alpha: .35),
          width: secili ? 2.2 : 1,
        ),
        boxShadow: [
          BoxShadow(
            color: secili
                ? ders.renk.withValues(alpha: .7)
                : const Color(0x33000000),
            blurRadius: secili ? 12 : 3,
            offset: Offset(0, secili ? 0 : 2),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(ders.simge, size: 16, color: Colors.white),
          const SizedBox(width: 6),
          Text(
            ders.ad,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 13,
              fontWeight: FontWeight.w900,
              shadows: [Shadow(color: Color(0x55000000), offset: Offset(0, 1))],
            ),
          ),
        ],
      ),
    ),
  );
}

/// Lobinin üstündeki profil rozeti; dokununca profil düzenleyici açılır.
class _ProfilDugmesi extends StatelessWidget {
  const _ProfilDugmesi();

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<OyuncuProfili>(
    valueListenable: profil,
    builder: (context, deger, _) => Material(
      key: ValueKey(Renkler.of(context).koyu),
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(24),
        onTap: () => showDialog<void>(
          context: context,
          builder: (_) => const _ProfilDuzenleyici(),
        ),
        child: Container(
          padding: const EdgeInsets.fromLTRB(5, 5, 12, 5),
          decoration: BoxDecoration(
            color: Renkler.of(context).yuzey,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: deger.renkDegeri, width: 1.5),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircleAvatar(
                radius: 17,
                backgroundColor: deger.renkDegeri,
                child: Icon(
                  deger.simge,
                  size: 20,
                  color: const Color(0xff1a0e37),
                ),
              ),
              const SizedBox(width: 8),
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    deger.gorunenAd,
                    style: TextStyle(
                      color: Renkler.of(context).yazi,
                      fontSize: 14,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  Text(
                    'Profili düzenle',
                    style: TextStyle(
                      color: Renkler.of(context).ikincil,
                      fontSize: 10,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _ProfilDuzenleyici extends StatefulWidget {
  const _ProfilDuzenleyici();

  @override
  State<_ProfilDuzenleyici> createState() => _ProfilDuzenleyiciState();
}

class _ProfilDuzenleyiciState extends State<_ProfilDuzenleyici> {
  late final TextEditingController _ad = TextEditingController(
    text: profil.value.ad,
  );
  late int _avatar = profil.value.avatar;
  late int _renk = profil.value.renk;

  @override
  void dispose() {
    _ad.dispose();
    super.dispose();
  }

  Future<void> _kaydet() async {
    await profiliKaydet(
      profil.value.kopya(ad: _ad.text.trim(), avatar: _avatar, renk: _renk),
    );
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final renk = profilRenkleri[_renk];
    return AlertDialog(
      backgroundColor: const Color(0xff2e1470),
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
      contentPadding: const EdgeInsets.fromLTRB(20, 14, 20, 4),
      title: Row(
        children: [
          CircleAvatar(
            radius: 20,
            backgroundColor: renk,
            child: Icon(
              profilAvatarlari[_avatar],
              color: const Color(0xff1a0e37),
            ),
          ),
          const SizedBox(width: 10),
          const Text(
            'Profilini özelleştir',
            style: TextStyle(
              color: Colors.white,
              fontSize: 18,
              fontWeight: FontWeight.w900,
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _ad,
                maxLength: profilAdiAzamiUzunluk,
                style: const TextStyle(color: Colors.white),
                decoration: InputDecoration(
                  labelText: ceviri('Oyuncu adın'),
                  hintText: ceviri('Örn. Atlas Avcısı'),
                  labelStyle: const TextStyle(color: Color(0xffd8c7ad)),
                  hintStyle: const TextStyle(color: Color(0x88d8c7ad)),
                  counterStyle: const TextStyle(color: Color(0xffd8c7ad)),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: const BorderSide(color: Color(0xff5029a3)),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: renk, width: 2),
                  ),
                ),
              ),
              const Text(
                'Simge',
                style: TextStyle(
                  color: Color(0xffd8c7ad),
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (var i = 0; i < profilAvatarlari.length; i++)
                    _ProfilSecenegi(
                      secili: i == _avatar,
                      renk: i == _avatar ? renk : const Color(0xff2e1861),
                      onTap: () => setState(() => _avatar = i),
                      child: Icon(
                        profilAvatarlari[i],
                        size: 22,
                        color: i == _avatar
                            ? const Color(0xff1a0e37)
                            : Colors.white,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              const Text(
                'Renk',
                style: TextStyle(
                  color: Color(0xffd8c7ad),
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (var i = 0; i < profilRenkleri.length; i++)
                    _ProfilSecenegi(
                      secili: i == _renk,
                      renk: profilRenkleri[i],
                      onTap: () => setState(() => _renk = i),
                      child: i == _renk
                          ? const Icon(
                              Icons.check_rounded,
                              size: 20,
                              color: Color(0xff1a0e37),
                            )
                          : const SizedBox.shrink(),
                    ),
                ],
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text(
            'Vazgeç',
            style: TextStyle(color: Color(0xffd8c7ad)),
          ),
        ),
        FilledButton(
          onPressed: _kaydet,
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xffffc857),
            foregroundColor: const Color(0xff231249),
          ),
          child: const Text(
            'Kaydet',
            style: TextStyle(fontWeight: FontWeight.w900),
          ),
        ),
      ],
    );
  }
}

class _ProfilSecenegi extends StatelessWidget {
  const _ProfilSecenegi({
    required this.secili,
    required this.renk,
    required this.onTap,
    required this.child,
  });

  final bool secili;
  final Color renk;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) => InkWell(
    borderRadius: BorderRadius.circular(22),
    onTap: onTap,
    child: Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: renk,
        shape: BoxShape.circle,
        border: Border.all(
          color: secili ? Colors.white : const Color(0xff5029a3),
          width: secili ? 2.5 : 1,
        ),
      ),
      child: Center(child: child),
    ),
  );
}

/// Ödüllü reklamı sonuna kadar izleyen oyuncuya verilen Atlas Jetonu.
const int reklamJetonOdulu = 500;

Future<void> reklamlaJetonKazan(
  BuildContext context,
  ValueNotifier<int> jeton,
) async {
  final mesajci = ScaffoldMessenger.of(context);
  final sonuc = await odulluReklamGoster();
  String metin;
  if (sonuc == true) {
    jeton.value += reklamJetonOdulu;
    SesEfektleri.cal(Ses.zafer);
    metin = '+$reklamJetonOdulu Atlas Jetonu kazandın!';
  } else if (sonuc == false) {
    metin = 'Jeton için reklamı sonuna kadar izlemelisin.';
  } else {
    metin = 'Reklam hazırlanıyor, birkaç saniye sonra tekrar dene.';
  }
  mesajci
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(metin)));
}

/// Salonda jeton kutusunun yanındaki "reklam izle, jeton kazan" düğmesi.
class _ReklamIzleDugmesi extends StatelessWidget {
  const _ReklamIzleDugmesi({required this.jeton});
  final ValueNotifier<int> jeton;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: ceviri('Reklam izle, $reklamJetonOdulu Atlas Jetonu kazan'),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: () {
            SesEfektleri.cal(Ses.dokunma);
            reklamlaJetonKazan(context, jeton);
          },
          child: Ink(
            padding: const EdgeInsets.fromLTRB(8, 6, 12, 6),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0xff4ade80), Color(0xff16a34a)],
              ),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: const Color(0xffd9f99d), width: 1.5),
              boxShadow: const [
                BoxShadow(color: Color(0xff14532d), offset: Offset(0, 3)),
              ],
            ),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.ondemand_video_rounded,
                  size: 18,
                  color: Colors.white,
                ),
                SizedBox(width: 5),
                Text(
                  '+$reklamJetonOdulu',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _JetonKutusu extends StatelessWidget {
  const _JetonKutusu({required this.jeton});
  final int jeton;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(6, 5, 14, 5),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xffffe27a), Color(0xffffb300)],
        ),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xfffff3c4), width: 1.5),
        boxShadow: const [
          BoxShadow(color: Color(0xff5510c1), offset: Offset(0, 3)),
          BoxShadow(
            color: Color(0x66000000),
            blurRadius: 8,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 26,
            height: 26,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(
                colors: [Color(0xfffff6cf), Color(0xffe09a00)],
              ),
            ),
            child: const Icon(
              Icons.star_rounded,
              size: 18,
              color: Color(0xff4b0eb0),
            ),
          ),
          const SizedBox(width: 7),
          Text(
            binlikAyir(jeton),
            style: const TextStyle(
              color: Color(0xff2a0868),
              fontSize: 15,
              fontWeight: FontWeight.w900,
            ),
          ),
        ],
      ),
    );
  }
}

class _LobiMasaKarti extends StatelessWidget {
  const _LobiMasaKarti({
    required this.masa,
    required this.uygun,
    required this.onTap,
    this.onlineDoluluk,
    this.onlineDurum,
  });
  final SanalMasa masa;
  final bool uygun;
  final VoidCallback onTap;
  final String? onlineDoluluk;
  final String? onlineDurum;

  @override
  Widget build(BuildContext context) {
    final kilitli = !uygun;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(21),
        onTap: kilitli ? null : onTap,
        child: Opacity(
          opacity: kilitli ? .55 : 1,
          child: Ink(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  Color.lerp(masa.renk, Colors.white, .22)!,
                  masa.renk,
                  Color.lerp(masa.renk, Colors.black, .18)!,
                ],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(21),
              border: Border.all(
                color: masa.durum == 'Kilitli'
                    ? const Color(0xff99a0a5)
                    : Colors.white.withValues(alpha: .75),
                width: 1.6,
              ),
              boxShadow: [
                BoxShadow(
                  color: Color.lerp(masa.renk, Colors.black, .45)!,
                  offset: const Offset(0, 4),
                ),
                const BoxShadow(
                  color: Color(0x55000000),
                  blurRadius: 10,
                  offset: Offset(0, 6),
                ),
              ],
            ),
            padding: const EdgeInsets.all(9),
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned(
                  right: -6,
                  bottom: 6,
                  child: Icon(
                    Icons.public_rounded,
                    size: 74,
                    color: Colors.white.withValues(alpha: .13),
                  ),
                ),
                Positioned.fill(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            masa.durum == 'Kilitli'
                                ? Icons.lock_rounded
                                : Icons.table_restaurant_rounded,
                            color: Colors.white,
                          ),
                          const Spacer(),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0x33000000),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              onlineDurum ?? masa.durum,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 10,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const Spacer(),
                      Text(
                        masa.ad,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 15,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      Text(
                        '${masa.seviye} • ${masa.odak}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Color(0xfff5ede3),
                          fontSize: 9,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          const Icon(
                            Icons.groups_rounded,
                            color: Colors.white,
                            size: 15,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            onlineDoluluk ?? masa.doluluk,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const Spacer(),
                          Text(
                            masa.giris.toString() + ' giriş',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        'Ödül: ' + masa.odul.toString() + ' jeton',
                        style: const TextStyle(
                          color: Color(0xffffecaf),
                          fontSize: 11,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _OdaKurulum {
  const _OdaKurulum({required this.masa, required this.ad, required this.ozel});

  final SanalMasa masa;
  final String ad;
  final bool ozel;
}

class _OdaOlusturEkrani extends StatefulWidget {
  const _OdaOlusturEkrani();

  @override
  State<_OdaOlusturEkrani> createState() => _OdaOlusturEkraniState();
}

class _OdaOlusturEkraniState extends State<_OdaOlusturEkrani> {
  final _ad = TextEditingController();
  var _ozel = false;
  var _ucret = odaUcretleri.first;

  @override
  void dispose() {
    _ad.dispose();
    super.dispose();
  }

  void _olustur() {
    final odaAdi = _ad.text.trim();
    if (odaAdi.length < 3) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Oda adı en az 3 harf olmalı.')),
      );
      return;
    }
    Navigator.of(
      context,
    ).pop(_OdaKurulum(masa: ucretliMasa(_ucret), ad: odaAdi, ozel: _ozel));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xff2e1470),
      body: YarismaZemini(
        child: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) => SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
              child: Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: 680,
                    minHeight: max(0, constraints.maxHeight - 38),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          IconButton(
                            onPressed: () => Navigator.of(context).pop(),
                            icon: const Icon(
                              Icons.arrow_back_rounded,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(width: 5),
                          const Expanded(
                            child: Text(
                              'Yeni oda oluştur',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 24,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      const Text(
                        'Masayı kur, arkadaşlarını davet et veya herkese aç.',
                        style: TextStyle(color: Color(0xffe2dcff)),
                      ),
                      const SizedBox(height: 14),
                      TweenAnimationBuilder<double>(
                        tween: Tween(begin: 0, end: 1),
                        duration: const Duration(milliseconds: 550),
                        curve: Curves.easeOutBack,
                        builder: (context, t, cocuk) => Opacity(
                          opacity: t.clamp(0.0, 1.0),
                          child: Transform.translate(
                            offset: Offset(0, 30 * (1 - t)),
                            child: cocuk,
                          ),
                        ),
                        child: Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            gradient: const LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [Color(0x40ffffff), Color(0x1affffff)],
                            ),
                            borderRadius: BorderRadius.circular(24),
                            border: Border.all(
                              color: const Color(0x80ffffff),
                              width: 1.5,
                            ),
                            boxShadow: const [
                              BoxShadow(
                                color: Color(0x55000000),
                                blurRadius: 22,
                                offset: Offset(0, 8),
                              ),
                            ],
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const _FormBasligi(
                                simge: Icons.meeting_room_rounded,
                                yazi: 'Oda adı',
                              ),
                              const SizedBox(height: 6),
                              TextField(
                                controller: _ad,
                                maxLength: 24,
                                textInputAction: TextInputAction.next,
                                cursorColor: const Color(0xffffc83d),
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w800,
                                ),
                                decoration: InputDecoration(
                                  hintText: ceviri(
                                    'Odanın adını yaz (örn. KPSS Ege grubu)',
                                  ),
                                  hintStyle: const TextStyle(
                                    color: Color(0xb3ffffff),
                                  ),
                                  counterStyle: const TextStyle(
                                    color: Color(0xccffffff),
                                  ),
                                  filled: true,
                                  fillColor: const Color(0x33000000),
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 12,
                                  ),
                                  enabledBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(14),
                                    borderSide: const BorderSide(
                                      color: Color(0x66ffffff),
                                    ),
                                  ),
                                  focusedBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(14),
                                    borderSide: const BorderSide(
                                      color: Color(0xffffc83d),
                                      width: 2,
                                    ),
                                  ),
                                ),
                              ),
                              const _FormBasligi(
                                simge: Icons.monetization_on_rounded,
                                yazi: 'Giriş ücreti',
                              ),
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  for (final ucret in odaUcretleri)
                                    _UcretJetonu(
                                      ucret: ucret,
                                      secili: _ucret == ucret,
                                      onTap: () {
                                        SesEfektleri.cal(Ses.dokunma);
                                        setState(() => _ucret = ucret);
                                      },
                                    ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  const Icon(
                                    Icons.emoji_events_rounded,
                                    size: 16,
                                    color: Color(0xffffd86b),
                                  ),
                                  const SizedBox(width: 5),
                                  Text(
                                    'Kazanan ödül havuzunu alır: ${binlikAyir(_ucret * 4)} jeton',
                                    style: const TextStyle(
                                      color: Color(0xffffe7a3),
                                      fontSize: 12,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 16),
                              const _FormBasligi(
                                simge: Icons.lock_open_rounded,
                                yazi: 'Oda erişimi',
                              ),
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  Expanded(
                                    child: _OdaErisimSecenegi(
                                      icon: Icons.public_rounded,
                                      baslik: 'Açık oda',
                                      aciklama: 'Herkes katılabilir',
                                      renk: const Color(0xff22c55e),
                                      secili: !_ozel,
                                      onTap: () =>
                                          setState(() => _ozel = false),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: _OdaErisimSecenegi(
                                      icon: Icons.vpn_key_rounded,
                                      baslik: 'Özel oda',
                                      aciklama: 'Kodla katılım',
                                      renk: const Color(0xffff3d8b),
                                      secili: _ozel,
                                      onTap: () => setState(() => _ozel = true),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 18),
                              ParlakDugme(
                                renk: const Color(0xff22c55e),
                                simge: Icons.add_circle_rounded,
                                yazi: 'ODAYI KUR',
                                yukseklik: 50,
                                onTap: () {
                                  SesEfektleri.cal(Ses.dokunma);
                                  _olustur();
                                },
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _OdaErisimSecenegi extends StatelessWidget {
  const _OdaErisimSecenegi({
    required this.icon,
    required this.baslik,
    required this.aciklama,
    required this.renk,
    required this.secili,
    required this.onTap,
  });

  final IconData icon;
  final String baslik;
  final String aciklama;
  final Color renk;
  final bool secili;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: () {
      SesEfektleri.cal(Ses.dokunma);
      onTap();
    },
    child: AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: secili
              ? [Color.lerp(renk, Colors.white, .25)!, renk]
              : [const Color(0x26ffffff), const Color(0x14ffffff)],
        ),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: secili ? Colors.white : const Color(0x55ffffff),
          width: secili ? 2 : 1,
        ),
        boxShadow: secili
            ? [BoxShadow(color: renk.withValues(alpha: .65), blurRadius: 16)]
            : null,
      ),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: secili
                  ? const Color(0x33ffffff)
                  : renk.withValues(alpha: .35),
            ),
            child: Icon(icon, color: Colors.white, size: 19),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  baslik,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                Text(
                  aciklama,
                  style: const TextStyle(
                    color: Color(0xe6ffffff),
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
          AnimatedScale(
            scale: secili ? 1 : 0,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutBack,
            child: const Icon(Icons.check_circle_rounded, color: Colors.white),
          ),
        ],
      ),
    ),
  );
}

/// Formdaki bölüm başlığı: altın simge ve beyaz yazı.
class _FormBasligi extends StatelessWidget {
  const _FormBasligi({required this.simge, required this.yazi});

  final IconData simge;
  final String yazi;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Icon(simge, size: 18, color: const Color(0xffffc83d)),
      const SizedBox(width: 6),
      Text(
        yazi,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 16,
          fontWeight: FontWeight.w900,
        ),
      ),
    ],
  );
}

/// Giriş ücreti seçimi: seçili olan parlak altın jeton, diğerleri cam.
class _UcretJetonu extends StatelessWidget {
  const _UcretJetonu({
    required this.ucret,
    required this.secili,
    required this.onTap,
  });

  final int ucret;
  final bool secili;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: onTap,
    child: AnimatedScale(
      scale: secili ? 1.08 : 1,
      duration: const Duration(milliseconds: 180),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.fromLTRB(6, 5, 12, 5),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: secili
                ? const [Color(0xffffe27a), Color(0xffffb300)]
                : const [Color(0x33ffffff), Color(0x1affffff)],
          ),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: secili ? const Color(0xfffff3c4) : const Color(0x55ffffff),
            width: 1.4,
          ),
          boxShadow: secili
              ? const [
                  BoxShadow(color: Color(0xffb36b00), offset: Offset(0, 3)),
                  BoxShadow(color: Color(0x88ffc83d), blurRadius: 14),
                ]
              : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 22,
              height: 22,
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [Color(0xfffff6cf), Color(0xffe09a00)],
                ),
              ),
              child: const Icon(
                Icons.star_rounded,
                size: 15,
                color: Color(0xffa25a00),
              ),
            ),
            const SizedBox(width: 6),
            Text(
              binlikAyir(ucret),
              style: TextStyle(
                color: secili ? const Color(0xff5a2d00) : Colors.white,
                fontWeight: FontWeight.w900,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _OnlineOdalarBolumu extends StatefulWidget {
  const _OnlineOdalarBolumu({
    required this.jeton,
    required this.odaOlustur,
    required this.odayaKatil,
  });

  final ValueNotifier<int> jeton;
  final Future<void> Function(
    BuildContext context,
    SanalMasa masa,
    String odaAdi,
    bool ozel,
  )
  odaOlustur;
  final Future<void> Function(
    BuildContext context,
    String odaId,
    SanalMasa masa,
    String? odaKodu,
  )
  odayaKatil;

  @override
  State<_OnlineOdalarBolumu> createState() => _OnlineOdalarBolumuState();
}

class _OnlineOdalarBolumuState extends State<_OnlineOdalarBolumu> {
  Future<void> _odaKur() async {
    final sonuc = await Navigator.of(context).push<_OdaKurulum>(
      MaterialPageRoute(
        builder: (_) => masaTemasiyla(const _OdaOlusturEkrani()),
      ),
    );
    if (!mounted || sonuc == null) return;
    await widget.odaOlustur(context, sonuc.masa, sonuc.ad, sonuc.ozel);
  }

  Future<void> _kodlaKatil() async {
    final denetleyici = TextEditingController();
    final kod = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xfffbf4e7),
        title: const Text('Özel odaya katıl'),
        content: TextField(
          controller: denetleyici,
          textCapitalization: TextCapitalization.characters,
          maxLength: 6,
          decoration: InputDecoration(
            labelText: ceviri('Oda kodu'),
            hintText: ceviri('Örn. ATLAS7'),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Vazgeç'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(
              dialogContext,
            ).pop(denetleyici.text.trim().toUpperCase()),
            child: const Text('Katıl'),
          ),
        ],
      ),
    );
    denetleyici.dispose();
    if (!mounted || kod == null || kod.length < 4) return;
    try {
      final oda = await OnlineMasaServisi.odaKoduylaBul(kod);
      if (!mounted) return;
      if (oda == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Bu kodla açık bir oda bulunamadı.')),
        );
        return;
      }
      final masa = odaMasasi(oda);
      if (masa == null) return;
      await widget.odayaKatil(context, oda['id'] as String, masa, kod);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Oda kodu okunamadı: $error')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: Text(
            'Yatay kaydırarak diğer odaları gör veya kendi masanı kur.',
            style: TextStyle(color: Renkler.of(context).ikincil, fontSize: 12),
          ),
        ),
        const SizedBox(height: 10),
        Expanded(
          child: StreamBuilder<List<Map<String, dynamic>>>(
            stream: OnlineMasaServisi.acikOdaAkisi(),
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Text(
                      OnlineMasaServisi.hataMetni(snapshot.error),
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Renkler.of(context).ikincil),
                    ),
                  ),
                );
              }
              final odalar = snapshot.data ?? const <Map<String, dynamic>>[];
              if (odalar.isEmpty) {
                return _BosOdaDurumu(
                  onOdaKur: _odaKur,
                  onKodlaKatil: _kodlaKatil,
                );
              }
              return LayoutBuilder(
                builder: (context, constraints) => Column(
                  children: [
                    Expanded(
                      child: ListView.separated(
                        padding: const EdgeInsets.fromLTRB(0, 2, 0, 10),
                        scrollDirection: Axis.horizontal,
                        itemCount: odalar.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 12),
                        itemBuilder: (context, index) => SizedBox(
                          width: min(280, max(220, constraints.maxWidth * .29)),
                          child: _AcikOdaKarti(
                            oda: odalar[index],
                            jeton: widget.jeton,
                            odayaKatil: widget.odayaKatil,
                          ),
                        ),
                      ),
                    ),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: _kodlaKatil,
                            icon: const Icon(Icons.vpn_key_rounded),
                            label: const Text('ODA KODUYLA KATIL'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: _odaKur,
                            style: FilledButton.styleFrom(
                              backgroundColor: const Color(0xff0a2b7a),
                              foregroundColor: Colors.white,
                            ),
                            icon: const Icon(Icons.add_circle_outline_rounded),
                            label: const Text('ODA OLUŞTUR'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 5),
                    Text(
                      'Gerçek para yok • Güvenli eşleştirme',
                      style: TextStyle(
                        color: Renkler.of(context).ikincil,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _AcikOdaKarti extends StatelessWidget {
  const _AcikOdaKarti({
    required this.oda,
    required this.jeton,
    required this.odayaKatil,
  });

  final Map<String, dynamic> oda;
  final ValueNotifier<int> jeton;
  final Future<void> Function(
    BuildContext context,
    String odaId,
    SanalMasa masa,
    String? odaKodu,
  )
  odayaKatil;

  @override
  Widget build(BuildContext context) {
    final masa = odaMasasi(oda);
    if (masa == null) return const SizedBox.shrink();
    final oyuncular = OnlineMasaServisi.oyuncular(oda);
    final durum = oda['status'] as String? ?? 'waiting';
    final acik = (oda['visibility'] as String? ?? 'public') == 'public';
    final katilabilir = acik && (durum == 'waiting' || durum == 'ready');
    return ValueListenableBuilder<int>(
      valueListenable: jeton,
      builder: (context, bakiye, _) {
        final tiklanabilir = katilabilir && bakiye >= masa.giris;
        return Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(20),
          child: InkWell(
            onTap: tiklanabilir
                ? () => odayaKatil(context, oda['id'] as String, masa, null)
                : null,
            borderRadius: BorderRadius.circular(20),
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    masa.renk.withValues(alpha: .94),
                    const Color(0xff1c2c51),
                  ],
                ),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: const Color(0xffffd785), width: 1.4),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x55000000),
                    blurRadius: 8,
                    offset: Offset(0, 4),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const CircleAvatar(
                        radius: 18,
                        backgroundColor: Color(0x44ffffff),
                        child: Icon(Icons.map_rounded, color: Colors.white),
                      ),
                      const Spacer(),
                      if (katilabilir && bakiye >= masa.giris) ...[
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 7,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xffffc857),
                            borderRadius: BorderRadius.circular(18),
                          ),
                          child: const Text(
                            'KATIL',
                            style: TextStyle(
                              color: Color(0xff231249),
                              fontSize: 11,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                        const SizedBox(width: 7),
                      ],
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xff1e3966),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.circle,
                              size: 8,
                              color: Color(0xff77e59b),
                            ),
                            SizedBox(width: 4),
                            Text(
                              'AÇIK',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 9,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(
                    oda['roomName'] as String? ?? masa.ad,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 17,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    masa.ad,
                    style: const TextStyle(
                      color: Color(0xffe6f5e9),
                      fontSize: 11,
                    ),
                  ),
                  const Spacer(),
                  Row(
                    children: [
                      const Icon(
                        Icons.groups_rounded,
                        color: Colors.white,
                        size: 17,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        '${oyuncular.length} / 4 oyuncu',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 7),
                  const Text(
                    'Başlamayı bekliyor',
                    style: TextStyle(color: Color(0xffcaeadf), fontSize: 11),
                  ),
                  const SizedBox(height: 9),
                  Text(
                    '${binlikAyir(masa.giris)} jeton giriş • Ödül ${binlikAyir(masa.odul)}',
                    style: const TextStyle(
                      color: Color(0xffffe49c),
                      fontSize: 11,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _BosOdaDurumu extends StatelessWidget {
  const _BosOdaDurumu({required this.onOdaKur, required this.onKodlaKatil});

  final VoidCallback onOdaKur;
  final VoidCallback onKodlaKatil;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, sinirlar) {
      final compact = sinirlar.maxHeight < 260;
      final icerik = ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.table_restaurant_rounded,
              color: const Color(0xffffc857),
              size: compact ? 30 : 44,
            ),
            SizedBox(height: compact ? 3 : 8),
            Text(
              'Açık oda yok',
              style: TextStyle(
                color: Renkler.of(context).yazi,
                fontSize: compact ? 16 : 18,
                fontWeight: FontWeight.w900,
              ),
            ),
            SizedBox(height: compact ? 2 : 4),
            Text(
              'İlk masayı sen kurabilir veya oda koduyla arkadaşına katılabilirsin.',
              maxLines: compact ? 1 : 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Renkler.of(context).ikincil,
                fontSize: compact ? 11 : 14,
              ),
            ),
            SizedBox(height: compact ? 7 : 15),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: onKodlaKatil,
                    style: OutlinedButton.styleFrom(
                      minimumSize: Size.fromHeight(compact ? 36 : 42),
                      padding: EdgeInsets.symmetric(
                        horizontal: compact ? 6 : 12,
                      ),
                    ),
                    child: Text(
                      'KODLA KATIL',
                      style: TextStyle(
                        fontSize: compact ? 10 : 12,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                ),
                SizedBox(width: compact ? 6 : 10),
                Expanded(
                  child: FilledButton(
                    onPressed: onOdaKur,
                    style: FilledButton.styleFrom(
                      minimumSize: Size.fromHeight(compact ? 36 : 42),
                      padding: EdgeInsets.symmetric(
                        horizontal: compact ? 6 : 12,
                      ),
                    ),
                    child: Text(
                      'ODA KUR',
                      style: TextStyle(
                        fontSize: compact ? 10 : 12,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
      return SingleChildScrollView(
        padding: EdgeInsets.symmetric(vertical: compact ? 4 : 10),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: max(0, sinirlar.maxHeight - 8),
          ),
          child: Center(child: icerik),
        ),
      );
    },
  );
}

GeoCard? kartIdIleBul(String? id) {
  if (id == null) return null;
  for (final kart in tumSoruHavuzu) {
    if (kart.id == id) return kart;
  }
  for (final kart in ydsSoruHavuzu) {
    if (kart.id == id) return kart;
  }
  return null;
}

// Önceki yerel Firebase eklentisi kodu, Android eklentisi olmadan çalışan
// REST katmanına geçildiği için artık oyun akışında kullanılmaz.
class FirebaseFirestore {
  FirebaseFirestore._();
  static final instance = FirebaseFirestore._();
  _EskiKoleksiyon collection(String _) => _EskiKoleksiyon();
  Future<T> runTransaction<T>(Future<T> Function(_EskiIslem) islem) =>
      islem(_EskiIslem());
}

class FirebaseAuth {
  FirebaseAuth._();
  static final instance = FirebaseAuth._();
  _EskiKullanici? get currentUser => null;
}

class _EskiKullanici {
  const _EskiKullanici(this.uid);
  final String uid;
}

class FieldValue {
  FieldValue._();
  static Object serverTimestamp() => Object();
}

class DocumentReference<T> {
  DocumentReference();
  String get id => '';
}

class _EskiKoleksiyon {
  DocumentReference<Map<String, dynamic>> doc(String _) =>
      DocumentReference<Map<String, dynamic>>();
}

class _EskiAnlik {
  Map<String, dynamic>? data() => null;
}

class _EskiIslem {
  Future<_EskiAnlik> get(DocumentReference<Map<String, dynamic>> _) async =>
      _EskiAnlik();
  void set(
    DocumentReference<Map<String, dynamic>> _,
    Map<String, dynamic> __,
  ) {}
  void update(
    DocumentReference<Map<String, dynamic>> _,
    Map<String, dynamic> __,
  ) {}
  void delete(DocumentReference<Map<String, dynamic>> _) {}
}

class _FirebaseEklentiMasaServisi {
  _FirebaseEklentiMasaServisi._();

  static final FirebaseFirestore _veritabani = FirebaseFirestore.instance;
  static const String _koleksiyon = 'online_rooms';

  static DocumentReference<Map<String, dynamic>> oda(SanalMasa masa) {
    final sira = sanalMasalar.indexOf(masa) + 1;
    return _veritabani.collection(_koleksiyon).doc('masa_$sira');
  }

  static List<Map<String, dynamic>> oyuncular(Map<String, dynamic>? veri) {
    final ham = veri?['players'];
    if (ham is! List) return const [];
    return ham
        .whereType<Map>()
        .map((oyuncu) => Map<String, dynamic>.from(oyuncu))
        .toList()
      ..sort(
        (a, b) =>
            ((a['seat'] as num?) ?? 0).compareTo((b['seat'] as num?) ?? 0),
      );
  }

  static bool benOturuyorum(Map<String, dynamic>? veri) {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    return uid != null && oyuncular(veri).any((oyuncu) => oyuncu['id'] == uid);
  }

  static String durumMetni(String durum) {
    switch (durum) {
      case 'ready':
        return '4 kişi hazır';
      case 'playing':
        return 'Oyun sürüyor';
      case 'finished':
        return 'El bitti';
      default:
        return 'Canlı açık';
    }
  }

  static String oyuncuAdi(String uid) =>
      'Oyuncu ${uid.substring(0, 4).toUpperCase()}';

  static Future<String> masayaKatil(SanalMasa masa) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) throw StateError('Oyuncu kimliği bulunamadı.');
    final referans = oda(masa);
    await _veritabani.runTransaction((islem) async {
      final anlik = await islem.get(referans);
      final veri = anlik.data();
      final mevcut = oyuncular(veri);
      if (mevcut.any((oyuncu) => oyuncu['id'] == uid)) return;
      if (mevcut.length >= 4) {
        throw StateError('Bu canlı masa dolu.');
      }
      final yeniOyuncu = <String, dynamic>{
        'id': uid,
        'name': oyuncuAdi(uid),
        'seat': mevcut.length,
        'hand': <String>[],
        'correct': <String>[],
        'points': 0,
        'opened': false,
        'canOpen': false,
      };
      final yeniListe = [...mevcut, yeniOyuncu];
      final yeniDurum = yeniListe.length == 4 ? 'ready' : 'waiting';
      final ortak = <String, dynamic>{
        'players': yeniListe,
        'playerIds': yeniListe.map((oyuncu) => oyuncu['id']).toList(),
        'status': yeniDurum,
        'updatedAt': FieldValue.serverTimestamp(),
      };
      if (veri == null) {
        islem.set(referans, {
          ...ortak,
          'tableName': masa.ad,
          'ownerId': uid,
          'createdAt': FieldValue.serverTimestamp(),
          'capacity': 4,
        });
      } else {
        islem.update(referans, ortak);
      }
    });
    return referans.id;
  }

  static Future<void> ayril(SanalMasa masa) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    final referans = oda(masa);
    await _veritabani.runTransaction((islem) async {
      final anlik = await islem.get(referans);
      final veri = anlik.data();
      if (veri == null || veri['status'] != 'waiting') return;
      final kalan = oyuncular(
        veri,
      ).where((oyuncu) => oyuncu['id'] != uid).toList();
      if (kalan.isEmpty) {
        islem.delete(referans);
        return;
      }
      final yenidenSirali = <Map<String, dynamic>>[];
      for (var i = 0; i < kalan.length; i++) {
        yenidenSirali.add({...kalan[i], 'seat': i});
      }
      final sahibim = veri['ownerId'] == uid
          ? yenidenSirali.first['id']
          : veri['ownerId'];
      islem.update(referans, {
        'players': yenidenSirali,
        'playerIds': yenidenSirali.map((oyuncu) => oyuncu['id']).toList(),
        'ownerId': sahibim,
        'status': 'waiting',
        'updatedAt': FieldValue.serverTimestamp(),
      });
    });
  }

  static Future<void> oyunuBaslat(SanalMasa masa) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) throw StateError('Oyuncu kimliği bulunamadı.');
    final referans = oda(masa);
    await _veritabani.runTransaction((islem) async {
      final anlik = await islem.get(referans);
      final veri = anlik.data();
      if (veri == null || veri['ownerId'] != uid) {
        throw StateError('Yalnızca masa sahibi oyunu başlatabilir.');
      }
      final hamOyuncular = oyuncular(veri);
      if (hamOyuncular.length != 4) {
        throw StateError('Başlamak için dört oyuncu gerekli.');
      }
      final deste = yeniDeste(
        Random(),
        masa: masa,
      ).map((kart) => kart.id).toList();
      var konum = 0;
      final hazirOyuncular = <Map<String, dynamic>>[];
      for (var i = 0; i < hamOyuncular.length; i++) {
        final el = deste.sublist(konum, konum + okeyElTasSayisi);
        konum += okeyElTasSayisi;
        hazirOyuncular.add({
          ...hamOyuncular[i],
          'seat': i,
          'hand': el,
          'correct': <String>[],
          'points': 0,
          'opened': false,
          'canOpen': false,
        });
      }
      final ilkSoru = List<String>.from(
        hazirOyuncular.first['hand'] as List,
      ).first;
      islem.update(referans, {
        'players': hazirOyuncular,
        'status': 'playing',
        'phase': 'answer',
        'activeSeat': 0,
        'questionId': ilkSoru,
        'deck': deste.sublist(konum),
        'discard': <String>[],
        'winnerId': null,
        'lastMessage': 'İlk soru masada. Doğru taşı bul!',
        'updatedAt': FieldValue.serverTimestamp(),
      });
    });
  }

  static Future<void> cevapla(SanalMasa masa, String secilenKartId) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    final referans = oda(masa);
    await _veritabani.runTransaction((islem) async {
      final anlik = await islem.get(referans);
      final veri = anlik.data();
      if (veri == null || veri['status'] != 'playing') return;
      final liste = oyuncular(veri);
      final aktifKoltuk = (veri['activeSeat'] as num?)?.toInt() ?? 0;
      final benIndex = liste.indexWhere((oyuncu) => oyuncu['id'] == uid);
      if (benIndex < 0 ||
          (liste[benIndex]['seat'] as num?)?.toInt() != aktifKoltuk) {
        return;
      }
      if (veri['phase'] != 'answer') return;
      final soruId = veri['questionId'] as String?;
      final el = List<String>.from(
        liste[benIndex]['hand'] as List? ?? const [],
      );
      if (!el.contains(secilenKartId)) return;
      if (secilenKartId != soruId) {
        final sonraki = (aktifKoltuk + 1) % liste.length;
        islem.update(referans, {
          'activeSeat': sonraki,
          'questionId': _soruId(liste, sonraki),
          'lastMessage':
              '${liste[benIndex]['name']} yanlış taşı seçti. Sıra değişti.',
          'updatedAt': FieldValue.serverTimestamp(),
        });
        return;
      }
      final dogrular = List<String>.from(
        liste[benIndex]['correct'] as List? ?? const [],
      );
      el.remove(secilenKartId);
      dogrular.add(secilenKartId);
      liste[benIndex]['hand'] = el;
      liste[benIndex]['correct'] = dogrular;
      liste[benIndex]['points'] = dogrular.length * 100;
      if (dogrular.length >= bitisDogru) {
        liste[benIndex]['opened'] = true;
        islem.update(referans, {
          'players': liste,
          'status': 'finished',
          'winnerId': uid,
          'lastMessage': '${liste[benIndex]['name']} 16 doğru ile eli bitirdi!',
          'updatedAt': FieldValue.serverTimestamp(),
        });
        return;
      }
      if (dogrular.length >= acmaDogru && liste[benIndex]['opened'] != true) {
        liste[benIndex]['canOpen'] = true;
        islem.update(referans, {
          'players': liste,
          'phase': 'open',
          'lastMessage': '10 doğru tamamlandı. Elini açabilirsin.',
          'updatedAt': FieldValue.serverTimestamp(),
        });
        return;
      }
      islem.update(referans, {
        'players': liste,
        'phase': 'discard',
        'lastMessage': 'Doğru! Şimdi bir taşı kenara at.',
        'updatedAt': FieldValue.serverTimestamp(),
      });
    });
  }

  static Future<void> eliniAc(SanalMasa masa) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    final referans = oda(masa);
    await _veritabani.runTransaction((islem) async {
      final anlik = await islem.get(referans);
      final veri = anlik.data();
      if (veri == null || veri['phase'] != 'open') return;
      final liste = oyuncular(veri);
      final aktif = (veri['activeSeat'] as num?)?.toInt() ?? 0;
      final benIndex = liste.indexWhere((oyuncu) => oyuncu['id'] == uid);
      if (benIndex < 0 || (liste[benIndex]['seat'] as num?)?.toInt() != aktif)
        return;
      if (liste[benIndex]['canOpen'] != true) return;
      liste[benIndex]['canOpen'] = false;
      liste[benIndex]['opened'] = true;
      islem.update(referans, {
        'players': liste,
        'phase': 'discard',
        'lastMessage':
            '${liste[benIndex]['name']} elini açtı. Bir taş kenara at.',
        'updatedAt': FieldValue.serverTimestamp(),
      });
    });
  }

  static Future<void> tasAt(SanalMasa masa, String kartId) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    final referans = oda(masa);
    await _veritabani.runTransaction((islem) async {
      final anlik = await islem.get(referans);
      final veri = anlik.data();
      if (veri == null || veri['phase'] != 'discard') return;
      final liste = oyuncular(veri);
      final aktif = (veri['activeSeat'] as num?)?.toInt() ?? 0;
      final benIndex = liste.indexWhere((oyuncu) => oyuncu['id'] == uid);
      if (benIndex < 0 || (liste[benIndex]['seat'] as num?)?.toInt() != aktif)
        return;
      final el = List<String>.from(
        liste[benIndex]['hand'] as List? ?? const [],
      );
      if (!el.remove(kartId)) return;
      final deste = List<String>.from(veri['deck'] as List? ?? const []);
      while (el.length < okeyElTasSayisi && deste.isNotEmpty) {
        el.add(deste.removeLast());
      }
      liste[benIndex]['hand'] = el;
      final kenar = List<String>.from(veri['discard'] as List? ?? const [])
        ..add(kartId);
      if (kenar.length > 8) kenar.removeAt(0);
      if (deste.isEmpty) {
        final kazanan = _puanLideri(liste);
        islem.update(referans, {
          'players': liste,
          'deck': deste,
          'discard': kenar,
          'status': 'finished',
          'winnerId': kazanan['id'],
          'lastMessage': 'Ortada taş kalmadı. El sona erdi.',
          'updatedAt': FieldValue.serverTimestamp(),
        });
        return;
      }
      final sonraki = (aktif - 1 + liste.length) % liste.length;
      islem.update(referans, {
        'players': liste,
        'deck': deste,
        'discard': kenar,
        'phase': 'answer',
        'activeSeat': sonraki,
        'questionId': null,
        'drawnTileId': null,
        'lastMessage':
            '${liste[benIndex]['name']} taşı attı. Sıra sağdaki oyuncuya geçti.',
        'updatedAt': FieldValue.serverTimestamp(),
      });
    });
  }

  static String? _soruId(List<Map<String, dynamic>> liste, int koltuk) {
    final oyuncu = liste.firstWhere(
      (item) => (item['seat'] as num?)?.toInt() == koltuk,
    );
    final el = List<String>.from(oyuncu['hand'] as List? ?? const []);
    return el.isEmpty ? null : el.first;
  }

  static bool _robotMu(List<Map<String, dynamic>> liste, int koltuk) {
    final aday = liste.where(
      (oyuncu) => (oyuncu['seat'] as num?)?.toInt() == koltuk,
    );
    return aday.isNotEmpty && aday.first['bot'] == true;
  }

  static String _siraIcinZaman(List<Map<String, dynamic>> liste, int koltuk) {
    final sure = _robotMu(liste, koltuk) ? robotBeklemeSuresi : turSuresi;
    return DateTime.now()
        .toUtc()
        .add(Duration(seconds: sure))
        .toIso8601String();
  }

  static String? _robotIcinZaman(
    List<Map<String, dynamic>> liste,
    int koltuk,
  ) => _robotMu(liste, koltuk) ? _siraIcinZaman(liste, koltuk) : null;

  static Map<String, dynamic> _puanLideri(List<Map<String, dynamic>> liste) {
    return liste.reduce((enIyi, aday) {
      final enIyiPuan = (enIyi['points'] as num?)?.toInt() ?? 0;
      final adayPuan = (aday['points'] as num?)?.toInt() ?? 0;
      return adayPuan > enIyiPuan ? aday : enIyi;
    });
  }
}

class _MasaCakismasi implements Exception {}

class _OnlineOda {
  const _OnlineOda(this.id);
  final String id;

  /// Oda, sıra, soru ve oyuncu değişimlerini güvenilir biçimde aktarır.
  Stream<Map<String, dynamic>?> snapshots() =>
      OnlineMasaServisi._odaCanliAkisi(id);
}

class OnlineMasaServisi {
  OnlineMasaServisi._();

  /// Çevrimiçi sunucu (Cloudflare Workers). Yerel deneme için
  /// --dart-define=ATLAS_SUNUCU=http://127.0.0.1:8787 verilebilir.
  static const String _sunucu = String.fromEnvironment(
    'ATLAS_SUNUCU',
    defaultValue: 'https://atlas-masasi.mmese1106.workers.dev',
  );
  static const MethodChannel _oturumKanali = MethodChannel(
    'atlas_masasi/session',
  );
  static String? _kimlikBelirteci;
  static String? _uid;
  static String? _yenilemeBelirteci;
  static Future<void>? _baslatma;

  static bool get oturumAcik => _uid != null && _kimlikBelirteci != null;
  static String? get kullaniciId => _uid;

  static Future<void> baslat() {
    if (oturumAcik) return Future<void>.value();
    return _baslatma ??= _firebaseIleBaslat().whenComplete(() {
      _baslatma = null;
    });
  }

  /// Misafir oturumu sunucudan alınır ve cihazda saklanır; uygulama kapanıp
  /// açılsa da aynı oyuncu kimliğiyle masaya dönülür.
  static Future<void> _firebaseIleBaslat() async {
    String? kayitliBelirtec;
    try {
      final kayit = await _oturumKanali.invokeMapMethod<String, dynamic>(
        'read',
      );
      kayitliBelirtec = kayit?['refreshToken'] as String?;
    } catch (_) {
      // Platform kanalı olmayan hedeflerde her açılışta yeni misafir oturumu.
    }
    final cevap = await agIstemcisi.post(
      Uri.parse('$_sunucu/oturum'),
      headers: const {'Content-Type': 'application/json'},
      body: jsonEncode({'belirtec': kayitliBelirtec}),
    );
    if (cevap.statusCode != 200) {
      throw StateError('Misafir oturumu açılamadı (${cevap.statusCode}).');
    }
    final veri = Map<String, dynamic>.from(jsonDecode(cevap.body) as Map);
    _uid = veri['uid'] as String?;
    _kimlikBelirteci = veri['belirtec'] as String?;
    _yenilemeBelirteci = _kimlikBelirteci;
    if (!oturumAcik) throw StateError('Geçerli oyuncu kimliği alınamadı.');
    await _oturumuKaydet();
  }

  static Future<void> _oturumuKaydet() async {
    final yenileme = _yenilemeBelirteci;
    final uid = _uid;
    if (yenileme == null || uid == null) return;
    try {
      await _oturumKanali.invokeMethod<void>('write', {
        'refreshToken': yenileme,
        'uid': uid,
      });
    } catch (_) {
      // Android dÄ±ÅŸÄ±ndaki geliÅŸtirme/test hedeflerinde kalÄ±cÄ±lÄ±k zorunlu deÄŸil.
    }
  }

  /// Belirteç reddedilirse oturum yeniden alınır.
  static Future<bool> _oturumuYenile() async {
    try {
      await _firebaseIleBaslat();
      return oturumAcik;
    } catch (_) {
      return false;
    }
  }

  static Future<http.Response> _yetkiliIstek(
    Future<http.Response> Function() gonder,
  ) async {
    var cevap = await gonder();
    if (cevap.statusCode != 401) return cevap;
    if (!await _oturumuYenile()) return cevap;
    cevap = await gonder();
    return cevap;
  }

  /// Web tarayıcılarında Firestore isteği bazen kısa süreli olarak
  /// `Failed to fetch` ile kesilebiliyor. Okuma istekleri güvenle yeniden
  /// denenebilir; böylece kurulmuş bir masa kullanıcıya hatalı görünmez.
  static Future<http.Response> _guvenliOku(
    Future<http.Response> Function() gonder,
  ) async {
    Object? sonHata;
    StackTrace? sonIz;
    for (var deneme = 0; deneme < 3; deneme++) {
      try {
        return await gonder();
      } on http.ClientException catch (hata, iz) {
        sonHata = hata;
        sonIz = iz;
        if (deneme < 2) {
          await Future<void>.delayed(
            Duration(milliseconds: 180 + deneme * 170),
          );
        }
      }
    }
    Error.throwWithStackTrace(sonHata!, sonIz!);
  }

  static _OnlineOda oda(SanalMasa masa) =>
      _OnlineOda('masa_${sanalMasalar.indexOf(masa) + 1}');

  static _OnlineOda odaKimligi(String odaId) => _OnlineOda(odaId);

  /// Salon listesi sunucudan WebSocket ile anlık gelir; istemci yoklama yapmaz.
  /// Akış paylaşılır: ekran her yenilendiğinde yeni bağlantı açılmaz.
  static Stream<List<Map<String, dynamic>>> acikOdaAkisi() =>
      _salonAkisi ??= _canliAkis<List<Map<String, dynamic>>>(
        'salon/canli',
        (ham) => _odaListesiniSuz(ham as List? ?? const []),
        tekrar: const Duration(seconds: 10),
        bitince: () => _salonAkisi = null,
      );

  static Stream<List<Map<String, dynamic>>>? _salonAkisi;
  static final Map<String, Stream<Map<String, dynamic>?>> _odaAkislari = {};

  static List<Map<String, dynamic>> _odaListesiniSuz(List<dynamic> ham) {
    final sonuc = <Map<String, dynamic>>[];
    for (final oda in ham.whereType<Map>()) {
      final veri = Map<String, dynamic>.from(oda);
      final durum = veri['status'] as String? ?? 'waiting';
      if (veri['roomName'] is String &&
          veri['regionIndex'] is num &&
          (veri['visibility'] as String? ?? 'public') == 'public' &&
          (durum == 'waiting' || durum == 'ready') &&
          _odaSahibiAktifMi(veri)) {
        sonuc.add(veri);
      }
    }
    sonuc.sort(
      (a, b) => (b['updatedAt'] as String? ?? '').compareTo(
        a['updatedAt'] as String? ?? '',
      ),
    );
    return sonuc;
  }

  /// Sunucuya WebSocket açar, her mesajı [donustur] ile akışa verir. Bağlantı
  /// koparsa iki saniye sonra yeniden bağlanır. [tekrar] verilirse son değer bu
  /// aralıkla yeniden yayımlanır; ekrandaki süre ve canlılık kontrolleri
  /// sunucudan yeni mesaj gelmese de tazelenir.
  static Stream<T> _canliAkis<T>(
    String yol,
    T Function(dynamic) donustur, {
    Duration? tekrar,
    void Function()? bitince,
  }) {
    late StreamController<T> kontrol;
    WebSocketChannel? kanal;
    Timer? ping;
    Timer? tekrarZamani;
    Timer? yenidenZamani;
    var kapandi = false;
    var sonVar = false;
    late T son;

    void yenidenBaglan(void Function() baglan) {
      ping?.cancel();
      kanal = null;
      if (kapandi) return;
      yenidenZamani?.cancel();
      yenidenZamani = Timer(const Duration(seconds: 2), baglan);
    }

    Future<void> baglan() async {
      if (kapandi) return;
      try {
        await baslat();
        final adres = Uri.parse(
          '${_sunucu.replaceFirst('http', 'ws')}/$yol'
          '?belirtec=${Uri.encodeQueryComponent(_kimlikBelirteci ?? '')}',
        );
        final yeni = agSoketiAc(adres);
        kanal = yeni;
        await yeni.ready;
        if (kapandi) {
          await yeni.sink.close();
          return;
        }
        ping?.cancel();
        ping = Timer.periodic(const Duration(seconds: 40), (_) {
          try {
            yeni.sink.add('ping');
          } catch (_) {}
        });
        yeni.stream.listen(
          (mesaj) {
            if (mesaj == 'pong' || kontrol.isClosed) return;
            final deger = donustur(jsonDecode(mesaj as String));
            son = deger;
            sonVar = true;
            kontrol.add(deger);
          },
          onError: (_) => yenidenBaglan(baglan),
          onDone: () => yenidenBaglan(baglan),
          cancelOnError: true,
        );
      } catch (_) {
        yenidenBaglan(baglan);
      }
    }

    kontrol = StreamController<T>.broadcast(
      onListen: () {
        kapandi = false;
        unawaited(baglan());
        if (tekrar != null) {
          tekrarZamani = Timer.periodic(tekrar, (_) {
            if (sonVar && !kontrol.isClosed) kontrol.add(son);
          });
        }
      },
      onCancel: () {
        kapandi = true;
        ping?.cancel();
        tekrarZamani?.cancel();
        yenidenZamani?.cancel();
        unawaited(kanal?.sink.close());
        kanal = null;
        bitince?.call();
      },
    );
    // Sonradan dinlemeye başlayan ekran son durumu beklemeden alır.
    return Stream<T>.multi((dinleyici) {
      if (sonVar) dinleyici.add(son);
      final abone = kontrol.stream.listen(
        dinleyici.add,
        onError: dinleyici.addError,
        onDone: dinleyici.close,
      );
      dinleyici.onCancel = abone.cancel;
    });
  }

  static bool _odaSahibiAktifMi(Map<String, dynamic> oda) {
    final sonGorulme = DateTime.tryParse(oda['activeAt'] as String? ?? '');
    if (sonGorulme == null) return false;
    final gecenSure = DateTime.now().toUtc().difference(sonGorulme.toUtc());
    return gecenSure >= const Duration(seconds: -30) &&
        gecenSure <= const Duration(seconds: 45);
  }

  static Future<Map<String, dynamic>?> odaKoduylaBul(String kod) async {
    final temizKod = kod.trim().toUpperCase();
    if (temizKod.isEmpty) return null;
    await baslat();
    final cevap = await _guvenliOku(
      () => _yetkiliIstek(
        () => agIstemcisi.get(
          Uri.parse('$_sunucu/odalar/kod/${Uri.encodeComponent(temizKod)}'),
          headers: _basliklar,
        ),
      ),
    );
    if (cevap.statusCode == 404) return null;
    if (cevap.statusCode != 200) {
      throw StateError('Oda kodu okunamadı (${cevap.statusCode}).');
    }
    final veri = Map<String, dynamic>.from(jsonDecode(cevap.body) as Map);
    if (!_odaSahibiAktifMi(veri)) return null;
    final durum = veri['status'] as String? ?? 'waiting';
    if (durum != 'waiting' && durum != 'ready') return null;
    return veri;
  }

  static Future<String> odaOlustur(
    SanalMasa masa, {
    required String odaAdi,
    required bool ozel,
  }) async {
    await baslat();
    final id =
        'oda_${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}_${Random().nextInt(1 << 20).toRadixString(36)}';
    final kod = ozel ? _odaKoduUret() : '';
    final oyuncu = _insanOyuncu(0);
    await _yaz(id, {
      'roomName': odaAdi.trim(),
      'tableName': masa.ad,
      'subject': seciliDers.value.name,
      'topic': seciliKonu.value,
      'regionIndex': sanalMasalar.indexOf(masa),
      'entryFee': masa.giris,
      'visibility': ozel ? 'private' : 'public',
      'joinCode': kod,
      'ownerId': _uid,
      'players': [oyuncu],
      'playerIds': [_uid],
      'status': 'waiting',
      'capacity': 4,
      'createdAt': _zaman(),
      'updatedAt': _zaman(),
      'activeAt': _zaman(),
      'lastMessage': 'Oda kuruldu. Yönetici oyunu başlatabilir.',
    }, null);
    return id;
  }

  /// Oda sahibinin canlılığını sunucuda yeniler; terk edilmiş odalar listede
  /// en geç bir dakika içinde kaybolur.
  static Future<void> odaVarliginiYenile(String odaId) async {
    if (!oturumAcik || _uid == null) return;
    final cevap = await _yetkiliIstek(
      () => agIstemcisi.post(
        Uri.parse('$_sunucu/oda/$odaId/aktif'),
        headers: _basliklar,
      ),
    );
    if (cevap.statusCode < 200 || cevap.statusCode >= 300) {
      throw StateError('Oda etkinliği yenilenemedi (${cevap.statusCode}).');
    }
  }

  static Future<void> odayaKatil(String odaId, {String? odaKodu}) async {
    await _degistir(odaId, (veri) {
      if (veri == null) throw StateError('Oda artık açık değil.');
      if (!_odaSahibiAktifMi(veri)) {
        throw StateError('Oda sahibi artık çevrimiçi değil.');
      }
      final durum = veri['status'] as String? ?? 'waiting';
      if (durum != 'waiting' && durum != 'ready') {
        throw StateError('Bu oda için oyun zaten başladı.');
      }
      final ozel = (veri['visibility'] as String? ?? 'public') == 'private';
      if (ozel &&
          (veri['joinCode'] as String? ?? '') != odaKodu?.toUpperCase()) {
        throw StateError('Oda kodu doğru değil.');
      }
      final mevcut = oyuncular(veri);
      if (mevcut.any((oyuncu) => oyuncu['id'] == _uid)) return veri;
      if (mevcut.length >= 4) throw StateError('Bu oda dolu.');
      final yeniListe = [...mevcut, _insanOyuncu(mevcut.length)];
      return <String, dynamic>{
        ...veri,
        'players': yeniListe,
        'playerIds': yeniListe.map((oyuncu) => oyuncu['id']).toList(),
        'status': yeniListe.length == 4 ? 'ready' : 'waiting',
        'updatedAt': _zaman(),
        'lastMessage': '$_benimAdim odaya katıldı.',
      };
    });
  }

  static Future<void> odadanAyril(String odaId) async {
    if (!oturumAcik) return;
    await _degistir(odaId, (veri) {
      if (veri == null || veri['status'] == 'playing') return veri;
      final kalan = oyuncular(
        veri,
      ).where((oyuncu) => oyuncu['id'] != _uid).toList();
      if (kalan.isEmpty) return null;
      final sirali = <Map<String, dynamic>>[];
      for (var i = 0; i < kalan.length; i++) {
        sirali.add({...kalan[i], 'seat': i});
      }
      return <String, dynamic>{
        ...veri,
        'players': sirali,
        'playerIds': sirali.map((oyuncu) => oyuncu['id']).toList(),
        'ownerId': veri['ownerId'] == _uid
            ? sirali.first['id']
            : veri['ownerId'],
        'status': sirali.length == 4 ? 'ready' : 'waiting',
        'updatedAt': _zaman(),
      };
    });
  }

  static List<Map<String, dynamic>> oyuncular(Map<String, dynamic>? veri) {
    final ham = veri?['players'];
    if (ham is! List) return const [];
    return ham
        .whereType<Map>()
        .map((oyuncu) => Map<String, dynamic>.from(oyuncu))
        .toList()
      ..sort(
        (a, b) =>
            ((a['seat'] as num?) ?? 0).compareTo((b['seat'] as num?) ?? 0),
      );
  }

  static bool benOturuyorum(Map<String, dynamic>? veri) =>
      _uid != null && oyuncular(veri).any((oyuncu) => oyuncu['id'] == _uid);

  static String durumMetni(String durum) {
    switch (durum) {
      case 'ready':
        return '4 kişi hazır';
      case 'playing':
        return 'Oyun sürüyor';
      case 'finished':
        return 'El bitti';
      default:
        return 'Canlı açık';
    }
  }

  static String oyuncuAdi(String uid) =>
      'Oyuncu ${uid.substring(0, 4).toUpperCase()}';

  /// Profilde ad varsa çevrimiçi masada o görünür.
  static String get _benimAdim {
    final ad = profil.value.ad.trim();
    return ad.isEmpty ? oyuncuAdi(_uid!) : ad;
  }

  static Future<String> masayaKatil(SanalMasa masa) async {
    await baslat();
    final odaId = oda(masa).id;
    await _degistir(odaId, (veri) {
      final mevcut = oyuncular(veri);
      if (mevcut.any((oyuncu) => oyuncu['id'] == _uid)) return veri!;
      if (mevcut.length >= 4) throw StateError('Bu canlı masa dolu.');
      final yeniOyuncu = <String, dynamic>{
        'id': _uid,
        'name': _benimAdim,
        'avatar': profil.value.avatar,
        'color': profil.value.renk,
        'seat': mevcut.length,
        'hand': <String>[],
        'correct': <String>[],
        'points': 0,
        'opened': false,
        'canOpen': false,
      };
      final yeniListe = [...mevcut, yeniOyuncu];
      return <String, dynamic>{
        ...?veri,
        'tableName': masa.ad,
        'subject': veri?['subject'] ?? seciliDers.value.name,
        'topic': veri == null ? seciliKonu.value : veri['topic'],
        'ownerId': veri?['ownerId'] ?? _uid,
        'players': yeniListe,
        'playerIds': yeniListe.map((oyuncu) => oyuncu['id']).toList(),
        'status': yeniListe.length == 4 ? 'ready' : 'waiting',
        'capacity': 4,
        'createdAt': veri?['createdAt'] ?? _zaman(),
        'updatedAt': _zaman(),
      };
    });
    return odaId;
  }

  static Future<void> ayril(SanalMasa masa) async {
    if (!oturumAcik) return;
    final odaId = oda(masa).id;
    await _degistir(odaId, (veri) {
      if (veri == null || veri['status'] != 'waiting') return veri;
      final kalan = oyuncular(
        veri,
      ).where((oyuncu) => oyuncu['id'] != _uid).toList();
      if (kalan.isEmpty) return null;
      final sirali = <Map<String, dynamic>>[];
      for (var i = 0; i < kalan.length; i++) {
        sirali.add({...kalan[i], 'seat': i});
      }
      return <String, dynamic>{
        ...veri,
        'players': sirali,
        'playerIds': sirali.map((oyuncu) => oyuncu['id']).toList(),
        'ownerId': veri['ownerId'] == _uid
            ? sirali.first['id']
            : veri['ownerId'],
        'status': 'waiting',
        'updatedAt': _zaman(),
      };
    });
  }

  static Map<String, dynamic> _insanOyuncu(int koltuk) => <String, dynamic>{
    'id': _uid,
    'name': _benimAdim,
    'avatar': profil.value.avatar,
    'color': profil.value.renk,
    'seat': koltuk,
    'bot': false,
    'coins': atlasJetonu.value,
    'hand': <String>[],
    'correct': <String>[],
    'points': 0,
    'opened': false,
    'canOpen': false,
  };

  static String _odaKoduUret() {
    const harfler = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final rastgele = Random();
    return List<String>.generate(
      6,
      (_) => harfler[rastgele.nextInt(harfler.length)],
    ).join();
  }

  static Future<void> kaybederekAyril(SanalMasa masa) =>
      odadanKaybederekAyril(oda(masa).id);

  static Future<void> odadanKaybederekAyril(String odaId) async {
    if (!oturumAcik) return;
    await _degistir(odaId, (veri) {
      if (veri == null || veri['status'] != 'playing') return veri;
      final liste = oyuncular(veri);
      final benIndex = liste.indexWhere((oyuncu) => oyuncu['id'] == _uid);
      if (benIndex < 0) return veri;
      final rakipler = liste.where((oyuncu) => oyuncu['id'] != _uid).toList()
        ..sort((a, b) {
          final aDogru = (a['correct'] as List? ?? const []).length;
          final bDogru = (b['correct'] as List? ?? const []).length;
          final fark = bDogru.compareTo(aDogru);
          return fark == 0
              ? ((b['points'] as num?) ?? 0).compareTo(
                  (a['points'] as num?) ?? 0,
                )
              : fark;
        });
      if (rakipler.isEmpty) return veri;
      final kazanan = rakipler.first;
      return <String, dynamic>{
        ...veri,
        'status': 'finished',
        'phase': 'finished',
        'winnerId': kazanan['id'],
        'forfeitedId': _uid,
        'lastMessage':
            '${liste[benIndex]['name']} masadan ayrıldı. ${kazanan['name']} eli kazandı.',
        'updatedAt': _zaman(),
      };
    });
  }

  static Future<void> oyunuBaslat(SanalMasa masa) =>
      _oyunuBaslat(oda(masa).id, masa);

  static Future<void> oyunuBaslatOda(String odaId, SanalMasa masa) =>
      _oyunuBaslat(odaId, masa);

  static Future<void> _oyunuBaslat(String odaId, SanalMasa masa) async {
    await _degistir(odaId, (veri) {
      if (veri == null || veri['ownerId'] != _uid) {
        throw StateError('Yalnızca masa sahibi oyunu başlatabilir.');
      }
      final hamOyuncular = oyuncular(veri);
      if (hamOyuncular.isEmpty)
        throw StateError('Başlamak için en az bir oyuncu gerekli.');
      final baslangicOyuncular = List<Map<String, dynamic>>.from(hamOyuncular);
      while (baslangicOyuncular.length < 4) {
        final sira = baslangicOyuncular.length;
        baslangicOyuncular.add({
          'id': 'bot_${odaId}_$sira',
          'name': 'Robot ${sira}',
          'seat': sira,
          'bot': true,
          'hand': <String>[],
          'correct': <String>[],
          'points': 0,
          'opened': false,
          'canOpen': false,
        });
      }
      final deste = yeniDeste(
        Random(),
        masa: masa,
        ders: dersAdindan(veri['subject'] as String?),
        konu: veri['topic'] as String?,
      ).map((kart) => kart.id).toList();
      var konum = 0;
      final hazirOyuncular = <Map<String, dynamic>>[];
      for (var i = 0; i < baslangicOyuncular.length; i++) {
        final el = deste.sublist(konum, konum + okeyElTasSayisi);
        konum += okeyElTasSayisi;
        hazirOyuncular.add({
          ...baslangicOyuncular[i],
          'seat': i,
          'hand': el,
          'correct': <String>[],
          'points': 0,
          'opened': false,
          'canOpen': false,
        });
      }
      return <String, dynamic>{
        ...veri,
        'players': hazirOyuncular,
        'status': 'playing',
        // Oyuncu ayrıca taş çekmez. Cevaplanan taşın yeri aynı işlemde
        // desteden otomatik tamamlanır.
        'flowVersion': 4,
        'phase': 'answer',
        'activeSeat': 0,
        'questionId': _soruId(hazirOyuncular, 0),
        'drawnTileId': null,
        'deck': deste.sublist(konum),
        'discard': <String>[],
        'winnerId': null,
        'turnDueAt': _siraIcinZaman(hazirOyuncular, 0),
        'botDueAt': _robotIcinZaman(hazirOyuncular, 0),
        'lastMessage': 'Sıra sende. Cevap taşını kutuya sürükle.',
        'updatedAt': _zaman(),
      };
    });
  }

  /// Açık kalmış eski çevrimiçi odaları, masa düzenine ve eldeki taşlara
  /// dokunmadan güncel çek -> cevapla akışına taşır.
  static Future<void> akisiGuncelleOda(String odaId) async {
    await _degistir(odaId, (veri) {
      if (veri == null || veri['status'] != 'playing') return veri;
      final surum = (veri['flowVersion'] as num?)?.toInt() ?? 0;
      if (surum >= 4) return veri;
      final liste = oyuncular(veri);
      if (liste.isEmpty) return veri;
      final aktif = (veri['activeSeat'] as num?)?.toInt() ?? 0;
      final kenar = List<String>.from(veri['discard'] as List? ?? const []);
      if (kenar.length > 3) kenar.removeRange(0, kenar.length - 3);
      return <String, dynamic>{
        ...veri,
        'flowVersion': 4,
        'phase': 'answer',
        'questionId': _soruId(liste, aktif),
        'drawnTileId': null,
        'discard': kenar,
        'turnDueAt': _siraIcinZaman(liste, aktif),
        'botDueAt': _robotIcinZaman(liste, aktif),
        'lastMessage':
            'Masa güncellendi. Cevaplanan taş otomatik tamamlanacak.',
        'updatedAt': _zaman(),
      };
    });
  }

  static Future<void> cevapla(SanalMasa masa, String secilenKartId) =>
      cevaplaOda(oda(masa).id, secilenKartId);

  /// Her tur okeydeki gibi önce desteden bir taş alınır. Kenardan taş alma
  /// ve elle taş atma yoktur; cevap sonucu taşın kaderini belirler.
  static Future<void> destedenCekOda(String odaId) async {
    await _degistir(odaId, (veri) {
      if (veri == null ||
          veri['status'] != 'playing' ||
          veri['phase'] != 'draw') {
        return veri;
      }
      final liste = oyuncular(veri);
      final aktif = (veri['activeSeat'] as num?)?.toInt() ?? 0;
      final benIndex = liste.indexWhere((oyuncu) => oyuncu['id'] == _uid);
      if (benIndex < 0 || (liste[benIndex]['seat'] as num?)?.toInt() != aktif) {
        return veri;
      }
      final deste = List<String>.from(veri['deck'] as List? ?? const []);
      if (deste.isEmpty) {
        final kazanan = _puanLideri(liste);
        return <String, dynamic>{
          ...veri,
          'status': 'finished',
          'phase': 'finished',
          'winnerId': kazanan['id'],
          'turnDueAt': null,
          'botDueAt': null,
          'lastMessage': 'Ortadaki deste tükendi. El sona erdi.',
          'updatedAt': _zaman(),
        };
      }
      final el = List<String>.from(
        liste[benIndex]['hand'] as List? ?? const [],
      );
      final cekilen = deste.removeLast();
      el.add(cekilen);
      liste[benIndex]['hand'] = el;
      return <String, dynamic>{
        ...veri,
        'players': liste,
        'deck': deste,
        'phase': 'answer',
        // Tur başında seçilen soru taş çekildikten sonra aynı kalır.
        'questionId': veri['questionId'] ?? _soruId(liste, aktif),
        'drawnTileId': cekilen,
        'lastMessage': 'Taş çekildi. Cevap taşını üst kutuya sürükle.',
        'updatedAt': _zaman(),
      };
    });
  }

  static Future<void> cevaplaOda(String odaId, String secilenKartId) async {
    await _degistir(odaId, (veri) {
      if (veri == null ||
          veri['status'] != 'playing' ||
          veri['phase'] != 'answer')
        return veri;
      final liste = oyuncular(veri);
      final aktif = (veri['activeSeat'] as num?)?.toInt() ?? 0;
      final benIndex = liste.indexWhere((oyuncu) => oyuncu['id'] == _uid);
      if (benIndex < 0 || (liste[benIndex]['seat'] as num?)?.toInt() != aktif)
        return veri;
      final el = List<String>.from(
        liste[benIndex]['hand'] as List? ?? const [],
      );
      final deste = List<String>.from(veri['deck'] as List? ?? const []);
      if (!el.contains(secilenKartId)) return veri;
      if (secilenKartId != veri['questionId']) {
        el.remove(secilenKartId);
        eliOtomatikTamamla(el, deste);
        liste[benIndex]['hand'] = el;
        final kenar = List<String>.from(veri['discard'] as List? ?? const [])
          ..add(secilenKartId);
        if (kenar.length > 3) kenar.removeRange(0, kenar.length - 3);
        if (deste.isEmpty) {
          return <String, dynamic>{
            ...veri,
            'players': liste,
            'deck': deste,
            'discard': kenar,
            'status': 'finished',
            'phase': 'finished',
            'winnerId': _puanLideri(liste)['id'],
            'turnDueAt': null,
            'botDueAt': null,
            'lastMessage': 'Ortadaki deste tükendi. El sona erdi.',
            'updatedAt': _zaman(),
          };
        }
        final sonraki = _sonrakiKoltuk(liste, aktif);
        return <String, dynamic>{
          ...veri,
          'players': liste,
          'deck': deste,
          'discard': kenar,
          'activeSeat': sonraki,
          'phase': 'answer',
          'questionId': _soruId(liste, sonraki),
          'drawnTileId': null,
          'turnDueAt': _siraIcinZaman(liste, sonraki),
          'botDueAt': _robotIcinZaman(liste, sonraki),
          'lastMessage':
              '${liste[benIndex]['name']} yanlış taşı attı. Sıra sağdaki oyuncuya geçti.',
          'updatedAt': _zaman(),
        };
      }
      final dogrular = List<String>.from(
        liste[benIndex]['correct'] as List? ?? const [],
      );
      el.remove(secilenKartId);
      eliOtomatikTamamla(el, deste);
      dogrular.add(secilenKartId);
      liste[benIndex]['hand'] = el;
      liste[benIndex]['correct'] = dogrular;
      liste[benIndex]['points'] = dogrular.length * 100;
      if (dogrular.length >= bitisDogru) {
        liste[benIndex]['opened'] = true;
        return <String, dynamic>{
          ...veri,
          'players': liste,
          'deck': deste,
          'status': 'finished',
          'winnerId': _uid,
          'turnDueAt': null,
          'botDueAt': null,
          'lastMessage': '${liste[benIndex]['name']} 16 doğru ile eli bitirdi!',
          'updatedAt': _zaman(),
        };
      }
      if (deste.isEmpty) {
        return <String, dynamic>{
          ...veri,
          'players': liste,
          'deck': deste,
          'status': 'finished',
          'phase': 'finished',
          'winnerId': _puanLideri(liste)['id'],
          'turnDueAt': null,
          'botDueAt': null,
          'lastMessage': 'Ortadaki deste tükendi. El sona erdi.',
          'updatedAt': _zaman(),
        };
      }
      if (dogrular.length >= acmaDogru && liste[benIndex]['opened'] != true) {
        liste[benIndex]['canOpen'] = true;
        return <String, dynamic>{
          ...veri,
          'players': liste,
          'deck': deste,
          'phase': 'open',
          'lastMessage': '10 doğru tamamlandı. Elini açabilirsin.',
          'updatedAt': _zaman(),
        };
      }
      final sonraki = _sonrakiKoltuk(liste, aktif);
      return <String, dynamic>{
        ...veri,
        'players': liste,
        'deck': deste,
        'phase': 'answer',
        'activeSeat': sonraki,
        'questionId': _soruId(liste, sonraki),
        'drawnTileId': null,
        'turnDueAt': _siraIcinZaman(liste, sonraki),
        'botDueAt': _robotIcinZaman(liste, sonraki),
        'lastMessage':
            '${liste[benIndex]['name']} doğru taşı işledi. Sıra sağdaki oyuncuya geçti.',
        'updatedAt': _zaman(),
      };
    });
  }

  static Future<void> eliniAc(SanalMasa masa) => eliniAcOda(oda(masa).id);

  static Future<void> eliniAcOda(String odaId) async {
    await _degistir(odaId, (veri) {
      if (veri == null || veri['phase'] != 'open') return veri;
      final liste = oyuncular(veri);
      final aktif = (veri['activeSeat'] as num?)?.toInt() ?? 0;
      final benIndex = liste.indexWhere((oyuncu) => oyuncu['id'] == _uid);
      if (benIndex < 0 ||
          (liste[benIndex]['seat'] as num?)?.toInt() != aktif ||
          liste[benIndex]['canOpen'] != true)
        return veri;
      liste[benIndex]['canOpen'] = false;
      liste[benIndex]['opened'] = true;
      final sonraki = _sonrakiKoltuk(liste, aktif);
      return <String, dynamic>{
        ...veri,
        'players': liste,
        'phase': 'answer',
        'activeSeat': sonraki,
        'questionId': _soruId(liste, sonraki),
        'drawnTileId': null,
        'turnDueAt': _siraIcinZaman(liste, sonraki),
        'botDueAt': _robotIcinZaman(liste, sonraki),
        'lastMessage':
            '${liste[benIndex]['name']} elini açtı. Sıra sağdaki oyuncuya geçti.',
        'updatedAt': _zaman(),
      };
    });
  }

  static Future<void> tasAt(SanalMasa masa, String kartId) =>
      tasAtOda(oda(masa).id, kartId);

  static Future<void> tasAtOda(String odaId, String kartId) async {
    await _degistir(odaId, (veri) {
      if (veri == null || veri['phase'] != 'discard') return veri;
      final liste = oyuncular(veri);
      final aktif = (veri['activeSeat'] as num?)?.toInt() ?? 0;
      final benIndex = liste.indexWhere((oyuncu) => oyuncu['id'] == _uid);
      if (benIndex < 0 || (liste[benIndex]['seat'] as num?)?.toInt() != aktif)
        return veri;
      final el = List<String>.from(
        liste[benIndex]['hand'] as List? ?? const [],
      );
      if (!el.remove(kartId)) return veri;
      final deste = List<String>.from(veri['deck'] as List? ?? const []);
      while (el.length < okeyElTasSayisi && deste.isNotEmpty) {
        el.add(deste.removeLast());
      }
      liste[benIndex]['hand'] = el;
      final kenar = List<String>.from(veri['discard'] as List? ?? const [])
        ..add(kartId);
      if (kenar.length > 8) kenar.removeAt(0);
      if (deste.isEmpty) {
        final kazanan = _puanLideri(liste);
        return <String, dynamic>{
          ...veri,
          'players': liste,
          'deck': deste,
          'discard': kenar,
          'status': 'finished',
          'winnerId': kazanan['id'],
          'turnDueAt': null,
          'botDueAt': null,
          'lastMessage': 'Ortada taş kalmadı. El sona erdi.',
          'updatedAt': _zaman(),
        };
      }
      final sonraki = _sonrakiKoltuk(liste, aktif);
      return <String, dynamic>{
        ...veri,
        'players': liste,
        'deck': deste,
        'discard': kenar,
        'phase': 'answer',
        'activeSeat': sonraki,
        'questionId': _soruId(liste, sonraki),
        'turnDueAt': _siraIcinZaman(liste, sonraki),
        'botDueAt': _robotIcinZaman(liste, sonraki),
        'lastMessage': '${liste[benIndex]['name']} taşı attı. Sıra değişti.',
        'updatedAt': _zaman(),
      };
    });
  }

  static Future<void> sureDolduOda(String odaId) async {
    await _degistir(odaId, (veri) {
      if (veri == null || veri['status'] != 'playing') return veri;
      final asama = veri['phase'] as String? ?? 'answer';
      if (asama != 'draw' && asama != 'answer' && asama != 'open') {
        return veri;
      }
      final bitis = DateTime.tryParse(veri['turnDueAt'] as String? ?? '');
      if (bitis == null || bitis.isAfter(DateTime.now().toUtc())) return veri;

      final liste = oyuncular(veri);
      if (liste.isEmpty) return veri;
      final aktif = (veri['activeSeat'] as num?)?.toInt() ?? 0;
      final aktifIndeksi = liste.indexWhere(
        (oyuncu) => (oyuncu['seat'] as num?)?.toInt() == aktif,
      );
      if (aktifIndeksi < 0) return veri;

      final aktifOyuncu = liste[aktifIndeksi];
      final deste = List<String>.from(veri['deck'] as List? ?? const []);
      final kenar = List<String>.from(veri['discard'] as List? ?? const []);
      if (asama == 'answer') {
        final el = List<String>.from(aktifOyuncu['hand'] as List? ?? const []);
        final cekilen = veri['drawnTileId'] as String?;
        if (cekilen != null && el.remove(cekilen)) {
          kenar.add(cekilen);
        } else if (el.isNotEmpty) {
          kenar.add(el.removeLast());
        }
        eliOtomatikTamamla(el, deste);
        aktifOyuncu['hand'] = el;
      }
      if (asama == 'open') aktifOyuncu['canOpen'] = false;
      if (kenar.length > 3) kenar.removeRange(0, kenar.length - 3);

      if (deste.isEmpty && asama != 'draw') {
        final kazanan = _puanLideri(liste);
        return <String, dynamic>{
          ...veri,
          'players': liste,
          'deck': deste,
          'discard': kenar,
          'status': 'finished',
          'winnerId': kazanan['id'],
          'turnDueAt': null,
          'botDueAt': null,
          'lastMessage': 'Süre doldu ve ortada taş kalmadı. El sona erdi.',
          'updatedAt': _zaman(),
        };
      }

      final sonraki = _sonrakiKoltuk(liste, aktif);
      return <String, dynamic>{
        ...veri,
        'players': liste,
        'deck': deste,
        'discard': kenar,
        'phase': 'answer',
        'activeSeat': sonraki,
        'questionId': _soruId(liste, sonraki),
        'drawnTileId': null,
        'turnDueAt': _siraIcinZaman(liste, sonraki),
        'botDueAt': _robotIcinZaman(liste, sonraki),
        'lastMessage': '${aktifOyuncu['name']} için süre doldu. Sıra değişti.',
        'updatedAt': _zaman(),
      };
    });
  }

  static Future<void> suresiYoksaBaslatOda(String odaId) async {
    await _degistir(odaId, (veri) {
      if (veri == null || veri['status'] != 'playing') return veri;
      if (veri['turnDueAt'] is String &&
          (veri['turnDueAt'] as String).isNotEmpty) {
        return veri;
      }
      final asama = veri['phase'] as String? ?? 'answer';
      if (asama != 'draw' && asama != 'answer' && asama != 'open') {
        return veri;
      }
      final liste = oyuncular(veri);
      if (liste.isEmpty) return veri;
      final aktif = (veri['activeSeat'] as num?)?.toInt() ?? 0;
      return <String, dynamic>{
        ...veri,
        'turnDueAt': _siraIcinZaman(liste, aktif),
        'botDueAt': _robotIcinZaman(liste, aktif),
        'lastMessage':
            '${veri['lastMessage'] ?? 'Oyun sürüyor.'} Süre başlatıldı.',
        'updatedAt': _zaman(),
      };
    });
  }

  static Future<void> robotHamlesi(String odaId) async {
    await _degistir(odaId, (veri) {
      final asama = veri?['phase'] as String?;
      if (veri == null ||
          veri['status'] != 'playing' ||
          (asama != 'draw' && asama != 'answer')) {
        return veri;
      }
      final liste = oyuncular(veri);
      final aktif = (veri['activeSeat'] as num?)?.toInt() ?? 0;
      final robotIndeksi = liste.indexWhere(
        (oyuncu) => (oyuncu['seat'] as num?)?.toInt() == aktif,
      );
      if (robotIndeksi < 0 || liste[robotIndeksi]['bot'] != true) return veri;
      final hedefZaman = DateTime.tryParse(veri['botDueAt'] as String? ?? '');
      if (hedefZaman != null && hedefZaman.isAfter(DateTime.now().toUtc())) {
        return veri;
      }
      final robot = liste[robotIndeksi];
      final el = List<String>.from(robot['hand'] as List? ?? const []);
      final deste = List<String>.from(veri['deck'] as List? ?? const []);
      final rastgele = Random(DateTime.now().microsecondsSinceEpoch + aktif);
      String? soruId = veri['questionId'] as String?;

      // Robot da soruyu 10 saniye inceler. Ayrı taş çekmez; kullandığı taşın
      // boşluğu hamle tamamlanırken otomatik doldurulur.
      soruId ??= el.isEmpty ? null : el[rastgele.nextInt(el.length)];
      if (soruId == null || !el.contains(soruId)) return veri;

      final dogruBilir = rastgele.nextInt(100) < 62;
      final kenar = List<String>.from(veri['discard'] as List? ?? const []);
      String mesaj;
      if (dogruBilir) {
        el.remove(soruId);
        final dogrular = List<String>.from(
          robot['correct'] as List? ?? const [],
        )..add(soruId);
        robot['correct'] = dogrular;
        robot['points'] = dogrular.length * 100;
        if (dogrular.length >= acmaDogru) robot['opened'] = true;
        if (dogrular.length >= bitisDogru) {
          robot['hand'] = el;
          return <String, dynamic>{
            ...veri,
            'players': liste,
            'deck': deste,
            'status': 'finished',
            'phase': 'finished',
            'winnerId': robot['id'],
            'turnDueAt': null,
            'botDueAt': null,
            'lastMessage': '${robot['name']} 16 doğru ile eli bitirdi!',
            'updatedAt': _zaman(),
          };
        }
        mesaj = '${robot['name']} doğru taşı üst ıstakasına işledi.';
      } else {
        final yanlis = el.firstWhere(
          (id) => id != soruId,
          orElse: () => soruId!,
        );
        el.remove(yanlis);
        kenar.add(yanlis);
        if (kenar.length > 3) kenar.removeRange(0, kenar.length - 3);
        mesaj = '${robot['name']} 10 saniye düşündü; yanlış taşı attı.';
      }
      eliOtomatikTamamla(el, deste);
      robot['hand'] = el;
      if (deste.isEmpty) {
        final kazanan = _puanLideri(liste);
        return <String, dynamic>{
          ...veri,
          'players': liste,
          'deck': deste,
          'discard': kenar,
          'status': 'finished',
          'phase': 'finished',
          'winnerId': kazanan['id'],
          'turnDueAt': null,
          'botDueAt': null,
          'lastMessage': 'Ortadaki deste tükendi. El sona erdi.',
          'updatedAt': _zaman(),
        };
      }
      final sonraki = _sonrakiKoltuk(liste, aktif);
      return <String, dynamic>{
        ...veri,
        'players': liste,
        'deck': deste,
        'discard': kenar,
        'phase': 'answer',
        'activeSeat': sonraki,
        'questionId': _soruId(liste, sonraki),
        'drawnTileId': null,
        'turnDueAt': _siraIcinZaman(liste, sonraki),
        'botDueAt': _robotIcinZaman(liste, sonraki),
        'lastMessage': '$mesaj Sıra sağdaki oyuncuya geçti.',
        'updatedAt': _zaman(),
      };
    });
  }

  static Future<void> _degistir(
    String odaId,
    Map<String, dynamic>? Function(Map<String, dynamic>?) degisiklik,
  ) async {
    await baslat();
    for (var deneme = 0; deneme < 5; deneme++) {
      final onceki = await _oku(odaId);
      final sonraki = degisiklik(
        onceki == null ? null : Map<String, dynamic>.from(onceki),
      );
      if (sonraki == null) {
        if (onceki != null) await _sil(odaId);
        return;
      }
      try {
        await _yaz(odaId, sonraki, onceki?['_updateTime'] as String?);
        return;
      } on _MasaCakismasi {
        await Future<void>.delayed(Duration(milliseconds: 120 * (deneme + 1)));
      }
    }
    throw StateError('Başka bir hamleyle çakıştı, lütfen tekrar dene.');
  }

  static String? _soruId(List<Map<String, dynamic>> liste, int koltuk) {
    final oyuncu = liste.firstWhere(
      (item) => (item['seat'] as num?)?.toInt() == koltuk,
    );
    final el = List<String>.from(oyuncu['hand'] as List? ?? const []);
    if (el.isEmpty) return null;
    final onceki = oyuncu['lastQuestionId'] as String?;
    final adaylar = el.where((kartId) => kartId != onceki).toList();
    final havuz = adaylar.isEmpty ? el : adaylar;
    final soru =
        havuz[Random(
          DateTime.now().microsecondsSinceEpoch + koltuk,
        ).nextInt(havuz.length)];
    oyuncu['lastQuestionId'] = soru;
    return soru;
  }

  static int _sonrakiKoltuk(List<Map<String, dynamic>> liste, int aktif) =>
      (aktif - 1 + liste.length) % liste.length;

  static bool _robotMu(List<Map<String, dynamic>> liste, int koltuk) {
    final aday = liste.where(
      (oyuncu) => (oyuncu['seat'] as num?)?.toInt() == koltuk,
    );
    return aday.isNotEmpty && aday.first['bot'] == true;
  }

  static String _siraIcinZaman(List<Map<String, dynamic>> liste, int koltuk) {
    final sure = _robotMu(liste, koltuk) ? robotBeklemeSuresi : turSuresi;
    return DateTime.now()
        .toUtc()
        .add(Duration(seconds: sure))
        .toIso8601String();
  }

  static String? _robotIcinZaman(
    List<Map<String, dynamic>> liste,
    int koltuk,
  ) => _robotMu(liste, koltuk) ? _siraIcinZaman(liste, koltuk) : null;

  static Map<String, dynamic> _puanLideri(List<Map<String, dynamic>> liste) =>
      liste.reduce((enIyi, aday) {
        final enIyiPuan = (enIyi['points'] as num?)?.toInt() ?? 0;
        final adayPuan = (aday['points'] as num?)?.toInt() ?? 0;
        return adayPuan > enIyiPuan ? aday : enIyi;
      });

  /// Sunucu hatasını oyuncunun anlayacağı dile çevirir.
  static String hataMetni(Object? hata) {
    final metin = hata.toString();
    if (metin.contains('429') || metin.contains('1027')) {
      return 'Çevrimiçi sunucunun günlük kapasitesi doldu. Biraz sonra tekrar dene; bu sırada bilgisayarla oynayabilirsin.';
    }
    if (metin.contains('SocketException') ||
        metin.contains('ClientException')) {
      return 'İnternet bağlantısı kurulamadı. Bağlantını kontrol edip tekrar dene.';
    }
    return 'Odalar şu an yüklenemedi. Yeni oda kurabilirsin.';
  }

  static String _zaman() => DateTime.now().toUtc().toIso8601String();

  static Map<String, String> get _basliklar => {
    'Authorization': 'Bearer $_kimlikBelirteci',
    'Content-Type': 'application/json',
  };

  /// Odanın canlı akışı: sunucu her değişikliği WebSocket ile anında yollar.
  /// Son değer üç saniyede bir yeniden yayımlanır ki süre sayaçları ve robot
  /// zamanlaması yeni hamle beklemeden tazelensin.
  static Stream<Map<String, dynamic>?> _odaCanliAkisi(String odaId) =>
      _odaAkislari[odaId] ??= _canliAkis<Map<String, dynamic>?>(
        'oda/$odaId/canli',
        _durumuCoz,
        tekrar: const Duration(seconds: 3),
        bitince: () => _odaAkislari.remove(odaId),
      );

  static Map<String, dynamic>? _durumuCoz(dynamic ham) {
    if (ham is! Map) return null;
    final veri = Map<String, dynamic>.from(ham['veri'] as Map? ?? const {});
    veri['_updateTime'] = ham['surum'];
    return veri;
  }

  static Future<Map<String, dynamic>?> _oku(String odaId) async {
    await baslat();
    final cevap = await _guvenliOku(
      () => _yetkiliIstek(
        () => agIstemcisi.get(
          Uri.parse('$_sunucu/oda/$odaId'),
          headers: _basliklar,
        ),
      ),
    );
    if (cevap.statusCode == 404) return null;
    if (cevap.statusCode != 200) {
      throw StateError('Masa okunamadı (${cevap.statusCode}): ${cevap.body}');
    }
    return _durumuCoz(jsonDecode(cevap.body));
  }

  /// Odayı sürüm kontrolüyle yazar: [oncekiSurum] null ise oda yeni kurulur,
  /// değilse sunucudaki sürümle eşleşmelidir; eşleşmezse çakışma (409).
  static Future<void> _yaz(
    String odaId,
    Map<String, dynamic> veri,
    String? oncekiSurum,
  ) async {
    final alanlar = Map<String, dynamic>.from(veri)..remove('_updateTime');
    late final http.Response cevap;
    try {
      cevap = await _yetkiliIstek(
        () => agIstemcisi.put(
          Uri.parse('$_sunucu/oda/$odaId'),
          headers: _basliklar,
          body: jsonEncode({'veri': alanlar, 'onceki': oncekiSurum}),
        ),
      );
    } on http.ClientException {
      // Sunucu yazıyı kabul edip yanıt bağlantısı kesilmiş olabilir.
      final mevcut = await _oku(odaId);
      if (mevcut != null && mevcut['updatedAt'] == alanlar['updatedAt']) return;
      rethrow;
    }
    if (cevap.statusCode == 409) throw _MasaCakismasi();
    if (cevap.statusCode < 200 || cevap.statusCode >= 300) {
      throw StateError(
        'Hamle kaydedilemedi (${cevap.statusCode}): ${cevap.body}',
      );
    }
  }

  static Future<void> _sil(String odaId) async {
    final cevap = await _yetkiliIstek(
      () => agIstemcisi.delete(
        Uri.parse('$_sunucu/oda/$odaId'),
        headers: _basliklar,
      ),
    );
    if (cevap.statusCode != 200 &&
        cevap.statusCode != 204 &&
        cevap.statusCode != 404) {
      throw StateError('Masa kapatılamadı (${cevap.statusCode}).');
    }
  }
}

class OnlineBeklemeEkrani extends StatefulWidget {
  const OnlineBeklemeEkrani({
    super.key,
    required this.masa,
    required this.odaId,
    required this.jeton,
  });

  final SanalMasa masa;
  final String odaId;
  final ValueNotifier<int> jeton;

  @override
  State<OnlineBeklemeEkrani> createState() => _OnlineBeklemeEkraniState();
}

class _OnlineBeklemeEkraniState extends State<OnlineBeklemeEkrani> {
  bool _ayrildi = false;
  bool _baslatiliyor = false;
  bool _botSecenegiSoruldu = false;
  // Oyun başladığında masaya bir kez kendiliğinden geçilir; oyundan bekleme
  // ekranına dönen oyuncu yeniden itilmez, "Masaya geç" ile tekrar girebilir.
  bool _masayaGecildi = false;
  String _sonDurum = 'waiting';
  Timer? _beklemeSayaci;
  Timer? _odaAktiflikSayaci;

  @override
  void initState() {
    super.initState();
    // Canlı akışa yeni veri gelmese bile 20 saniyelik bekleme kararını
    // zamanında gösterebilmek için yalnızca bekleme ekranını yeniler.
    _beklemeSayaci = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
    _odaAktiflikSayaci = Timer.periodic(const Duration(seconds: 15), (_) {
      unawaited(_odaAktifliginiYenile());
    });
  }

  Future<void> _odaAktifliginiYenile() async {
    try {
      await OnlineMasaServisi.odaVarliginiYenile(widget.odaId);
    } catch (_) {
      // Geçici ağ hatasında sonraki periyodik yenileme tekrar dener.
    }
  }

  @override
  void dispose() {
    _beklemeSayaci?.cancel();
    _odaAktiflikSayaci?.cancel();
    super.dispose();
  }

  bool _botIcinBeklemeDoldu(Map<String, dynamic>? veri) {
    final olusma = DateTime.tryParse(veri?['createdAt'] as String? ?? '');
    if (olusma == null) return false;
    return DateTime.now().toUtc().difference(olusma.toUtc()).inSeconds >= 20;
  }

  Future<void> _botKarariniSor() async {
    final baslat = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xff2e1470),
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: const BorderSide(color: Color(0xffffc83d), width: 2),
        ),
        title: const Row(
          children: [
            Icon(Icons.smart_toy_rounded, color: Color(0xffffc83d)),
            SizedBox(width: 10),
            Text(
              'Oyuncular bekleniyor',
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w900,
              ),
            ),
          ],
        ),
        content: const Text(
          '20 saniye içinde masa dolmadı. Kalan koltukları robotlarla doldurup oyunu başlatmak ister misin?',
          style: TextStyle(color: Color(0xffe2dcff)),
        ),
        actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text(
              'Biraz daha bekle',
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          SizedBox(
            width: 220,
            child: ParlakDugme(
              renk: const Color(0xff22c55e),
              simge: Icons.play_arrow_rounded,
              yazi: 'ROBOTLARLA BAŞLAT',
              yukseklik: 42,
              onTap: () => Navigator.of(dialogContext).pop(true),
            ),
          ),
        ],
      ),
    );
    if (baslat == true && mounted) await _baslat();
  }

  Future<bool> _geriCik() async {
    if (!_ayrildi) {
      _ayrildi = true;
      // Oyun başlamadan çıkan oyuncunun giriş ücreti geri verilir.
      if (_sonDurum == 'waiting' || _sonDurum == 'ready') {
        widget.jeton.value += widget.masa.giris;
      }
      await OnlineMasaServisi.odadanAyril(widget.odaId);
    }
    return true;
  }

  Future<void> _baslat() async {
    setState(() => _baslatiliyor = true);
    try {
      await OnlineMasaServisi.oyunuBaslatOda(widget.odaId, widget.masa);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Oyun başlatılamadı: $error')));
      }
    } finally {
      if (mounted) setState(() => _baslatiliyor = false);
    }
  }

  void _masayaGit() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => masaTemasiyla(
          OnlineOyunEkrani(
            masa: widget.masa,
            odaId: widget.odaId,
            jeton: widget.jeton,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final referans = OnlineMasaServisi.odaKimligi(widget.odaId);
    return WillPopScope(
      onWillPop: _geriCik,
      child: Scaffold(
        backgroundColor: const Color(0xff2e1470),
        body: YarismaZemini(
          child: SafeArea(
            child: StreamBuilder<Map<String, dynamic>?>(
              stream: referans.snapshots(),
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return Center(
                    child: FilledButton.icon(
                      onPressed: () async {
                        if (await _geriCik() && context.mounted) {
                          Navigator.of(context).pop();
                        }
                      },
                      icon: const Icon(Icons.wifi_off_rounded),
                      label: const Text('Bağlantı kesildi • Salona dön'),
                    ),
                  );
                }
                final veri = snapshot.data;
                final oyuncular = OnlineMasaServisi.oyuncular(veri);
                final durum = veri?['status'] as String? ?? 'waiting';
                _sonDurum = durum;
                final benimId = OnlineMasaServisi.kullaniciId;
                final sahibiyim = veri?['ownerId'] == benimId;
                final botIcinHazir =
                    sahibiyim &&
                    (durum == 'waiting' || durum == 'ready') &&
                    oyuncular.isNotEmpty &&
                    oyuncular.length < 4 &&
                    _botIcinBeklemeDoldu(veri);
                if (durum == 'playing' && !_masayaGecildi) {
                  _masayaGecildi = true;
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted) _masayaGit();
                  });
                }
                if (botIcinHazir && !_botSecenegiSoruldu) {
                  _botSecenegiSoruldu = true;
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted) _botKarariniSor();
                  });
                }
                return Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          IconButton(
                            onPressed: () async {
                              if (await _geriCik() && context.mounted) {
                                Navigator.of(context).pop();
                              }
                            },
                            icon: const Icon(
                              Icons.arrow_back_rounded,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '${veri?['roomName'] ?? widget.masa.ad} • Canlı Masa',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 24,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                          ),
                          _JetonKutusu(jeton: widget.jeton.value),
                        ],
                      ),
                      const SizedBox(height: 20),
                      if (veri?['visibility'] == 'private')
                        Container(
                          width: double.infinity,
                          margin: const EdgeInsets.only(bottom: 10),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xff341b6e),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: const Color(0xffffc857)),
                          ),
                          child: Text(
                            'Özel oda kodu: ${veri?['joinCode'] ?? ''}',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: Color(0xffffdfa0),
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          vertical: 12,
                          horizontal: 18,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xff10286e),
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(color: const Color(0xffffc857)),
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.wifi_tethering_rounded,
                              color: Color(0xffbff5ea),
                            ),
                            const SizedBox(width: 9),
                            Text(
                              durum == 'playing'
                                  ? 'Oyun başladı. Masaya geçebilirsin.'
                                  : '${oyuncular.length}/4 oyuncu bağlı • ${OnlineMasaServisi.durumMetni(durum)}',
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const Spacer(),
                            if (durum == 'playing')
                              FilledButton.icon(
                                onPressed: _masayaGit,
                                icon: const Icon(Icons.play_arrow_rounded),
                                label: const Text('Masaya geç'),
                              )
                            else if (sahibiyim && oyuncular.length == 4)
                              FilledButton.icon(
                                onPressed: _baslatiliyor ? null : _baslat,
                                icon: const Icon(Icons.play_arrow_rounded),
                                label: Text(
                                  _baslatiliyor
                                      ? 'Hazırlanıyor...'
                                      : 'Oyunu başlat',
                                ),
                              )
                            else if (botIcinHazir)
                              FilledButton.icon(
                                onPressed: _baslatiliyor ? null : _baslat,
                                icon: const Icon(Icons.smart_toy_rounded),
                                label: Text(
                                  _baslatiliyor
                                      ? 'Hazırlanıyor...'
                                      : 'Robotlarla başlat',
                                ),
                              )
                            else if (sahibiyim && oyuncular.isNotEmpty)
                              const Text(
                                'Oyuncular için 20 sn bekleniyor',
                                style: TextStyle(
                                  color: Color(0xffd8c7ad),
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 22),
                      const Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          'Masadaki oyuncular',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 18,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Expanded(
                        child: GridView.builder(
                          itemCount: 4,
                          gridDelegate:
                              const SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: 2,
                                crossAxisSpacing: 14,
                                mainAxisSpacing: 14,
                                childAspectRatio: 2.6,
                              ),
                          itemBuilder: (context, index) {
                            final oyuncu = index < oyuncular.length
                                ? oyuncular[index]
                                : null;
                            return _OnlineOyuncuKutusu(
                              sira: index,
                              ad: oyuncu?['name'] as String?,
                              benim: oyuncu?['id'] == benimId,
                              robot: oyuncu?['bot'] == true,
                              yonetici: oyuncu?['id'] == veri?['ownerId'],
                            );
                          },
                        ),
                      ),
                      const Text(
                        'Tüm oyuncular aynı masayı ve sıra durumunu anlık görür.',
                        style: TextStyle(color: Color(0xffd8c7ad)),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _OnlineOyuncuKutusu extends StatelessWidget {
  const _OnlineOyuncuKutusu({
    required this.sira,
    this.ad,
    required this.benim,
    this.robot = false,
    this.yonetici = false,
  });
  final int sira;
  final String? ad;
  final bool benim;
  final bool robot;
  final bool yonetici;

  @override
  Widget build(BuildContext context) {
    final bagli = ad != null;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: bagli ? const Color(0xff4b3bd6) : const Color(0x33ffffff),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: benim ? const Color(0xffffd274) : const Color(0xff936cda),
        ),
      ),
      child: Row(
        children: [
          CircleAvatar(
            backgroundColor: bagli
                ? const Color(0xffffc857)
                : const Color(0xff592fbc),
            child: Icon(
              bagli
                  ? robot
                        ? Icons.smart_toy_rounded
                        : Icons.person_rounded
                  : Icons.person_outline_rounded,
              color: const Color(0xff231249),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              bagli
                  ? '${ad!}${robot
                        ? ' • Robot'
                        : yonetici
                        ? ' • Yönetici'
                        : benim
                        ? ' (Sen)'
                        : ''}'
                  : '${sira + 1}. koltuk boş',
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
          Icon(
            bagli ? Icons.wifi_rounded : Icons.hourglass_empty_rounded,
            color: const Color(0xfff5dfba),
          ),
        ],
      ),
    );
  }
}

class OnlineOyunEkrani extends StatefulWidget {
  const OnlineOyunEkrani({
    super.key,
    required this.masa,
    required this.odaId,
    required this.jeton,
  });
  final SanalMasa masa;
  final String odaId;
  final ValueNotifier<int> jeton;

  @override
  State<OnlineOyunEkrani> createState() => _OnlineOyunEkraniState();
}

class _OnlineOyunEkraniState extends State<OnlineOyunEkrani> {
  bool _islemde = false;
  bool _cikisYapiliyor = false;
  Timer? _robotZamanlayici;
  String? _planlananRobotZamani;

  @override
  void initState() {
    super.initState();
    unawaited(oyunMasasiTamEkranAc());
  }

  Future<void> _uygula(Future<void> Function() islem) async {
    if (_islemde) return;
    setState(() => _islemde = true);
    try {
      await islem();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Hamle işlenemedi: $error')));
      }
    } finally {
      if (mounted) setState(() => _islemde = false);
    }
  }

  void _masadanCik() {
    if (_cikisYapiliyor) return;
    _cikisYapiliyor = true;
    unawaited(oyunMasasiTamEkranKapat());
    unawaited(_kaybiBildir());
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _kaybiBildir() async {
    try {
      await OnlineMasaServisi.odadanKaybederekAyril(widget.odaId);
    } catch (_) {
      // Ã‡Ä±kÄ±ÅŸ Ã¶nceden yapÄ±ldÄ±; baÄŸlantÄ± hatasÄ± kullanÄ±cÄ±yÄ± masada tutmaz.
    }
  }

  void _robotuPlanla(
    Map<String, dynamic> veri,
    List<Map<String, dynamic>> oyuncular,
  ) {
    final aktifKoltuk = (veri['activeSeat'] as num?)?.toInt() ?? 0;
    final aktif = oyuncular.where(
      (oyuncu) => (oyuncu['seat'] as num?)?.toInt() == aktifKoltuk,
    );
    final zaman = veri['botDueAt'] as String?;
    if (aktif.isEmpty || aktif.first['bot'] != true || zaman == null) {
      _robotZamanlayici?.cancel();
      _robotZamanlayici = null;
      _planlananRobotZamani = null;
      return;
    }
    if (_planlananRobotZamani == zaman && _robotZamanlayici?.isActive == true) {
      return;
    }
    _robotZamanlayici?.cancel();
    _planlananRobotZamani = zaman;
    final hedef = DateTime.tryParse(zaman)?.toLocal() ?? DateTime.now();
    final gecikme = hedef.difference(DateTime.now());
    _robotZamanlayici = Timer(
      gecikme.isNegative ? Duration.zero : gecikme,
      () => _uygula(() => OnlineMasaServisi.robotHamlesi(widget.odaId)),
    );
  }

  @override
  void dispose() {
    _robotZamanlayici?.cancel();
    unawaited(oyunMasasiTamEkranKapat());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xff0d1939),
      body: StreamBuilder<Map<String, dynamic>?>(
        stream: OnlineMasaServisi.odaKimligi(widget.odaId).snapshots(),
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return _CanliBaglantiHatasi(
              hata: snapshot.error,
              onCikis: _masadanCik,
            );
          }
          final veri = snapshot.data;
          if (veri == null) {
            return const Center(
              child: Text(
                'Masa artık açık değil.',
                style: TextStyle(color: Colors.white),
              ),
            );
          }
          final oyuncular = OnlineMasaServisi.oyuncular(veri);
          final uid = OnlineMasaServisi.kullaniciId;
          final benIndex = oyuncular.indexWhere(
            (oyuncu) => oyuncu['id'] == uid,
          );
          if (benIndex < 0) {
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.person_search_rounded,
                    color: Color(0xffffd274),
                    size: 44,
                  ),
                  const SizedBox(height: 10),
                  const Text(
                    'Bu cihazdaki oturum, odadaki koltuğunla eşleşmiyor.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white),
                  ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.arrow_back_rounded),
                    label: const Text('Salona dön'),
                  ),
                ],
              ),
            );
          }
          final ben = oyuncular[benIndex];
          final aktifKoltuk = (veri['activeSeat'] as num?)?.toInt() ?? 0;
          final benimSiram = (ben['seat'] as num?)?.toInt() == aktifKoltuk;
          final asama = veri['phase'] as String? ?? 'answer';
          // Odanın ortak sorusu herkesin ekranında görünür. Eski bir oda
          // henüz soru kimliğini yazmadıysa aktif oyuncunun elinden güvenli
          // bir geçici soru gösterilir; "Masa hazırlanıyor" görünmez.
          final aktifOyuncular = oyuncular.where(
            (oyuncu) => (oyuncu['seat'] as num?)?.toInt() == aktifKoltuk,
          );
          final aktifEl = aktifOyuncular.isEmpty
              ? const <String>[]
              : List<String>.from(
                  aktifOyuncular.first['hand'] as List? ?? const [],
                );
          final soru =
              kartIdIleBul(veri['questionId'] as String?) ??
              (aktifEl.isEmpty ? null : kartIdIleBul(aktifEl.first));
          final elim = List<String>.from(
            ben['hand'] as List? ?? const [],
          ).map(kartIdIleBul).whereType<GeoCard>().toList();
          final bitti = veri['status'] == 'finished';
          final eskiAkis =
              !bitti && ((veri['flowVersion'] as num?)?.toInt() ?? 0) < 4;
          if (eskiAkis) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) {
                _uygula(() => OnlineMasaServisi.akisiGuncelleOda(widget.odaId));
              }
            });
          } else {
            _robotuPlanla(veri, oyuncular);
          }
          if (!bitti &&
              !eskiAkis &&
              (veri['turnDueAt'] as String?)?.isEmpty != false) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) {
                _uygula(
                  () => OnlineMasaServisi.suresiYoksaBaslatOda(widget.odaId),
                );
              }
            });
          }
          return _OnlineMasaTahtasi(
            masa: widget.masa,
            jeton: widget.jeton,
            oyuncular: oyuncular,
            benimId: uid ?? '',
            soru: soru,
            elim: elim,
            aktifKoltuk: aktifKoltuk,
            benimSiram: benimSiram,
            asama: asama,
            mesaj: veri['lastMessage'] as String? ?? '',
            turnDueAt: veri['turnDueAt'] as String?,
            deste: List<String>.from(veri['deck'] as List? ?? const []).length,
            atiklar: List<String>.from(
              veri['discard'] as List? ?? const [],
            ).map(kartIdIleBul).whereType<GeoCard>().toList(),
            dogru: List<String>.from(ben['correct'] as List? ?? const []),
            elAcik: ben['opened'] == true,
            elAcabilir: ben['canOpen'] == true,
            bitti: bitti,
            kazananId: veri['winnerId'] as String?,
            islemde: _islemde,
            onKart: (kart) {
              if (!benimSiram || bitti) return;
              if (asama == 'answer') {
                _uygula(
                  () => OnlineMasaServisi.cevaplaOda(widget.odaId, kart.id),
                );
              }
            },
            onDeste: null,
            onElAc: benimSiram && asama == 'open'
                ? () =>
                      _uygula(() => OnlineMasaServisi.eliniAcOda(widget.odaId))
                : null,
            onSureBitti: () =>
                _uygula(() => OnlineMasaServisi.sureDolduOda(widget.odaId)),
            onCikis: () => Navigator.of(context).pop(),
            onMasadanCik: _masadanCik,
          );
        },
      ),
    );
  }
}

class _CanliBaglantiHatasi extends StatelessWidget {
  const _CanliBaglantiHatasi({required this.hata, required this.onCikis});

  final Object? hata;
  final VoidCallback onCikis;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.wifi_off_rounded,
            color: Color(0xffffd274),
            size: 48,
          ),
          const SizedBox(height: 12),
          const Text(
            'Canlı masa bağlantısı kesildi.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 6),
          const Text(
            'İnternetini kontrol et. Bağlantı yeniden geldiğinde salondan tekrar odaya girebilirsin.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Color(0xffd8c7ad), fontSize: 12),
          ),
          const SizedBox(height: 14),
          FilledButton.icon(
            onPressed: onCikis,
            icon: const Icon(Icons.logout_rounded),
            label: const Text('Masadan çık'),
          ),
          if (hata != null) ...[
            const SizedBox(height: 8),
            Text(
              hata.toString(),
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Color(0xffab8de2), fontSize: 10),
            ),
          ],
        ],
      ),
    ),
  );
}

class _OnlineMasaTahtasi extends StatefulWidget {
  const _OnlineMasaTahtasi({
    required this.masa,
    required this.jeton,
    required this.oyuncular,
    required this.benimId,
    required this.soru,
    required this.elim,
    required this.aktifKoltuk,
    required this.benimSiram,
    required this.asama,
    required this.mesaj,
    required this.turnDueAt,
    required this.deste,
    required this.atiklar,
    required this.dogru,
    required this.elAcik,
    required this.elAcabilir,
    required this.bitti,
    required this.kazananId,
    required this.islemde,
    required this.onKart,
    required this.onDeste,
    required this.onElAc,
    required this.onSureBitti,
    required this.onCikis,
    required this.onMasadanCik,
  });

  final SanalMasa masa;
  final ValueNotifier<int> jeton;
  final List<Map<String, dynamic>> oyuncular;
  final String benimId;
  final GeoCard? soru;
  final List<GeoCard> elim;
  final int aktifKoltuk;
  final bool benimSiram;
  final String asama;
  final String mesaj;
  final String? turnDueAt;
  final int deste;
  final List<GeoCard> atiklar;
  final List<String> dogru;
  final bool elAcik;
  final bool elAcabilir;
  final bool bitti;
  final String? kazananId;
  final bool islemde;
  final ValueChanged<GeoCard> onKart;
  final VoidCallback? onDeste;
  final VoidCallback? onElAc;
  final VoidCallback onSureBitti;
  final VoidCallback onCikis;
  final VoidCallback onMasadanCik;

  @override
  State<_OnlineMasaTahtasi> createState() => _OnlineMasaTahtasiState();
}

class _OnlineMasaTahtasiState extends State<_OnlineMasaTahtasi> {
  int? _oncekiAktifKoltuk;
  bool _bitisReklami = false;
  bool? _sonAcik;
  int? _acilisAnahtari;
  int _gecisAnahtari = 0;
  String? _yanlisAnahtari;
  Timer? _yanlisZamanlayici;
  GeoCard? _dogruCevap;
  Timer? _dogruCevapZamanlayici;
  Timer? _ucusZamanlayici;
  GeoCard? _ucanKart;
  int _ucusAnahtari = 0;
  Timer? _cografiEfektZamanlayici;
  CografiEfekt? _cografiEfekt;
  int _cografiEfektAnahtari = 0;

  @override
  void initState() {
    super.initState();
    _oncekiAktifKoltuk = widget.aktifKoltuk;
  }

  @override
  void didUpdateWidget(covariant _OnlineMasaTahtasi oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.aktifKoltuk != widget.aktifKoltuk) {
      _oncekiAktifKoltuk = oldWidget.aktifKoltuk;
      _gecisAnahtari++;
      if (widget.benimSiram) {
        SesEfektleri.cal(Ses.sira);
        titret();
      }
    }
    final yeniYanlis =
        oldWidget.mesaj != widget.mesaj &&
        widget.mesaj.toLowerCase().contains('yanlış');
    if (yeniYanlis) {
      SesEfektleri.cal(Ses.yanlis);
      if (oldWidget.benimSiram) titret(guclu: true);
      _yanlisAnahtari = widget.mesaj;
      _yanlisZamanlayici?.cancel();
      _yanlisZamanlayici = Timer(const Duration(milliseconds: 1150), () {
        if (mounted) setState(() => _yanlisAnahtari = null);
      });
      // Yanlış cevaplanan sorunun doğru taşı herkese 5 saniye gösterilir.
      final kacanSoru = oldWidget.soru;
      if (kacanSoru != null) {
        _dogruCevap = kacanSoru;
        _dogruCevapZamanlayici?.cancel();
        _dogruCevapZamanlayici = Timer(dogruCevapGosterimSuresi, () {
          if (mounted) setState(() => _dogruCevap = null);
        });
      }
    }
    if (widget.dogru.length > oldWidget.dogru.length) {
      SesEfektleri.cal(Ses.dogru);
      titret();
      final kart = kartIdIleBul(widget.dogru.last);
      if (kart != null) {
        _ucusZamanlayici?.cancel();
        _ucanKart = kart;
        _ucusAnahtari++;
        _ucusZamanlayici = Timer(const Duration(milliseconds: 720), () {
          if (mounted) setState(() => _ucanKart = null);
        });
      }
      if (kart != null) {
        _cografiEfektZamanlayici?.cancel();
        _cografiEfekt = cografiEfektIcin(kart);
        _cografiEfektAnahtari++;
        _cografiEfektZamanlayici = Timer(
          cografiEfektSuresi + const Duration(milliseconds: 60),
          () {
            if (mounted) setState(() => _cografiEfekt = null);
          },
        );
      }
    }
  }

  @override
  void dispose() {
    _yanlisZamanlayici?.cancel();
    _dogruCevapZamanlayici?.cancel();
    _ucusZamanlayici?.cancel();
    _cografiEfektZamanlayici?.cancel();
    super.dispose();
  }

  Map<String, dynamic> _oyuncuIcinKoltuk(int koltuk) {
    for (final oyuncu in widget.oyuncular) {
      if ((oyuncu['seat'] as num?)?.toInt() == koltuk) return oyuncu;
    }
    return {
      'id': 'bekleyen_$koltuk',
      'name': 'Bekleniyor',
      'seat': koltuk,
      'bot': true,
      'points': 0,
      'correct': <String>[],
    };
  }

  MasaOyuncusu _masaOyuncusu(Map<String, dynamic> veri, int gorunumKoltugu) {
    final robot = veri['bot'] == true;
    final puan = (veri['points'] as num?)?.toInt() ?? 0;
    const renkler = [
      Color(0xff678bcf),
      Color(0xff8361d7),
      Color(0xff9eaab8),
      Color(0xffad8fc2),
    ];
    final ben = veri['id'] == widget.benimId;
    final avatar = (veri['avatar'] as num?)?.toInt();
    final renk = (veri['color'] as num?)?.toInt();
    final simge = robot
        ? Icons.smart_toy_rounded
        : ben
        ? profil.value.simge
        : avatar != null
        ? profilAvatarlari[avatar % profilAvatarlari.length]
        : <IconData>[
            Icons.face_rounded,
            Icons.face_3_rounded,
            Icons.sentiment_satisfied_alt_rounded,
            Icons.account_circle_rounded,
          ][gorunumKoltugu];
    final oyuncu = MasaOyuncusu(
      ad: ben ? profil.value.gorunenAd : (veri['name'] as String? ?? 'Oyuncu'),
      renk: robot
          ? const Color(0xffa4acb4)
          : ben
          ? profil.value.renkDegeri
          : renk != null
          ? profilRenkleri[renk % profilRenkleri.length]
          : renkler[gorunumKoltugu],
      simge: simge,
      basari: max(0, puan ~/ 10),
      ben: ben,
      jeton:
          (veri['coins'] as num?)?.toInt() ??
          robotJetonu(Random((veri['name'] as String? ?? '').hashCode)),
    );
    oyuncu.puan = puan;
    oyuncu.kapaliTasSayisi = List<dynamic>.from(
      veri['hand'] as List? ?? const [],
    ).length;
    oyuncu.acildi = veri['opened'] == true;
    oyuncu.dogruKartlar.addAll(
      List<String>.from(
        veri['correct'] as List? ?? const [],
      ).map(kartIdIleBul).whereType<GeoCard>(),
    );
    return oyuncu;
  }

  @override
  Widget build(BuildContext context) {
    if (widget.bitti && !_bitisReklami) {
      _bitisReklami = true;
      // Maç bitti: kazanma kartı bir an görünsün, ardından geçiş reklamı.
      Timer(const Duration(milliseconds: 2200), () {
        if (mounted) unawaited(gecisReklamiGoster());
      });
    }
    final kendiHam = widget.oyuncular.where(
      (oyuncu) => oyuncu['id'] == widget.benimId,
    );
    final benimGercekKoltugum = kendiHam.isEmpty
        ? 0
        : (kendiHam.first['seat'] as num?)?.toInt() ?? 0;
    final gorunenVeri = List<Map<String, dynamic>>.generate(
      4,
      (gorunumKoltugu) =>
          _oyuncuIcinKoltuk((benimGercekKoltugum + gorunumKoltugu) % 4),
    );
    final gorunenOyuncular = List<MasaOyuncusu>.generate(
      4,
      (index) => _masaOyuncusu(gorunenVeri[index], index),
    );
    final aktifGorunumKoltugu =
        (widget.aktifKoltuk - benimGercekKoltugum + 4) % 4;
    final oncekiGorunumKoltugu = _oncekiAktifKoltuk == null
        ? aktifGorunumKoltugu
        : (_oncekiAktifKoltuk! - benimGercekKoltugum + 4) % 4;
    final aktifRobot = gorunenVeri[aktifGorunumKoltugu]['bot'] == true;
    final kazananlar = widget.oyuncular.where(
      (oyuncu) => oyuncu['id'] == widget.kazananId,
    );
    final kazanan = kazananlar.isEmpty ? null : kazananlar.first;
    final cevapAsamasi =
        widget.asama == 'answer' && widget.benimSiram && !widget.bitti;
    final visualAsama = !widget.benimSiram || widget.bitti
        ? OyunAsamasi.rakipler
        : widget.asama == 'draw'
        ? OyunAsamasi.kaynakSec
        : OyunAsamasi.cevapSec;
    final dogruKartlar = widget.dogru
        .map(kartIdIleBul)
        .whereType<GeoCard>()
        .toList();
    if (_sonAcik == false && widget.elAcik) {
      _acilisAnahtari = (_acilisAnahtari ?? 0) + 1;
    }
    _sonAcik = widget.elAcik;

    return LayoutBuilder(
      builder: (context, sinirlar) {
        final duzen = MasaDuzeni(sinirlar.biggest);
        final compact = duzen.compact;
        final soru = widget.soru;
        final dogruCevap = _dogruCevap;
        return Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(
              child: _OrtakMasaSahnesi(
                oyuncular: gorunenOyuncular,
                aktifKoltuk: aktifGorunumKoltugu,
                compact: compact,
                onCikis: widget.onMasadanCik,
                sureCubugu: _OnlineSureCubugu(
                  bitisZamani: widget.turnDueAt,
                  robotSirasi: aktifRobot,
                  compact: compact,
                  onSureBitti: widget.onSureBitti,
                ),
              ),
            ),
            Positioned.fill(
              child: _HaritaVurgusu(
                ogeler: dogruCevap != null
                    ? cevapVurgulari(dogruCevap)
                    : soru == null
                    ? const []
                    : soruVurgulari(soru),
                pin: dogruCevap != null ? null : soru?.harita,
                anahtar: dogruCevap != null
                    ? 'dogru-${dogruCevap.id}'
                    : 'soru-${soru?.id}',
              ),
            ),
            Positioned(
              top: duzen.soru.top + 4,
              left: duzen.soru.right + 6,
              child: _KalanSoruSayaci(sayi: widget.deste, compact: compact),
            ),
            Positioned(
              right: compact ? 7 : 42,
              bottom: compact ? 80 : 104,
              child: _MasaAtikAlani(kartlar: widget.atiklar, compact: compact),
            ),
            Positioned.fill(
              child: IgnorePointer(
                child: _SiraGecisEfekti(
                  aktifKoltuk: aktifGorunumKoltugu,
                  oncekiKoltuk: oncekiGorunumKoltugu,
                  anahtar: _gecisAnahtari,
                  compact: compact,
                ),
              ),
            ),
            if (_ucanKart != null)
              Positioned.fill(
                child: IgnorePointer(
                  child: _DogruTasUcusEfekti(
                    kart: _ucanKart!,
                    anahtar: _ucusAnahtari,
                    compact: compact,
                  ),
                ),
              ),
            if (_cografiEfekt != null)
              Positioned.fill(
                child: IgnorePointer(
                  child: _CografiSekilEfekti(
                    efekt: _cografiEfekt!,
                    anahtar: _cografiEfektAnahtari,
                    compact: compact,
                  ),
                ),
              ),
            if (widget.elAcik)
              Positioned(
                top: duzen.kutu.top,
                right: sinirlar.maxWidth - duzen.kutu.left + 6,
                child: IgnorePointer(
                  child: _AcikElKutusu(
                    duzen: duzen,
                    child: _MasaAcikElGosterimi(
                      kartlar: dogruKartlar,
                      islenen: dogruKartlar.skip(acmaDogru).toList(),
                      acikMi: true,
                      compact: compact,
                    ),
                  ),
                ),
              ),
            Positioned.fill(
              child: _CanliOyunMerkezi(
                duzen: duzen,
                dogruCevap: dogruCevap,
                soru: widget.soru,
                benimSiram: widget.benimSiram,
                asama: widget.asama,
                mesaj: widget.mesaj,
                onElAc: widget.onElAc,
                elAcabilir: widget.elAcabilir,
                sure: turSuresi,
                robotSuresi: robotBeklemeSuresi,
                rakipSirasi: aktifRobot,
                cevapAsamasi: cevapAsamasi,
                islemde: widget.islemde,
                yanlisAnahtari: _yanlisAnahtari,
                onKart: widget.onKart,
                compact: compact,
              ),
            ),
            Positioned(
              left: sinirlar.maxWidth * .5 - (compact ? 295 : 410),
              bottom: compact ? 2 : 6,
              child: _CanliAltOyuncuAlani(
                oyuncu: gorunenOyuncular[0],
                aktif: aktifGorunumKoltugu == 0,
                kartlar: widget.elim,
                dogruKartlar: dogruKartlar,
                elAcik: widget.elAcik,
                asama: visualAsama,
                compact: compact,
              ),
            ),
            if (_acilisAnahtari != null)
              Positioned.fromRect(
                rect: duzen.harita,
                child: IgnorePointer(
                  child: _MasayaAcilanEl(
                    key: ValueKey(_acilisAnahtari),
                    kartlar: dogruKartlar.take(acmaDogru).toList(),
                    compact: compact,
                  ),
                ),
              ),
            if (widget.elAcabilir &&
                widget.asama == 'open' &&
                widget.benimSiram &&
                !widget.bitti)
              Positioned.fromRect(
                rect: duzen.harita,
                child: Center(
                  child: _ElAcDugmesi(onTap: widget.onElAc, compact: compact),
                ),
              ),
            if (widget.bitti)
              Positioned.fill(
                child: ColoredBox(
                  color: const Color(0xc41a0b45),
                  child: Center(
                    child: TweenAnimationBuilder<double>(
                      tween: Tween(begin: .6, end: 1),
                      duration: const Duration(milliseconds: 700),
                      curve: Curves.elasticOut,
                      builder: (context, olcek, cocuk) =>
                          Transform.scale(scale: olcek, child: cocuk),
                      child: Container(
                        width: compact ? 320 : 400,
                        padding: EdgeInsets.all(compact ? 14 : 24),
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [Color(0xff5b2ad6), Color(0xff2a1478)],
                          ),
                          borderRadius: BorderRadius.circular(26),
                          border: Border.all(
                            color: const Color(0xffffc83d),
                            width: 2.5,
                          ),
                          boxShadow: const [
                            BoxShadow(color: Color(0x99ffc83d), blurRadius: 26),
                          ],
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: compact ? 46 : 70,
                              height: compact ? 46 : 70,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                gradient: RadialGradient(
                                  colors: widget.kazananId == widget.benimId
                                      ? const [
                                          Color(0xffffe27a),
                                          Color(0xffff9f1c),
                                        ]
                                      : const [
                                          Color(0xff9d8cff),
                                          Color(0xff4a2bb8),
                                        ],
                                ),
                                border: Border.all(
                                  color: Colors.white,
                                  width: 2.5,
                                ),
                              ),
                              child: Icon(
                                widget.kazananId == widget.benimId
                                    ? Icons.emoji_events_rounded
                                    : Icons.military_tech_rounded,
                                color: Colors.white,
                                size: compact ? 28 : 42,
                              ),
                            ),
                            const SizedBox(height: 10),
                            Text(
                              widget.kazananId == widget.benimId
                                  ? 'Eli sen kazandın!'
                                  : '${kazanan?['name'] ?? 'Bir oyuncu'} eli kazandı!',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: compact ? 19 : 23,
                                fontWeight: FontWeight.w900,
                                shadows: const [
                                  Shadow(
                                    color: Color(0x88000000),
                                    offset: Offset(0, 2),
                                    blurRadius: 4,
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 10),
                            _PuanTablosu(
                              oyuncular: gorunenOyuncular,
                              kazananlar: [
                                for (final veri in gorunenVeri)
                                  veri['id'] != null &&
                                      veri['id'] == widget.kazananId,
                              ],
                              compact: compact,
                            ),
                            const SizedBox(height: 12),
                            ParlakDugme(
                              renk: const Color(0xffff8a1f),
                              simge: Icons.home_rounded,
                              yazi: 'SALONA DÖN',
                              yukseklik: compact ? 38 : 44,
                              onTap: widget.onCikis,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _OnlineDesteGosterimi extends StatelessWidget {
  const _OnlineDesteGosterimi({
    required this.deste,
    required this.atiklar,
    required this.aktif,
    required this.compact,
    required this.onDeste,
  });

  final int deste;
  final List<GeoCard> atiklar;
  final bool aktif;
  final bool compact;
  final VoidCallback? onDeste;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.end,
    children: [
      _MasaAtikAlani(kartlar: atiklar, compact: compact),
      SizedBox(height: compact ? 4 : 6),
      _MasaKaynakTasi(
        baslik: 'DESTE',
        alt: '$deste',
        aktif: aktif && deste > 0,
        compact: compact,
        onTap: onDeste ?? () {},
      ),
    ],
  );
}

/// Deste görseli yerine kalan soru sayısı gösterilir. Sayı her azaldığında
/// büyüyüp yerine oturarak oyuncuya yeni sorunun tüketildiğini hissettirir.
class _KalanSoruSayaci extends StatelessWidget {
  const _KalanSoruSayaci({required this.sayi, required this.compact});

  final int sayi;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      key: ValueKey('kalan-soru-$sayi'),
      tween: Tween(begin: 1.48, end: 1),
      duration: const Duration(milliseconds: 420),
      curve: Curves.easeOutBack,
      builder: (context, olcek, child) =>
          Transform.scale(scale: olcek, child: child),
      child: Text(
        '$sayi',
        style: TextStyle(
          color: const Color(0xffffdf91),
          fontSize: compact ? 28 : 42,
          fontWeight: FontWeight.w900,
          height: 1,
          shadows: const [
            Shadow(color: Color(0xdd1e103e), blurRadius: 6),
            Shadow(color: Color(0xaa1e103e), offset: Offset(2, 2)),
          ],
        ),
      ),
    );
  }
}

class _OnlineSureCubugu extends StatefulWidget {
  const _OnlineSureCubugu({
    required this.bitisZamani,
    required this.robotSirasi,
    required this.compact,
    required this.onSureBitti,
  });

  final String? bitisZamani;
  final bool robotSirasi;
  final bool compact;
  final VoidCallback onSureBitti;

  @override
  State<_OnlineSureCubugu> createState() => _OnlineSureCubuguState();
}

class _OnlineSureCubuguState extends State<_OnlineSureCubugu> {
  Timer? _zamanlayici;
  DateTime? _bitis;
  var _sureDolduBildirildi = false;

  @override
  void initState() {
    super.initState();
    _zamanla();
  }

  @override
  void didUpdateWidget(covariant _OnlineSureCubugu oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.bitisZamani != widget.bitisZamani ||
        oldWidget.robotSirasi != widget.robotSirasi) {
      _zamanla();
    }
  }

  void _zamanla() {
    _zamanlayici?.cancel();
    _bitis = DateTime.tryParse(widget.bitisZamani ?? '')?.toLocal();
    _sureDolduBildirildi = false;
    if (_bitis == null) return;
    _zamanlayici = Timer.periodic(const Duration(milliseconds: 200), (_) {
      if (!mounted) return;
      if (_kalanSaniye == 0 && !_sureDolduBildirildi) {
        _sureDolduBildirildi = true;
        widget.onSureBitti();
      }
      setState(() {});
    });
  }

  int get _kalanSaniye {
    final bitis = _bitis;
    if (bitis == null)
      return widget.robotSirasi ? robotBeklemeSuresi : turSuresi;
    return max(
      0,
      (bitis.difference(DateTime.now()).inMilliseconds / 1000).ceil(),
    );
  }

  @override
  void dispose() {
    _zamanlayici?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final toplam = widget.robotSirasi ? robotBeklemeSuresi : turSuresi;
    final kalan = _kalanSaniye;
    final oran = (kalan / toplam).clamp(0.0, 1.0).toDouble();
    final renk = oran > .55
        ? const Color(0xff6bd48d)
        : oran > .25
        ? const Color(0xffffcc57)
        : const Color(0xffef625b);
    return Container(
      width: widget.compact ? 170 : 235,
      padding: EdgeInsets.symmetric(
        horizontal: widget.compact ? 7 : 10,
        vertical: widget.compact ? 5 : 7,
      ),
      decoration: BoxDecoration(
        color: const Color(0xe50d1e4a),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: const Color(0xff89c9bf)),
        boxShadow: const [BoxShadow(color: Color(0x66000000), blurRadius: 6)],
      ),
      child: Row(
        children: [
          Icon(
            widget.robotSirasi ? Icons.smart_toy_rounded : Icons.timer_rounded,
            color: renk,
            size: widget.compact ? 13 : 17,
          ),
          SizedBox(width: widget.compact ? 4 : 6),
          Text(
            '$kalan sn',
            style: TextStyle(
              color: renk,
              fontSize: widget.compact ? 8 : 11,
              fontWeight: FontWeight.w900,
            ),
          ),
          SizedBox(width: widget.compact ? 5 : 8),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: LinearProgressIndicator(
                value: oran,
                minHeight: widget.compact ? 7 : 9,
                color: renk,
                backgroundColor: const Color(0xff2f4069),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SiraGecisEfekti extends StatelessWidget {
  const _SiraGecisEfekti({
    required this.aktifKoltuk,
    required this.oncekiKoltuk,
    required this.anahtar,
    required this.compact,
  });

  final int aktifKoltuk;
  final int oncekiKoltuk;
  final int anahtar;
  final bool compact;

  Alignment _konum(int koltuk) {
    switch (koltuk) {
      case 0:
        return const Alignment(0, .70);
      case 1:
        return const Alignment(-.70, -.25);
      case 2:
        return const Alignment(0, -.82);
      default:
        return const Alignment(.70, -.25);
    }
  }

  @override
  Widget build(BuildContext context) {
    final hedef = _konum(aktifKoltuk);
    final kaynak = _konum(oncekiKoltuk);
    if (anahtar == 0 || oncekiKoltuk == aktifKoltuk) {
      return const SizedBox.shrink();
    }
    return TweenAnimationBuilder<double>(
      key: ValueKey('sira-gecis-$anahtar'),
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 760),
      curve: Curves.easeInOutCubicEmphasized,
      builder: (context, ilerleme, _) => Stack(
        children: [
          for (var iz = 4; iz > 0; iz--)
            Align(
              alignment: Alignment.lerp(
                kaynak,
                hedef,
                max(0.0, ilerleme - (iz * .075)),
              )!,
              child: Opacity(
                opacity: ((1 - ilerleme) * (.14 + (4 - iz) * .08)).clamp(
                  0.0,
                  1.0,
                ),
                child: Container(
                  width: (compact ? 25.0 : 34.0) - iz * 3,
                  height: (compact ? 25.0 : 34.0) - iz * 3,
                  decoration: const BoxDecoration(
                    color: Color(0xffff2437),
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            ),
          Align(
            alignment: Alignment.lerp(kaynak, hedef, ilerleme)!,
            child: Opacity(
              opacity: (1 - ilerleme).clamp(0.0, 1.0),
              child: Transform.scale(
                scale: 1.28 - (.48 * ilerleme),
                child: Container(
                  width: compact ? 25 : 34,
                  height: compact ? 25 : 34,
                  decoration: const BoxDecoration(
                    color: Color(0xffff4d56),
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: Color(0xccff1f32),
                        blurRadius: 18,
                        spreadRadius: 4,
                      ),
                    ],
                  ),
                  child: Icon(
                    Icons.bolt_rounded,
                    color: Colors.white,
                    size: compact ? 15 : 20,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _OnlineRoketBilgi extends StatelessWidget {
  const _OnlineRoketBilgi({required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
    decoration: BoxDecoration(
      color: const Color(0xff1f2e59),
      borderRadius: BorderRadius.circular(9),
      border: Border.all(color: const Color(0xff688bc8)),
    ),
    child: Row(
      children: [
        Icon(icon, size: 14, color: const Color(0xffffcf69)),
        const SizedBox(width: 3),
        Text(
          text,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 11,
            fontWeight: FontWeight.w900,
          ),
        ),
      ],
    ),
  );
}

class _OnlineMasaOyuncuRozeti extends StatelessWidget {
  const _OnlineMasaOyuncuRozeti({
    required this.ad,
    required this.puan,
    required this.aktif,
    required this.benim,
    required this.robot,
    required this.kucuk,
  });
  final String ad;
  final int puan;
  final bool aktif;
  final bool benim;
  final bool robot;
  final bool kucuk;

  @override
  Widget build(BuildContext context) {
    final simgeler = <IconData>[
      Icons.face_rounded,
      Icons.face_3_rounded,
      Icons.sentiment_satisfied_alt_rounded,
      Icons.account_circle_rounded,
    ];
    final simge = robot
        ? Icons.smart_toy_rounded
        : simgeler[ad.codeUnitAt(0) % simgeler.length];
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 3),
      padding: EdgeInsets.symmetric(
        horizontal: kucuk ? 5 : 8,
        vertical: kucuk ? 4 : 6,
      ),
      decoration: BoxDecoration(
        color: aktif ? const Color(0xff6a25de) : const Color(0xff1e2d57),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: benim ? const Color(0xffffd274) : const Color(0xff5e7db4),
        ),
        boxShadow: aktif
            ? const [
                BoxShadow(
                  color: Color(0xb8ffe17a),
                  blurRadius: 14,
                  spreadRadius: 2,
                ),
              ]
            : null,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: aktif ? const Color(0xffffd45c) : const Color(0xffe9c47a),
            ),
            child: CircleAvatar(
              radius: kucuk ? 8 : 11,
              backgroundColor: robot
                  ? const Color(0xff9da8b4)
                  : benim
                  ? const Color(0xff678bcf)
                  : const Color(0xff7c58d5),
              child: Icon(
                simge,
                color: const Color(0xff112041),
                size: kucuk ? 11 : 15,
              ),
            ),
          ),
          SizedBox(width: kucuk ? 3 : 5),
          Flexible(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  ad,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: kucuk ? 8 : 10,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                Text(
                  'Lv ${max(1, (puan / 100).ceil())} • $puan puan',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: const Color(0xffffe9ad),
                    fontSize: kucuk ? 7 : 8,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Canlı masanın soru ve cevap yüzeyi, diğer dekorların üzerinde en son
/// çizilir. Böylece harita zemini ya da sponsor panelleri hiçbir zaman
/// oynanabilir alanın üstünü kapatamaz.
class _CanliOyunMerkezi extends StatelessWidget {
  const _CanliOyunMerkezi({
    required this.duzen,
    required this.dogruCevap,
    required this.soru,
    required this.benimSiram,
    required this.asama,
    required this.mesaj,
    required this.onElAc,
    required this.elAcabilir,
    required this.sure,
    required this.robotSuresi,
    required this.rakipSirasi,
    required this.cevapAsamasi,
    required this.islemde,
    required this.yanlisAnahtari,
    required this.onKart,
    required this.compact,
  });

  final MasaDuzeni duzen;
  final GeoCard? dogruCevap;
  final GeoCard? soru;
  final bool benimSiram;
  final String asama;
  final String mesaj;
  final VoidCallback? onElAc;
  final bool elAcabilir;
  final int sure;
  final int robotSuresi;
  final bool rakipSirasi;
  final bool cevapAsamasi;
  final bool islemde;
  final String? yanlisAnahtari;
  final ValueChanged<GeoCard> onKart;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned.fromRect(
          rect: duzen.soru,
          child: dogruCevap != null
              ? _DogruCevapGosterimi(kart: dogruCevap!, compact: compact)
              : soru == null
              ? FittedBox(
                  fit: BoxFit.scaleDown,
                  child: SizedBox(
                    width: duzen.soru.width,
                    child: _OnlineSoruPanel(
                      soru: null,
                      benimSiram: benimSiram,
                      asama: asama,
                      mesaj: mesaj,
                      onElAc: onElAc,
                      elAcabilir: elAcabilir,
                      kucuk: compact,
                    ),
                  ),
                )
              : _YalinMasaSorusu(soru: soru!, compact: compact),
        ),
        Positioned.fromRect(
          rect: duzen.birakmaAlani,
          child: DragTarget<GeoCard>(
            onWillAccept: (_) => cevapAsamasi && !islemde,
            onAccept: onKart,
            builder: (context, adaylar, _) => _BirakmaAlani(
              duzen: duzen,
              adaylarVar: adaylar.isNotEmpty,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  _MasaBirakmaKutusu(
                    baslik: yanlisAnahtari != null
                        ? 'YANLIŞ CEVAP'
                        : 'CEVAP TAŞINI BURAYA BIRAK',
                    aciklama: yanlisAnahtari != null
                        ? 'Sıra diğer oyuncuya geçti'
                        : adaylar.isNotEmpty
                        ? 'Bırak: cevap kontrol ediliyor'
                        : cevapAsamasi
                        ? 'Taşı sürükle ve kutuya bırak'
                        : mesaj,
                    vurgulu: adaylar.isNotEmpty,
                    aktif: cevapAsamasi,
                    yanlis: yanlisAnahtari != null,
                    compact: compact,
                  ),
                  if (yanlisAnahtari != null)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: _YanlisCevapEfekti(
                          anahtar: yanlisAnahtari!,
                          compact: compact,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Elini açan oyuncunun taşları cevap kutusunun solunda, kutu yüksekliğine
/// sığacak kadar küçülerek durur.
class _AcikElKutusu extends StatelessWidget {
  const _AcikElKutusu({required this.duzen, required this.child});

  final MasaDuzeni duzen;
  final Widget child;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: duzen.kutu.height,
    width: max(40.0, duzen.kutu.left - duzen.soru.left + 10),
    child: FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerRight,
      child: child,
    ),
  );
}

/// Canlı masada soru zemini doğrudan Türkiye haritasıdır. Ayrı kart ya da
/// beyaz/koyu kutu çizilmez; yalnızca okunaklı soru metni görünür.
class _YalinMasaSorusu extends StatelessWidget {
  const _YalinMasaSorusu({required this.soru, required this.compact});

  final GeoCard soru;
  final bool compact;

  @override
  Widget build(BuildContext context) => _SiganMetin(
    metin: soru.soru,
    enBuyuk: compact ? 17 : 23,
    enKucuk: compact ? 10.5 : 13,
    kontur: const Color(0xff1a0b45),
    stil: const TextStyle(
      color: Color(0xfffff6d6),
      height: 1.15,
      fontWeight: FontWeight.w900,
      letterSpacing: .2,
      shadows: [
        Shadow(color: Color(0xaaffc83d), blurRadius: 12),
        Shadow(color: Color(0xcc000000), blurRadius: 4, offset: Offset(0, 2)),
      ],
    ),
  );
}

/// Metni verilen alana sığan en büyük yazı boyuyla, ortalanmış çizer.
/// Soru şeridinde kutu yoktur; okunaklılığı yazının gölgesi sağlar.
class _SiganMetin extends StatelessWidget {
  const _SiganMetin({
    required this.metin,
    required this.enBuyuk,
    required this.enKucuk,
    required this.stil,
    this.satir = 3,
    this.kontur,
  });

  final String metin;
  final double enBuyuk;
  final double enKucuk;
  final TextStyle stil;
  final int satir;

  /// Verilirse yazının çevresine bu renkte kalın bir kontur çizilir; açık
  /// harita üzerinde de metin keskin görünür.
  final Color? kontur;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, sinirlar) {
      DilKapsami.izle(context);
      final metin = ceviri(this.metin);
      var boyut = enBuyuk;
      while (boyut > enKucuk) {
        final olcum = TextPainter(
          text: TextSpan(
            text: metin,
            style: stil.copyWith(fontSize: boyut),
          ),
          textDirection: TextDirection.ltr,
          textAlign: TextAlign.center,
          maxLines: satir,
        )..layout(maxWidth: sinirlar.maxWidth);
        final sigdi =
            !olcum.didExceedMaxLines && olcum.height <= sinirlar.maxHeight;
        olcum.dispose();
        if (sigdi) break;
        boyut -= .5;
      }
      final yazi = Text(
        metin,
        textAlign: TextAlign.center,
        maxLines: satir,
        overflow: TextOverflow.ellipsis,
        style: stil.copyWith(fontSize: boyut),
      );
      final renk = kontur;
      if (renk == null) return Center(child: yazi);
      return Center(
        child: Stack(
          alignment: Alignment.center,
          children: [
            Text(
              metin,
              textAlign: TextAlign.center,
              maxLines: satir,
              overflow: TextOverflow.ellipsis,
              style: stil.copyWith(
                fontSize: boyut,
                color: null,
                shadows: const [],
                foreground: Paint()
                  ..style = PaintingStyle.stroke
                  ..strokeWidth = max(3, boyut * .22)
                  ..strokeJoin = StrokeJoin.round
                  ..color = renk,
              ),
            ),
            yazi,
          ],
        ),
      );
    },
  );
}

/// Alt oyuncunun kimliği ve iki kademeli ıstakası tek bir sabit alan olarak
/// tutulur; reklam alanları bu katmanın arkasında kalır.
class _CanliAltOyuncuAlani extends StatelessWidget {
  const _CanliAltOyuncuAlani({
    required this.oyuncu,
    required this.aktif,
    required this.kartlar,
    required this.dogruKartlar,
    required this.elAcik,
    required this.asama,
    required this.compact,
  });

  final MasaOyuncusu oyuncu;
  final bool aktif;
  final List<GeoCard> kartlar;
  final List<GeoCard> dogruKartlar;
  final bool elAcik;
  final OyunAsamasi asama;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    // Alt ıstaka yüksekliği büyümeden yatayda açılır. Profil, doğru cevap
    // kutularının başında durur ve oyuncunun kendi elini ayırt eder.
    final genislik = compact ? 590.0 : 820.0;
    return SizedBox(
      width: genislik,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _MasaAltOyuncu(oyuncu: oyuncu, aktif: aktif, compact: compact),
          SizedBox(width: compact ? 3 : 5),
          Expanded(
            child: _MasaIstakasi(
              kartlar: kartlar,
              dogruKartlar: dogruKartlar,
              elAcik: elAcik,
              asama: asama,
              yanlis: null,
              compact: compact,
            ),
          ),
        ],
      ),
    );
  }
}

/// ELİNİ AÇ düğmesi: haritanın ortasında, nabız gibi büyüyüp küçülen altın
/// düğme. Gözden kaçmaması için masadaki her şeyin üstünde durur.
class _ElAcDugmesi extends StatefulWidget {
  const _ElAcDugmesi({required this.onTap, required this.compact});

  final VoidCallback? onTap;
  final bool compact;

  @override
  State<_ElAcDugmesi> createState() => _ElAcDugmesiState();
}

class _ElAcDugmesiState extends State<_ElAcDugmesi>
    with SingleTickerProviderStateMixin {
  late final AnimationController _nabiz = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _nabiz.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final compact = widget.compact;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: .3, end: 1),
      duration: const Duration(milliseconds: 600),
      curve: Curves.elasticOut,
      builder: (context, giris, cocuk) =>
          Transform.scale(scale: giris, child: cocuk),
      child: AnimatedBuilder(
        animation: _nabiz,
        builder: (context, cocuk) {
          final t = Curves.easeInOut.transform(_nabiz.value);
          return Transform.scale(
            scale: 1 + t * .07,
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(compact ? 18 : 24),
                boxShadow: [
                  BoxShadow(
                    color: const Color(
                      0xffffc83d,
                    ).withValues(alpha: .45 + t * .4),
                    blurRadius: 18 + t * 18,
                    spreadRadius: 2 + t * 4,
                  ),
                ],
              ),
              child: cocuk,
            ),
          );
        },
        child: Container(
          width: compact ? 230 : 310,
          padding: EdgeInsets.all(compact ? 7 : 10),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xf05b2ad6), Color(0xf02a1478)],
            ),
            borderRadius: BorderRadius.circular(compact ? 18 : 24),
            border: Border.all(color: const Color(0xffffc83d), width: 2.5),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '10 DOĞRU TAMAM!',
                style: TextStyle(
                  color: const Color(0xffffe7a3),
                  fontSize: compact ? 11 : 14,
                  fontWeight: FontWeight.w900,
                  letterSpacing: .6,
                ),
              ),
              SizedBox(height: compact ? 5 : 8),
              ParlakDugme(
                renk: const Color(0xffffb300),
                simge: Icons.style_rounded,
                yazi: 'ELİNİ AÇ',
                yukseklik: compact ? 42 : 54,
                onTap: widget.onTap == null
                    ? null
                    : () {
                        titret(guclu: true);
                        widget.onTap!();
                      },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// El açıldığında doğru taşlar ıstakadan kalkıp masanın ortasına sırayla
/// serilir, bir süre açık kalır, sonra yerine (açık el kutusuna) çekilir.
class _MasayaAcilanEl extends StatefulWidget {
  const _MasayaAcilanEl({
    super.key,
    required this.kartlar,
    required this.compact,
  });

  final List<GeoCard> kartlar;
  final bool compact;

  @override
  State<_MasayaAcilanEl> createState() => _MasayaAcilanElState();
}

class _MasayaAcilanElState extends State<_MasayaAcilanEl>
    with SingleTickerProviderStateMixin {
  late final AnimationController _zaman = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 4200),
  )..forward();

  @override
  void dispose() {
    _zaman.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final compact = widget.compact;
    final kartlar = widget.kartlar;
    final tasG = compact ? 72.0 : 104.0;
    final tasY = compact ? 38.0 : 52.0;
    return AnimatedBuilder(
      animation: _zaman,
      builder: (context, _) {
        final t = _zaman.value;
        if (t >= 1) return const SizedBox.shrink();
        // Son %15'te her şey solup aşağı (ıstakaya) çekilir.
        final cikis = Curves.easeIn.transform(((t - .85) / .15).clamp(0, 1));
        final zemin = Curves.easeOut.transform((t / .08).clamp(0, 1));
        return Opacity(
          opacity: 1 - cikis,
          child: Transform.translate(
            offset: Offset(0, cikis * 120),
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Container(
                  padding: EdgeInsets.fromLTRB(
                    compact ? 10 : 16,
                    compact ? 6 : 10,
                    compact ? 10 : 16,
                    compact ? 10 : 16,
                  ),
                  decoration: BoxDecoration(
                    color: Color.lerp(
                      Colors.transparent,
                      const Color(0xcc1a0b45),
                      zemin,
                    ),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: const Color(0xffffc83d).withValues(alpha: zemin),
                      width: 2,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(
                          0xffffc83d,
                        ).withValues(alpha: .35 * zemin),
                        blurRadius: 28,
                      ),
                    ],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Opacity(
                        opacity: zemin,
                        child: Text(
                          'EL AÇILDI!',
                          style: TextStyle(
                            color: const Color(0xffffd86b),
                            fontSize: compact ? 15 : 21,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 1,
                            shadows: const [
                              Shadow(color: Color(0xaaffc83d), blurRadius: 12),
                            ],
                          ),
                        ),
                      ),
                      SizedBox(height: compact ? 5 : 8),
                      SizedBox(
                        width: tasG * 5 + (compact ? 4 : 6) * 4,
                        child: Wrap(
                          spacing: compact ? 4 : 6,
                          runSpacing: compact ? 4 : 6,
                          alignment: WrapAlignment.center,
                          children: [
                            for (var i = 0; i < kartlar.length; i++)
                              _serilenTas(kartlar[i], i, t, tasG, tasY),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _serilenTas(GeoCard kart, int sira, double t, double g, double y) {
    // Her taş bir öncekinden biraz sonra aşağıdan gelip yerine oturur.
    final bas = .06 + sira * .045;
    final p = Curves.easeOutBack.transform(((t - bas) / .16).clamp(0, 1));
    final renk = _konuRengi(kart.konu);
    return Opacity(
      opacity: p.clamp(0, 1),
      child: Transform.translate(
        offset: Offset(0, (1 - p) * 160),
        child: Transform.rotate(
          angle: (1 - p) * (sira.isEven ? .35 : -.35),
          child: Container(
            width: g,
            height: y,
            padding: const EdgeInsets.symmetric(horizontal: 4),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0xfffffdf4), Color(0xffeee2c4)],
              ),
              borderRadius: BorderRadius.circular(7),
              border: Border.all(color: renk, width: 2),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x88000000),
                  blurRadius: 5,
                  offset: Offset(0, 3),
                ),
              ],
            ),
            alignment: Alignment.center,
            child: Text(
              kart.cevap,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Color.lerp(renk, Colors.black, .35),
                fontSize: widget.compact ? 8.5 : 11.5,
                height: 1.05,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Çevrimiçi el sonu: dört oyuncunun doğru taş sayısı ve puanı, kazanan üstte.
class _PuanTablosu extends StatelessWidget {
  const _PuanTablosu({
    required this.oyuncular,
    required this.kazananlar,
    required this.compact,
  });

  final List<MasaOyuncusu> oyuncular;
  final List<bool> kazananlar;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final sira = List<int>.generate(oyuncular.length, (i) => i)
      ..sort((a, b) {
        if (kazananlar[a] != kazananlar[b]) return kazananlar[a] ? -1 : 1;
        final fark = oyuncular[b].dogruKartlar.length.compareTo(
          oyuncular[a].dogruKartlar.length,
        );
        return fark != 0
            ? fark
            : oyuncular[b].puan.compareTo(oyuncular[a].puan);
      });
    const madalyalar = [
      Color(0xffffc83d),
      Color(0xffd7dde8),
      Color(0xffe39a5a),
      Color(0xff8f86c9),
    ];
    final yazi = compact ? 11.5 : 13.5;
    return Container(
      padding: EdgeInsets.all(compact ? 6 : 8),
      decoration: BoxDecoration(
        color: const Color(0x33000000),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0x44ffffff)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var n = 0; n < sira.length; n++)
            Builder(
              builder: (context) {
                final oyuncu = oyuncular[sira[n]];
                final kazanan = kazananlar[sira[n]];
                return Container(
                  margin: EdgeInsets.only(top: n == 0 ? 0 : 4),
                  padding: EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: compact ? 3 : 5,
                  ),
                  decoration: BoxDecoration(
                    color: kazanan
                        ? const Color(0x55ffc83d)
                        : oyuncu.ben
                        ? const Color(0x33ffffff)
                        : const Color(0x14ffffff),
                    borderRadius: BorderRadius.circular(10),
                    border: kazanan
                        ? Border.all(color: const Color(0xffffc83d))
                        : null,
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: compact ? 18 : 22,
                        height: compact ? 18 : 22,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: madalyalar[n % madalyalar.length],
                        ),
                        child: Text(
                          '${n + 1}',
                          style: TextStyle(
                            color: const Color(0xff2a1478),
                            fontSize: compact ? 10 : 12,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                      const SizedBox(width: 7),
                      Icon(oyuncu.simge, color: oyuncu.renk, size: yazi + 4),
                      const SizedBox(width: 5),
                      Expanded(
                        child: Text(
                          oyuncu.ben ? '${oyuncu.ad} (sen)' : oyuncu.ad,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: yazi,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      Text(
                        '${oyuncu.dogruKartlar.length} doğru',
                        style: TextStyle(
                          color: const Color(0xffbfe9ff),
                          fontSize: yazi - 1.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(width: 8),
                      SizedBox(
                        width: compact ? 52 : 62,
                        child: Text(
                          '${binlikAyir(oyuncu.puan)} p',
                          textAlign: TextAlign.right,
                          style: TextStyle(
                            color: const Color(0xffffd86b),
                            fontSize: yazi,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}

class _OnlineSoruPanel extends StatelessWidget {
  const _OnlineSoruPanel({
    required this.soru,
    required this.benimSiram,
    required this.asama,
    required this.mesaj,
    required this.onElAc,
    required this.elAcabilir,
    required this.kucuk,
  });
  final GeoCard? soru;
  final bool benimSiram;
  final String asama;
  final String mesaj;
  final VoidCallback? onElAc;
  final bool elAcabilir;
  final bool kucuk;

  @override
  Widget build(BuildContext context) {
    final metin = asama == 'draw'
        ? 'Taşın otomatik tamamlanıyor...'
        : asama == 'open'
        ? '10 doğruya ulaştın. Elini aç ve doğru taşlarını göster.'
        : benimSiram
        ? 'Sıra sende: sorunun cevabını taşı seçerek ver.'
        : mesaj;
    return Container(
      padding: EdgeInsets.all(kucuk ? 9 : 14),
      decoration: BoxDecoration(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.menu_book_rounded, color: Color(0xffffd274)),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  soru?.konu.toUpperCase() ?? 'MASA HAZIRLANIYOR',
                  style: TextStyle(
                    color: const Color(0xffffdf9a),
                    fontSize: kucuk ? 9 : 11,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
              Icon(
                benimSiram
                    ? Icons.touch_app_rounded
                    : Icons.hourglass_top_rounded,
                color: const Color(0xff5d19d8),
              ),
            ],
          ),
          const SizedBox(height: 7),
          if (soru != null)
            if (soru!.harita != null)
              SizedBox(
                height: kucuk ? 72 : 100,
                child: Row(
                  children: [
                    Expanded(
                      flex: 6,
                      child: Text(
                        soru!.soru,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: kucuk ? 10 : 13,
                          height: 1.18,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      flex: 5,
                      child: CustomPaint(
                        painter: _TurkiyeCizici(soru!.harita!),
                      ),
                    ),
                  ],
                ),
              )
            else
              Text(
                soru!.soru,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: kucuk ? 11 : 15,
                  height: 1.22,
                  fontWeight: FontWeight.w900,
                ),
              ),
          const SizedBox(height: 7),
          Text(
            metin,
            style: TextStyle(
              color: const Color(0xffd8eee7),
              fontSize: kucuk ? 8 : 10,
              fontWeight: FontWeight.w700,
            ),
          ),
          if (elAcabilir && asama == 'open') ...[
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.icon(
                onPressed: onElAc,
                icon: const Icon(Icons.auto_awesome_rounded),
                label: const Text('ELİNİ AÇ'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _OnlineTas extends StatelessWidget {
  const _OnlineTas({
    required this.kart,
    required this.kucuk,
    required this.aktif,
  });
  final GeoCard kart;
  final bool kucuk;
  final bool aktif;

  @override
  Widget build(BuildContext context) {
    final renkler = [
      const Color(0xffd74343),
      const Color(0xff2572b5),
      const Color(0xffd38821),
      const Color(0xff2d7f57),
    ];
    final renk = renkler[kart.id.hashCode.abs() % renkler.length];
    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      width: kucuk ? 24 : 39,
      height: kucuk ? 30 : 52,
      padding: EdgeInsets.symmetric(
        horizontal: kucuk ? 2 : 3,
        vertical: kucuk ? 2 : 4,
      ),
      decoration: BoxDecoration(
        color: const Color(0xfffffdf7),
        borderRadius: BorderRadius.circular(kucuk ? 4 : 6),
        border: Border.all(
          color: aktif ? const Color(0xffffd274) : const Color(0xffd3c4a5),
          width: aktif ? 1.6 : 1,
        ),
        boxShadow: aktif
            ? const [
                BoxShadow(
                  color: Color(0x66000000),
                  blurRadius: 3,
                  offset: Offset(0, 2),
                ),
              ]
            : null,
      ),
      child: Column(
        children: [
          Expanded(
            child: Center(
              child: Text(
                kart.cevap,
                textAlign: TextAlign.center,
                maxLines: kucuk ? 2 : 3,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: renk,
                  fontSize: kucuk ? 5.8 : 8,
                  height: 1.0,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
          ),
          Container(
            height: kucuk ? 2 : 3,
            decoration: BoxDecoration(
              color: renk,
              borderRadius: BorderRadius.circular(3),
            ),
          ),
        ],
      ),
    );
  }
}

class OkeyMasasiEkrani extends StatefulWidget {
  const OkeyMasasiEkrani({super.key, required this.masa, required this.jeton});
  final SanalMasa masa;
  final ValueNotifier<int> jeton;

  @override
  State<OkeyMasasiEkrani> createState() => _OkeyMasasiEkraniState();
}

class _OkeyMasasiEkraniState extends State<OkeyMasasiEkrani> {
  final Random _random = Random();
  Timer? _timer;
  // Masa açılırken seçili olan ders bu elde ve tekrar oynamalarda kullanılır.
  final Ders _ders = seciliDers.value;
  final String? _konu = seciliKonu.value;
  late List<MasaOyuncusu> _oyuncular;
  List<GeoCard> _deste = [];
  final List<GeoCard> _kenar = [];
  late GeoCard _soru;
  OyunAsamasi _asama = OyunAsamasi.kaynakSec;
  int _sure = turSuresi;
  int? _aktifRakip;
  String _mesaj = '';
  String? _yanlisKart;
  GeoCard? _dogruCevap;
  MasaOyuncusu? _kazanan;
  String _bitisNedeni = '';
  bool _odulVerildi = false;
  final List<String> _sonInsanKonular = [];
  GeoCard? _ucanKart;
  int _ucusAnahtari = 0;
  int _rakipKalanSure = 0;
  Timer? _cografiEfektZamanlayici;
  CografiEfekt? _cografiEfekt;
  int _cografiEfektAnahtari = 0;

  MasaOyuncusu get _sen => _oyuncular.first;
  List<MasaOyuncusu> get _rakipler => _oyuncular.skip(1).toList();

  @override
  void initState() {
    super.initState();
    unawaited(oyunMasasiTamEkranAc());
    _yeniEl();
    _sayaciBaslat();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _cografiEfektZamanlayici?.cancel();
    unawaited(oyunMasasiTamEkranKapat());
    super.dispose();
  }

  void _yeniEl() {
    _timer?.cancel();
    _oyuncular = [
      MasaOyuncusu(
        ad: profil.value.gorunenAd,
        renk: profil.value.renkDegeri,
        simge: profil.value.simge,
        ben: true,
      ),
      MasaOyuncusu(
        ad: 'Rota',
        renk: const Color(0xffe76f51),
        simge: Icons.explore_rounded,
        basari: 37,
        jeton: robotJetonu(_random),
      ),
      MasaOyuncusu(
        ad: 'Zirve',
        renk: const Color(0xff9ca7b8),
        simge: Icons.landscape_rounded,
        basari: 43,
        jeton: robotJetonu(_random),
      ),
      MasaOyuncusu(
        ad: 'Delta',
        renk: const Color(0xff68a5ad),
        simge: Icons.water_rounded,
        basari: 31,
        jeton: robotJetonu(_random),
      ),
    ];
    _deste = yeniDeste(_random, masa: widget.masa, ders: _ders, konu: _konu)
      ..shuffle(_random);
    _kenar.clear();
    for (final oyuncu in _oyuncular) {
      _eliTamamla(oyuncu);
    }
    _asama = OyunAsamasi.cevapSec;
    _aktifRakip = null;
    _kazanan = null;
    _bitisNedeni = '';
    _yanlisKart = null;
    _dogruCevap = null;
    _odulVerildi = false;
    _sonInsanKonular.clear();
    _ucanKart = null;
    _ucusAnahtari = 0;
    _rakipKalanSure = 0;
    _cografiEfektZamanlayici?.cancel();
    _cografiEfekt = null;
    _cografiEfektAnahtari = 0;
    _insanSorusuSec();
    _mesaj = 'Sıra sende. Cevap taşını kutuya sürükle.';
  }

  GeoCard? _destedenAl() {
    if (_deste.isEmpty) return null;
    return _deste.removeLast();
  }

  void _eliTamamla(MasaOyuncusu oyuncu) {
    // Konu seçiliyse oyuncunun eline öncelikle o konunun taşları gelir;
    // rakipler desteden sırayla çeker.
    final konu = _konu;
    if (konu != null && identical(oyuncu, _sen)) {
      while (oyuncu.el.length < okeyElTasSayisi && _deste.isNotEmpty) {
        final sira = _deste.lastIndexWhere((kart) => kart.konu == konu);
        oyuncu.el.add(sira < 0 ? _deste.removeLast() : _deste.removeAt(sira));
      }
      return;
    }
    eliOtomatikTamamla(oyuncu.el, _deste);
  }

  void _insanSorusuSec() {
    if (_sen.el.isEmpty) _eliTamamla(_sen);
    final yeniKartlar = _sen.el
        .where((kart) => !_sen.dogruKartlar.any((dogru) => dogru.id == kart.id))
        .toList();
    final adaylar = yeniKartlar.isEmpty ? _sen.el : yeniKartlar;
    final konuKartlari = adaylar.where((kart) => kart.konu == _konu).toList();
    if (konuKartlari.isNotEmpty) {
      _soru = konuKartlari[_random.nextInt(konuKartlari.length)];
      return;
    }
    final secenekler = adaylar;
    final farkliKonular = secenekler
        .where((kart) => !_sonInsanKonular.contains(kart.konu))
        .toList();
    final havuz = farkliKonular.isEmpty ? secenekler : farkliKonular;
    _soru = havuz[_random.nextInt(havuz.length)];
    _sonInsanKonular.add(_soru.konu);
    if (_sonInsanKonular.length > 2) {
      _sonInsanKonular.removeAt(0);
    }
  }

  void _sayaciBaslat() {
    _timer?.cancel();
    _sure = turSuresi;
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted ||
          _asama == OyunAsamasi.rakipler ||
          _asama == OyunAsamasi.bitti)
        return;
      if (_sure <= 1) {
        timer.cancel();
        setState(() {
          _sure = 0;
          _mesaj = 'Süre doldu. Bu turda doğru taş işlenmedi.';
          SesEfektleri.cal(Ses.sure);
          titret(guclu: true);
          _yanlisKart = null;
          _dogruCevap = _soru;
        });
        _sureBitti();
      } else {
        setState(() => _sure--);
        if (_sure <= 5) SesEfektleri.cal(Ses.tik, duzey: .6);
      }
    });
  }

  void _sureBitti() {
    Future<void>.delayed(dogruCevapGosterimSuresi, () async {
      if (!mounted || _asama == OyunAsamasi.bitti) return;
      if (_asama == OyunAsamasi.cevapSec && _sen.el.isNotEmpty) {
        final atilan = _sen.el.last;
        _sen.el.remove(atilan);
        _kenar.add(atilan);
        if (_kenar.length > 3) _kenar.removeAt(0);
        _eliTamamla(_sen);
      }
      if (_deste.isEmpty) {
        _desteBitti();
      } else {
        await _rakipTurlari();
      }
    });
  }

  void _dogruKartiIsle(MasaOyuncusu oyuncu, GeoCard kart, int puan) {
    oyuncu.dogruKartlar.add(kart);
    oyuncu.puan += puan;
    if (oyuncu.dogruKartlar.length == acmaDogru) {
      if (oyuncu == _sen) {
        oyuncu.acmaHazir = true;
      } else {
        oyuncu.acildi = true;
      }
    } else if (oyuncu.acildi && oyuncu.dogruKartlar.length > acmaDogru) {
      oyuncu.islenenKartlar.add(kart);
    }
  }

  void _cevapSec(GeoCard kart) {
    if (_asama != OyunAsamasi.cevapSec) return;
    if (kart.id != _soru.id) {
      _timer?.cancel();
      setState(() {
        _sen.el.remove(kart);
        _kenar.add(kart);
        if (_kenar.length > 3) _kenar.removeAt(0);
        _eliTamamla(_sen);
        _yanlisKart = kart.id;
        _dogruCevap = _soru;
        _asama = OyunAsamasi.rakipler;
        _mesaj =
            'Yanlış taş atıldı. Doğru cevabı incele, sıra rakiplere geçiyor.';
      });
      SesEfektleri.cal(Ses.yanlis);
      titret(guclu: true);
      Future<void>.delayed(const Duration(milliseconds: 1150), () {
        if (!mounted || _yanlisKart != kart.id) return;
        setState(() => _yanlisKart = null);
      });
      // Doğru cevap 5 saniye masada kalır; rakipler ondan sonra oynar.
      Future<void>.delayed(dogruCevapGosterimSuresi, () async {
        if (!mounted || _asama == OyunAsamasi.bitti) return;
        if (_deste.isEmpty) {
          _desteBitti();
        } else {
          await _rakipTurlari();
        }
      });
      return;
    }
    _timer?.cancel();
    final puan = 100 + (_sure * 5);
    final jetonKazanci = 8 + _sure;
    final cografiEfekt = cografiEfektIcin(kart);
    setState(() {
      _sen.el.remove(kart);
      _dogruKartiIsle(_sen, kart, puan);
      _eliTamamla(_sen);
      widget.jeton.value += jetonKazanci;
      _ucanKart = kart;
      _ucusAnahtari++;
      _cografiEfekt = cografiEfekt;
      _cografiEfektAnahtari++;
      _yanlisKart = null;
      _asama = _sen.acmaHazir ? OyunAsamasi.eliAc : OyunAsamasi.rakipler;
      if (_sen.dogruKartlar.length == acmaDogru) {
        _mesaj = '10 doğru tamamlandı. Elini Aç seçeneğine dokun.';
      } else if (_sen.acildi) {
        _mesaj =
            'Taş işlendi! +' +
            puan.toString() +
            ' puan ve +' +
            jetonKazanci.toString() +
            ' jeton.';
      } else {
        _mesaj =
            'Doğru! +' +
            puan.toString() +
            ' puan ve +' +
            jetonKazanci.toString() +
            ' jeton. Sıra sağdaki oyuncuya geçiyor.';
      }
    });
    SesEfektleri.cal(Ses.dogru);
    titret();
    _cografiEfektZamanlayici?.cancel();
    _cografiEfektZamanlayici = Timer(
      cografiEfektSuresi + const Duration(milliseconds: 60),
      () {
        if (mounted) setState(() => _cografiEfekt = null);
      },
    );
    if (_sen.dogruKartlar.length >= bitisDogru) {
      Future<void>.delayed(const Duration(milliseconds: 700), () {
        if (mounted) _oyunuBitir(_sen, '16. doğru taş işlendi.');
      });
      return;
    }
    if (_deste.isEmpty) {
      Future<void>.delayed(const Duration(milliseconds: 700), () {
        if (mounted) _desteBitti();
      });
      return;
    }
    Future<void>.delayed(const Duration(milliseconds: 720), () {
      if (!mounted || _ucanKart?.id != kart.id) return;
      setState(() => _ucanKart = null);
    });
    if (!_sen.acmaHazir) {
      Future<void>.delayed(const Duration(milliseconds: 700), () async {
        if (mounted && _asama == OyunAsamasi.rakipler) await _rakipTurlari();
      });
    }
  }

  void _eliAc() {
    if (_asama != OyunAsamasi.eliAc || !_sen.acmaHazir) return;
    setState(() {
      _sen.acildi = true;
      _sen.acmaHazir = false;
      SesEfektleri.cal(Ses.elac);
      _asama = OyunAsamasi.rakipler;
      _mesaj = 'Elin açıldı. Sıra sağdaki oyuncuya geçiyor.';
    });
    Future<void>.delayed(const Duration(milliseconds: 500), () async {
      if (mounted && _asama == OyunAsamasi.rakipler) await _rakipTurlari();
    });
  }

  void _kartAt(GeoCard kart) {
    if (_asama != OyunAsamasi.kartAt) return;
    setState(() {
      _sen.el.remove(kart);
      _kenar.add(kart);
      if (_kenar.length > 3) _kenar.removeAt(0);
    });
    if (_sen.dogruKartlar.length >= bitisDogru) {
      _oyunuBitir(_sen, '16. doğru taş işlendi.');
    } else if (_deste.isEmpty) {
      _desteBitti();
    } else {
      _rakipTurlari();
    }
  }

  Future<void> _rakipTurlari() async {
    if (!mounted || _asama == OyunAsamasi.bitti) return;
    _timer?.cancel();
    setState(() {
      _dogruCevap = null;
      _asama = OyunAsamasi.rakipler;
      _aktifRakip = 3;
      _rakipKalanSure = robotBeklemeSuresi;
      _mesaj = 'Rakipler soruyu inceliyor...';
    });
    for (final i in [3, 2, 1]) {
      if (!mounted || _asama == OyunAsamasi.bitti) return;
      _rakipSorusuSec(_oyuncular[i]);
      final beklemeBitti = await _rakibiBeklet(i);
      if (!beklemeBitti) return;
      _rakipHamlesi(_oyuncular[i]);
      if (_kazanan != null) return;
      if (_deste.isEmpty) {
        _desteBitti();
        return;
      }
    }
    if (!mounted) return;
    setState(() {
      _aktifRakip = null;
      _rakipKalanSure = 0;
      _asama = OyunAsamasi.cevapSec;
      _yanlisKart = null;
      _insanSorusuSec();
      _mesaj = 'Sıra sende. Cevap taşını kutuya sürükle.';
    });
    SesEfektleri.cal(Ses.sira);
    titret();
    _sayaciBaslat();
  }

  void _rakipSorusuSec(MasaOyuncusu rakip) {
    if (rakip.el.isEmpty) _eliTamamla(rakip);
    if (rakip.el.isEmpty) return;
    final yeniKartlar = rakip.el
        .where(
          (kart) => !rakip.dogruKartlar.any((dogru) => dogru.id == kart.id),
        )
        .toList();
    final hedefler = yeniKartlar.isEmpty ? rakip.el : yeniKartlar;
    setState(() => _soru = hedefler[_random.nextInt(hedefler.length)]);
  }

  Future<bool> _rakibiBeklet(int oyuncuIndeksi) async {
    for (var kalan = robotBeklemeSuresi; kalan > 0; kalan--) {
      if (!mounted || _asama == OyunAsamasi.bitti) return false;
      setState(() {
        _aktifRakip = oyuncuIndeksi;
        _rakipKalanSure = kalan;
        _mesaj =
            _oyuncular[oyuncuIndeksi].ad +
            ' düşünüyor... ' +
            kalan.toString() +
            ' sn';
      });
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    if (!mounted || _asama == OyunAsamasi.bitti) return false;
    setState(() => _rakipKalanSure = 0);
    return true;
  }

  void _rakipHamlesi(MasaOyuncusu rakip) {
    if (rakip.el.isEmpty) _eliTamamla(rakip);
    if (rakip.el.isEmpty) return;
    final hedef = rakip.el.any((kart) => kart.id == _soru.id)
        ? _soru
        : rakip.el[_random.nextInt(rakip.el.length)];
    final bilir = _random.nextInt(100) < rakip.basari;
    if (bilir) {
      SesEfektleri.cal(Ses.tas, duzey: .7);
      rakip.el.remove(hedef);
      _dogruKartiIsle(rakip, hedef, 100 + (_random.nextInt(13) * 5));
      _mesaj = rakip.ad + ' “' + hedef.cevap + '” taşını işledi.';
    } else {
      _mesaj = rakip.ad + ' soruyu pas geçti.';
    }
    if (!bilir && rakip.el.isNotEmpty) {
      _kenar.add(rakip.el.removeAt(_random.nextInt(rakip.el.length)));
      if (_kenar.length > 3) _kenar.removeAt(0);
    }
    _eliTamamla(rakip);
    if (rakip.dogruKartlar.length >= bitisDogru) {
      _oyunuBitir(rakip, '16. doğru taş işlendi.');
    } else {
      setState(() {});
    }
  }

  void _desteBitti() {
    final sirali = List<MasaOyuncusu>.of(_oyuncular)
      ..sort((a, b) {
        final fark = b.dogruKartlar.length.compareTo(a.dogruKartlar.length);
        return fark == 0 ? b.puan.compareTo(a.puan) : fark;
      });
    _oyunuBitir(sirali.first, 'Ortadaki deste tükendi.');
  }

  void _masadanAyril() {
    if (_asama == OyunAsamasi.bitti) return;
    unawaited(oyunMasasiTamEkranKapat());
    final rakipler = _oyuncular.where((oyuncu) => oyuncu != _sen).toList()
      ..sort((a, b) {
        final fark = b.dogruKartlar.length.compareTo(a.dogruKartlar.length);
        return fark == 0 ? b.puan.compareTo(a.puan) : fark;
      });
    _oyunuBitir(rakipler.first, 'Sen masadan ayrıldın. Bu eli kaybettin.');
  }

  void _oyunuBitir(MasaOyuncusu kazanan, String neden) {
    _timer?.cancel();
    if (kazanan == _sen && !_odulVerildi) {
      widget.jeton.value += widget.masa.odul;
      _odulVerildi = true;
    } else if (kazanan != _sen && !_odulVerildi) {
      kazanan.jeton += widget.masa.odul;
      _odulVerildi = true;
    }
    setState(() {
      _kazanan = kazanan;
      SesEfektleri.cal(kazanan == _sen ? Ses.zafer : Ses.yenilgi);
      _bitisNedeni = neden;
      _aktifRakip = null;
      _rakipKalanSure = 0;
      _asama = OyunAsamasi.bitti;
    });
    // El bitti: sonuç bir an görünsün, ardından geçiş reklamı.
    Timer(const Duration(milliseconds: 1800), () {
      if (mounted) unawaited(gecisReklamiGoster());
    });
  }

  void _yenidenOyna() {
    setState(_yeniEl);
    _sayaciBaslat();
  }

  @override
  Widget build(BuildContext context) {
    if (_asama == OyunAsamasi.bitti && _kazanan != null) {
      return OkeySonucEkrani(
        masa: widget.masa,
        oyuncular: _oyuncular,
        kazanan: _kazanan!,
        neden: _bitisNedeni,
        jeton: widget.jeton,
        tekrar: _yenidenOyna,
        cikis: () => Navigator.of(context).pop(),
      );
    }
    return Scaffold(
      backgroundColor: const Color(0xff3e291f),
      body: _SohbetTarziMasa(
        masa: widget.masa,
        jeton: widget.jeton,
        oyuncular: _oyuncular,
        soru: _soru,
        asama: _asama,
        sure: _sure,
        rakipKalanSure: _rakipKalanSure,
        aktifRakip: _aktifRakip,
        deste: _deste.length,
        atiklar: _kenar,
        mesaj: _mesaj,
        yanlis: _yanlisKart,
        dogruCevap: _dogruCevap,
        ucanKart: _ucanKart,
        ucusAnahtari: _ucusAnahtari,
        cografiEfekt: _cografiEfekt,
        cografiEfektAnahtari: _cografiEfektAnahtari,
        onCikis: _masadanAyril,
        onDeste: () {},
        onEliAc: _eliAc,
        onKart: (kart) {
          if (_asama == OyunAsamasi.cevapSec) _cevapSec(kart);
        },
      ),
    );
  }
}

class _SohbetTarziMasa extends StatefulWidget {
  const _SohbetTarziMasa({
    required this.masa,
    required this.jeton,
    required this.oyuncular,
    required this.soru,
    required this.asama,
    required this.sure,
    required this.rakipKalanSure,
    required this.aktifRakip,
    required this.deste,
    required this.atiklar,
    required this.mesaj,
    required this.yanlis,
    this.dogruCevap,
    required this.ucanKart,
    required this.ucusAnahtari,
    required this.cografiEfekt,
    required this.cografiEfektAnahtari,
    required this.onCikis,
    required this.onDeste,
    required this.onEliAc,
    required this.onKart,
  });

  final SanalMasa masa;
  final ValueNotifier<int> jeton;
  final List<MasaOyuncusu> oyuncular;
  final GeoCard soru;
  final OyunAsamasi asama;
  final int sure;
  final int rakipKalanSure;
  final int? aktifRakip;
  final int deste;
  final List<GeoCard> atiklar;
  final String mesaj;
  final String? yanlis;
  final GeoCard? dogruCevap;
  final GeoCard? ucanKart;
  final int ucusAnahtari;
  final CografiEfekt? cografiEfekt;
  final int cografiEfektAnahtari;
  final VoidCallback onCikis;
  final VoidCallback onDeste;
  final VoidCallback onEliAc;
  final ValueChanged<GeoCard> onKart;

  @override
  State<_SohbetTarziMasa> createState() => _SohbetTarziMasaState();
}

class _SohbetTarziMasaState extends State<_SohbetTarziMasa> {
  int? _oncekiAktifKoltuk;
  int _gecisAnahtari = 0;
  bool? _sonAcik;
  int? _acilisAnahtari;

  int _aktifKoltuk(_SohbetTarziMasa masa) =>
      masa.asama == OyunAsamasi.rakipler ? (masa.aktifRakip ?? 3) : 0;

  @override
  void initState() {
    super.initState();
    _oncekiAktifKoltuk = _aktifKoltuk(widget);
  }

  @override
  void didUpdateWidget(covariant _SohbetTarziMasa oldWidget) {
    super.didUpdateWidget(oldWidget);
    final onceki = _aktifKoltuk(oldWidget);
    final yeni = _aktifKoltuk(widget);
    if (onceki != yeni) {
      _oncekiAktifKoltuk = onceki;
      _gecisAnahtari++;
    }
  }

  @override
  Widget build(BuildContext context) {
    final masa = widget.masa;
    final jeton = widget.jeton;
    final oyuncular = widget.oyuncular;
    final soru = widget.soru;
    final asama = widget.asama;
    final sure = widget.sure;
    final rakipKalanSure = widget.rakipKalanSure;
    final aktifRakip = widget.aktifRakip;
    final deste = widget.deste;
    final atiklar = widget.atiklar;
    final mesaj = widget.mesaj;
    final yanlis = widget.yanlis;
    final ucanKart = widget.ucanKart;
    final ucusAnahtari = widget.ucusAnahtari;
    final cografiEfekt = widget.cografiEfekt;
    final cografiEfektAnahtari = widget.cografiEfektAnahtari;
    final onCikis = widget.onCikis;
    final onDeste = widget.onDeste;
    final onEliAc = widget.onEliAc;
    final onKart = widget.onKart;
    final aktifKoltuk = _aktifKoltuk(widget);
    final oncekiAktifKoltuk = _oncekiAktifKoltuk ?? aktifKoltuk;
    final sen = oyuncular.first;
    // El açıldığı an taşlar masaya serilir (bir kez oynayan gösteri).
    if (_sonAcik == false && sen.acildi) {
      _acilisAnahtari = (_acilisAnahtari ?? 0) + 1;
    }
    _sonAcik = sen.acildi;
    return LayoutBuilder(
      builder: (context, sinirlar) {
        final duzen = MasaDuzeni(sinirlar.biggest);
        final compact = duzen.compact;
        final dogruCevap = widget.dogruCevap;
        return Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(
              child: _OrtakMasaSahnesi(
                oyuncular: oyuncular,
                aktifKoltuk: aktifKoltuk,
                compact: compact,
                onCikis: onCikis,
                sureCubugu: _MasaSureCubugu(
                  sure: sure,
                  robotSuresi: rakipKalanSure,
                  rakipSirasi: asama == OyunAsamasi.rakipler,
                  compact: compact,
                ),
              ),
            ),
            Positioned.fill(
              child: _HaritaVurgusu(
                ogeler: dogruCevap != null
                    ? cevapVurgulari(dogruCevap)
                    : soruVurgulari(soru),
                pin: dogruCevap != null ? null : soru.harita,
                anahtar: dogruCevap != null
                    ? 'dogru-${dogruCevap.id}'
                    : 'soru-${soru.id}',
              ),
            ),
            Positioned.fromRect(
              rect: duzen.soru,
              child: dogruCevap != null
                  ? _DogruCevapGosterimi(kart: dogruCevap, compact: compact)
                  : _YalinMasaSorusu(soru: soru, compact: compact),
            ),
            Positioned(
              top: duzen.soru.top + 4,
              left: duzen.soru.right + 6,
              child: _KalanSoruSayaci(sayi: deste, compact: compact),
            ),
            if (sen.acildi)
              Positioned(
                top: duzen.kutu.top,
                right: sinirlar.maxWidth - duzen.kutu.left + 6,
                child: _AcikElKutusu(
                  duzen: duzen,
                  child: _MasaAcikElGosterimi(
                    kartlar: sen.dogruKartlar,
                    islenen: sen.islenenKartlar,
                    acikMi: true,
                    compact: compact,
                  ),
                ),
              ),
            Positioned.fromRect(
              rect: duzen.birakmaAlani,
              child: DragTarget<GeoCard>(
                onWillAccept: (_) => asama == OyunAsamasi.cevapSec,
                onAccept: onKart,
                builder: (context, adaylar, _) {
                  final yanlisCevap = yanlis != null;
                  return _BirakmaAlani(
                    duzen: duzen,
                    adaylarVar: adaylar.isNotEmpty,
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        _MasaBirakmaKutusu(
                          baslik: yanlisCevap
                              ? 'YANLIŞ CEVAP'
                              : 'CEVAP TAŞINI BURAYA BIRAK',
                          aciklama: yanlisCevap
                              ? 'Sıra rakiplere geçti'
                              : adaylar.isNotEmpty
                              ? 'Bırak: cevap kontrol ediliyor'
                              : 'Taşı sürükle ve kutuya bırak',
                          vurgulu: adaylar.isNotEmpty,
                          aktif: asama == OyunAsamasi.cevapSec,
                          yanlis: yanlisCevap,
                          compact: compact,
                        ),
                        if (yanlisCevap)
                          Positioned.fill(
                            child: IgnorePointer(
                              child: _YanlisCevapEfekti(
                                anahtar: yanlis!,
                                compact: compact,
                              ),
                            ),
                          ),
                      ],
                    ),
                  );
                },
              ),
            ),
            Positioned(
              right: compact ? 28 : 42,
              bottom: compact ? 77 : 97,
              child: _MasaAtikAlani(kartlar: atiklar, compact: compact),
            ),
            Positioned(
              left: sinirlar.maxWidth * .5 - (compact ? 295 : 410),
              bottom: compact ? 2 : 6,
              child: _CanliAltOyuncuAlani(
                oyuncu: sen,
                aktif: aktifKoltuk == 0,
                kartlar: sen.el,
                dogruKartlar: sen.dogruKartlar,
                elAcik: sen.acildi,
                asama: asama,
                compact: compact,
              ),
            ),
            Positioned.fill(
              child: IgnorePointer(
                child: _SiraGecisEfekti(
                  aktifKoltuk: aktifKoltuk,
                  oncekiKoltuk: oncekiAktifKoltuk,
                  anahtar: _gecisAnahtari,
                  compact: compact,
                ),
              ),
            ),
            if (ucanKart != null)
              Positioned.fill(
                child: IgnorePointer(
                  child: _DogruTasUcusEfekti(
                    kart: ucanKart!,
                    anahtar: ucusAnahtari,
                    compact: compact,
                  ),
                ),
              ),
            if (cografiEfekt != null)
              Positioned.fill(
                child: IgnorePointer(
                  child: _CografiSekilEfekti(
                    efekt: cografiEfekt,
                    anahtar: cografiEfektAnahtari,
                    compact: compact,
                  ),
                ),
              ),
            if (_acilisAnahtari != null)
              Positioned.fromRect(
                rect: duzen.harita,
                child: IgnorePointer(
                  child: _MasayaAcilanEl(
                    key: ValueKey(_acilisAnahtari),
                    kartlar: sen.dogruKartlar.take(acmaDogru).toList(),
                    compact: compact,
                  ),
                ),
              ),
            if (asama == OyunAsamasi.eliAc)
              Positioned.fromRect(
                rect: duzen.harita,
                child: Center(
                  child: _ElAcDugmesi(onTap: onEliAc, compact: compact),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Çevrimiçi ve bilgisayarla oynama modlarının ortak masa kabuğu.
/// Oyuncu konumları, rakip ıstakaları, reklam şeridi ve süre alanı burada tek
/// kez tanımlanır; böylece iki modun görünümü birbirinden kopmaz.
class _OrtakMasaSahnesi extends StatelessWidget {
  const _OrtakMasaSahnesi({
    required this.oyuncular,
    required this.aktifKoltuk,
    required this.compact,
    required this.onCikis,
    required this.sureCubugu,
  });

  final List<MasaOyuncusu> oyuncular;
  final int aktifKoltuk;
  final bool compact;
  final VoidCallback onCikis;
  final Widget sureCubugu;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, sinirlar) {
      final genislik = sinirlar.maxWidth;
      final yukseklik = sinirlar.maxHeight;
      final afis = MasaDuzeni.afisBoyutu(Size(genislik, yukseklik));
      // Üst rayın iç yüksekliği: süre, üst rakip ve ıstaka bu bandın içinde.
      final rayYuk = afis == null
          ? 0.0
          : yukseklik * masaUstRayi(Size(genislik, yukseklik)).ic - 2;
      final yarim = afis == null ? 0.0 : afis.width / 2 + 10;
      return Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: CustomPaint(
              painter: const _OkeySalonCizici(),
              child: const SizedBox.expand(),
            ),
          ),
          Positioned.fill(child: _MasaCerceveReklamSeridi(compact: compact)),
          const Positioned.fill(
            child: IgnorePointer(
              child: RepaintBoundary(child: _MasaIsikEfekti()),
            ),
          ),
          Positioned(
            top: compact ? 4 : 10,
            left: compact ? 7 : 14,
            child: _MasaMenuDugmesi(compact: compact, onTap: onCikis),
          ),
          Positioned(
            top: compact ? 4 : 10,
            right: compact ? 12 : 26,
            child: _MasadanCikDugmesi(compact: compact, onTap: onCikis),
          ),
          if (afis != null) ...[
            // Dışa doğru kalınlaştırılmış üst rayın tam ortasında gerçek
            // AdMob afişi. Ayrı kutu yok; afiş rayın içine sabit oturur.
            // Yüklenene kadar rayın kendi süs yazısı görünür.
            Positioned(
              top: MasaDuzeni.afisUst,
              left: genislik / 2 - afis.width / 2,
              width: afis.width,
              height: afis.height,
              child: ReklamAfisi(boyut: afis),
            ),
            // Süre ve üst rakip reklamın solunda.
            Positioned(
              top: 0,
              height: rayYuk,
              left: compact ? 52 : 70,
              right: genislik / 2 + yarim,
              child: Align(
                alignment: Alignment.centerRight,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        height: compact ? 20 : 28,
                        child: FittedBox(child: sureCubugu),
                      ),
                      SizedBox(width: compact ? 8 : 12),
                      _MasaUstOyuncu(
                        oyuncu: oyuncular[2],
                        aktif: aktifKoltuk == 2,
                        compact: compact,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            // Üst rakibin ıstakası reklamın sağında.
            Positioned(
              top: 0,
              height: rayYuk,
              left: genislik / 2 + yarim,
              right: compact ? 104 : 140,
              child: Align(
                alignment: Alignment.centerLeft,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: SizedBox(
                    height: compact ? 22 : 32,
                    child: FittedBox(
                      child: _RakipSponsorIstakasi(
                        oyuncu: oyuncular[2],
                        aktif: aktifKoltuk == 2,
                        compact: compact,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ] else
            Positioned(
              top: compact ? 3 : 6,
              left: 0,
              right: 0,
              child: Center(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      height: compact ? 20 : 28,
                      child: FittedBox(child: sureCubugu),
                    ),
                    SizedBox(width: compact ? 8 : 12),
                    _MasaUstOyuncu(
                      oyuncu: oyuncular[2],
                      aktif: aktifKoltuk == 2,
                      compact: compact,
                    ),
                    SizedBox(width: compact ? 8 : 12),
                    SizedBox(
                      height: compact ? 22 : 32,
                      child: FittedBox(
                        child: _RakipSponsorIstakasi(
                          oyuncu: oyuncular[2],
                          aktif: aktifKoltuk == 2,
                          compact: compact,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          Positioned(
            left: compact ? 5 : 13,
            top: yukseklik * .2,
            child: _MasaKenarOyuncusu(
              oyuncu: oyuncular[1],
              aktif: aktifKoltuk == 1,
              sol: true,
              compact: compact,
            ),
          ),
          Positioned(
            right: compact ? 5 : 13,
            top: yukseklik * .2,
            child: _MasaKenarOyuncusu(
              oyuncu: oyuncular[3],
              aktif: aktifKoltuk == 3,
              sol: false,
              compact: compact,
            ),
          ),
          Positioned(
            left: compact ? 67 : 91,
            top: yukseklik * .2,
            child: RotatedBox(
              quarterTurns: 3,
              child: _RakipSponsorIstakasi(
                oyuncu: oyuncular[1],
                aktif: aktifKoltuk == 1,
                compact: compact,
              ),
            ),
          ),
          Positioned(
            right: compact ? 67 : 91,
            top: yukseklik * .2,
            child: RotatedBox(
              quarterTurns: 1,
              child: _RakipSponsorIstakasi(
                oyuncu: oyuncular[3],
                aktif: aktifKoltuk == 3,
                compact: compact,
              ),
            ),
          ),
        ],
      );
    },
  );
}

/// Masanın üstünde dolaşan ışıklar: keçe kenarında koşan neon şerit, tepede
/// nefes alan spot ışığı ve kenarlarda yükselen parıltılar. Masa ve harita
/// şekline dokunmaz; yalnızca üstüne ışık boyar.
class _MasaIsikEfekti extends StatefulWidget {
  const _MasaIsikEfekti();

  @override
  State<_MasaIsikEfekti> createState() => _MasaIsikEfektiState();
}

class _MasaIsikEfektiState extends State<_MasaIsikEfekti>
    with SingleTickerProviderStateMixin {
  late final AnimationController _zaman = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 8),
  )..repeat();

  @override
  void dispose() {
    _zaman.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _MasaIsikCizici(_zaman),
    child: const SizedBox.expand(),
  );
}

class _MasaIsikCizici extends CustomPainter {
  _MasaIsikCizici(this.zaman) : super(repaint: zaman);

  final Animation<double> zaman;

  @override
  void paint(Canvas canvas, Size size) {
    final t = zaman.value;
    final g = size.width, y = size.height;
    final ray = masaUstRayi(size);
    final kece = Path()
      ..moveTo(g * .155, y * ray.ic)
      ..lineTo(g * .845, y * ray.ic)
      ..lineTo(g * .905, y * .855)
      ..lineTo(g * .095, y * .855)
      ..close();
    final dis = Path()
      ..moveTo(g * .105, y * ray.dis)
      ..lineTo(g * .895, y * ray.dis)
      ..lineTo(g * .975, y * .952)
      ..lineTo(g * .025, y * .952)
      ..close();

    // Tepedeki spot ışığı yavaşça nefes alır.
    final nefes = .5 + .5 * sin(t * 2 * pi);
    final spot = Offset(g / 2, y * .02);
    canvas.drawCircle(
      spot,
      y * .9,
      Paint()
        ..shader = ui.Gradient.radial(spot, y * .9, [
          const Color(0xff9d7bff).withValues(alpha: .10 + .06 * nefes),
          const Color(0xff9d7bff).withValues(alpha: 0),
        ]),
    );

    // Keçe ve dış çerçeve kenarında birbirini kovalayan neon şeritler.
    void kosanIsik(Path yol, double baslangic, Color renk, double kalinlik) {
      for (final olcu in yol.computeMetrics()) {
        final uzunluk = olcu.length;
        final bas = ((t + baslangic) % 1) * uzunluk;
        final parca = uzunluk * .22;
        Path seg = olcu.extractPath(bas, min(uzunluk, bas + parca));
        if (bas + parca > uzunluk) {
          seg.addPath(olcu.extractPath(0, bas + parca - uzunluk), Offset.zero);
        }
        canvas.drawPath(
          seg,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeCap = StrokeCap.round
            ..strokeWidth = kalinlik * 3.2
            ..color = renk.withValues(alpha: .6)
            ..maskFilter = MaskFilter.blur(BlurStyle.normal, kalinlik * 2.4),
        );
        canvas.drawPath(
          seg,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeCap = StrokeCap.round
            ..strokeWidth = kalinlik
            ..color = Color.lerp(renk, Colors.white, .5)!,
        );
      }
    }

    final kalin = max(2.4, size.shortestSide * .007);
    kosanIsik(kece, 0, const Color(0xffffc83d), kalin);
    kosanIsik(kece, .5, const Color(0xffff4fd8), kalin);
    kosanIsik(dis, .25, const Color(0xff4ff0ff), kalin * 1.2);

    // Kenarlarda yükselen parıltılar (keçenin dışında).
    final rastgele = Random(11);
    for (var i = 0; i < 22; i++) {
      final solda = i.isEven;
      final x = solda
          ? g * (.005 + rastgele.nextDouble() * .09)
          : g * (.905 + rastgele.nextDouble() * .09);
      final hiz = .6 + rastgele.nextDouble() * .8;
      final faz = rastgele.nextDouble();
      final ilerleme = (t * hiz + faz) % 1;
      final py = y * (1 - ilerleme);
      final parlak = sin(ilerleme * pi);
      final renk = [
        const Color(0xffffd86b),
        const Color(0xff7ef3ff),
        const Color(0xffff8be6),
      ][i % 3];
      canvas.drawCircle(
        Offset(x + sin((ilerleme + faz) * 2 * pi) * 4, py),
        1 + rastgele.nextDouble() * 1.8,
        Paint()
          ..color = renk.withValues(alpha: .65 * parlak)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.5),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _MasaIsikCizici eski) => false;
}

class _OkeySalonCizici extends CustomPainter {
  const _OkeySalonCizici();

  @override
  void paint(Canvas canvas, Size size) {
    final oda = Rect.fromLTWH(0, 0, size.width, size.height);
    final ray = masaUstRayi(size);
    canvas.drawRect(
      oda,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xff241056), Color(0xff07031a)],
        ).createShader(oda),
    );
    // Masanın dışındaki kahvehane, oyunu boğmadan sıcak ve derin bir arka plan
    // verir. Bu katman yalnızca çerçevenin dışında görünür.
    canvas.drawRect(
      oda,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(0, -1.15),
          radius: 1.15,
          colors: [
            const Color(0xff9666e9).withValues(alpha: .30),
            const Color(0xff1c103f).withValues(alpha: .04),
            const Color(0xff0a0617).withValues(alpha: .72),
          ],
          stops: const [0, .48, 1],
        ).createShader(oda),
    );
    final panelBoya = Paint()..color = const Color(0x181a0e3d);
    for (var i = 0; i < 9; i++) {
      final x = size.width * i / 9;
      canvas.drawRect(
        Rect.fromLTWH(x, 0, max(1, size.width * .006), size.height),
        panelBoya,
      );
    }
    final altAhsap = Rect.fromLTWH(
      0,
      size.height * .86,
      size.width,
      size.height * .14,
    );
    canvas.drawRect(
      altAhsap,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xff2d1964), Color(0xff100a26)],
        ).createShader(altAhsap),
    );
    final dis = Path()
      ..moveTo(size.width * .105, size.height * ray.dis)
      ..lineTo(size.width * .895, size.height * ray.dis)
      ..lineTo(size.width * .975, size.height * .952)
      ..lineTo(size.width * .025, size.height * .952)
      ..close();
    // Kabarık dış ahşabın zemine düşen gölgesi, ortadaki alanı bir kademe
    // aşağıda gösterir.
    canvas.drawPath(
      dis.shift(Offset(0, size.height * .015)),
      Paint()
        ..color = const Color(0xaa0f0822)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8),
    );
    canvas.drawPath(
      dis,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xff44238e), Color(0xff201049), Color(0xff120a2a)],
          stops: [0, .52, 1],
        ).createShader(oda),
    );
    canvas.drawPath(
      dis,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = max(2, size.shortestSide * .006)
        ..color = const Color(0xff4ff0ff).withValues(alpha: .85),
    );
    // Keçenin çevresindeki dört ayrı yüzey, masayı tek parça düz bir
    // trapez olmaktan çıkarıp yükseltilmiş gerçek ahşap raylara dönüştürür.
    final ustRay = Path()
      ..moveTo(size.width * .105, size.height * ray.dis)
      ..lineTo(size.width * .895, size.height * ray.dis)
      ..lineTo(size.width * .845, size.height * ray.ic)
      ..lineTo(size.width * .155, size.height * ray.ic)
      ..close();
    final solRay = Path()
      ..moveTo(size.width * .105, size.height * ray.dis)
      ..lineTo(size.width * .155, size.height * ray.ic)
      ..lineTo(size.width * .095, size.height * .855)
      ..lineTo(size.width * .025, size.height * .952)
      ..close();
    final sagRay = Path()
      ..moveTo(size.width * .895, size.height * ray.dis)
      ..lineTo(size.width * .845, size.height * ray.ic)
      ..lineTo(size.width * .905, size.height * .855)
      ..lineTo(size.width * .975, size.height * .952)
      ..close();
    final altRay = Path()
      ..moveTo(size.width * .095, size.height * .855)
      ..lineTo(size.width * .905, size.height * .855)
      ..lineTo(size.width * .975, size.height * .952)
      ..lineTo(size.width * .025, size.height * .952)
      ..close();
    final ahsap = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0xff6532c8), Color(0xff2a1562), Color(0xff150a34)],
      ).createShader(oda);
    canvas.drawPath(ustRay, ahsap);
    canvas.drawPath(solRay, ahsap);
    canvas.drawPath(sagRay, ahsap);
    canvas.drawPath(altRay, ahsap);
    final rayKenar = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = max(1.2, size.shortestSide * .0024)
      ..color = const Color(0xff9a6ee4).withValues(alpha: .68);
    canvas.drawPath(ustRay, rayKenar);
    canvas.drawPath(solRay, rayKenar);
    canvas.drawPath(sagRay, rayKenar);
    canvas.drawPath(altRay, rayKenar);

    final kece = Path()
      ..moveTo(size.width * .155, size.height * ray.ic)
      ..lineTo(size.width * .845, size.height * ray.ic)
      ..lineTo(size.width * .905, size.height * .855)
      ..lineTo(size.width * .095, size.height * .855)
      ..close();
    canvas.drawPath(
      kece.shift(Offset(0, size.height * .010)),
      Paint()..color = const Color(0xaa120a28),
    );
    canvas.drawPath(
      kece,
      Paint()
        ..shader = const RadialGradient(
          center: Alignment(0, -.1),
          radius: 1.15,
          colors: [Color(0xff2f74e0), Color(0xff1a43a8), Color(0xff0d2266)],
          stops: [0, .62, 1],
        ).createShader(oda),
    );
    canvas.drawPath(
      kece,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = max(2.4, size.shortestSide * .005)
        ..color = const Color(0xffffc83d).withValues(alpha: .9),
    );
    // Keçenin kenarlara doğru koyulaşması haritayı ortada öne çıkarır.
    canvas.drawPath(
      kece,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(0, -.05),
          radius: .95,
          colors: [
            Colors.transparent,
            const Color(0xff020a1d).withValues(alpha: .45),
          ],
          stops: const [.55, 1],
        ).createShader(oda),
    );
    _turkiyeKeceHaritasi(canvas, size, kece);
  }

  void _turkiyeKeceHaritasi(Canvas canvas, Size size, Path kece) {
    final harita = TurkiyeHaritasi.yuklu;
    if (harita == null) return;
    final alan = harita.yerlesim(masaHaritaKutusu(size));
    canvas.save();
    canvas.clipPath(kece);
    // Atlas havası veren soluk enlem-boylam ağı.
    final ag = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = const Color(0x2a9ff0e8);
    for (var boylam = 20.0; boylam <= 50; boylam += 2) {
      canvas.drawLine(
        harita.konum(alan, boylam, 46),
        harita.konum(alan, boylam, 32),
        ag,
      );
    }
    for (var enlem = 33.0; enlem <= 45; enlem += 2) {
      canvas.drawLine(
        harita.konum(alan, 18, enlem),
        harita.konum(alan, 52, enlem),
        ag,
      );
    }
    final yaziBoyu = (alan.width * .022).clamp(8.0, 15.0).toDouble();
    _denizYazisi(
      canvas,
      'KARADENİZ',
      harita.konum(alan, 34.6, 42.55),
      yaziBoyu,
    );
    _denizYazisi(canvas, 'AKDENİZ', harita.konum(alan, 31.2, 35.45), yaziBoyu);
    _denizYazisi(
      canvas,
      'EGE\nDENİZİ',
      harita.konum(alan, 25.15, 38.3),
      yaziBoyu * .8,
    );
    harita.ciz(canvas, alan, dolguOpakligi: .64, plakalar: true);
    canvas.restore();
  }

  void _denizYazisi(Canvas canvas, String metin, Offset merkez, double boy) {
    final yazi = TextPainter(
      text: TextSpan(
        text: ceviri(metin),
        style: TextStyle(
          color: const Color(0xffbff5ef).withValues(alpha: .42),
          fontSize: boy,
          fontStyle: FontStyle.italic,
          fontWeight: FontWeight.w700,
          letterSpacing: boy * .45,
          height: 1.15,
        ),
      ),
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
    )..layout();
    yazi.paint(canvas, merkez - Offset(yazi.width / 2, yazi.height / 2));
  }

  @override
  bool shouldRepaint(_OkeySalonCizici oldDelegate) => false;
}

/// Masanın dış ahşap çerçevesinde dolaşan, ileride gerçek kampanya verisiyle
/// değiştirilebilecek sponsor şeridi.
class _MasaCerceveReklamSeridi extends StatefulWidget {
  const _MasaCerceveReklamSeridi({required this.compact});

  final bool compact;

  @override
  State<_MasaCerceveReklamSeridi> createState() =>
      _MasaCerceveReklamSeridiState();
}

/// Üst merkezdeki reklam alanı, oyun başlığı yerine masanın doğal bir parçası
/// gibi duran küçük bir ahşap pano olarak gösterilir. Böylece masa adı ya da
/// fazladan bilgi, üst oyuncunun alanını kalabalıklaştırmaz.
class _UstReklamPanosi extends StatelessWidget {
  const _UstReklamPanosi({required this.compact});

  final bool compact;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Container(
        width: compact ? 150 : 220,
        height: compact ? 26 : 34,
        padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 12),
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            colors: [Color(0xff7849d1), Color(0xff341c71), Color(0xff6631cb)],
            stops: [0, .52, 1],
          ),
          borderRadius: BorderRadius.circular(compact ? 8 : 11),
          border: Border.all(color: const Color(0xffffcf71), width: 1.2),
          boxShadow: const [
            BoxShadow(
              color: Color(0x99000000),
              blurRadius: 7,
              offset: Offset(0, 2),
            ),
          ],
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.coffee_rounded,
              color: const Color(0xffffdc85),
              size: compact ? 13 : 18,
            ),
            SizedBox(width: compact ? 4 : 7),
            Text(
              compact ? 'REKLAM' : 'SPONSOR ALANI  •  REKLAM',
              style: TextStyle(
                color: const Color(0xffffe7ad),
                fontSize: compact ? 7 : 8,
                letterSpacing: compact ? .25 : .45,
                fontWeight: FontWeight.w900,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MasaCerceveReklamSeridiState extends State<_MasaCerceveReklamSeridi>
    with SingleTickerProviderStateMixin {
  late final AnimationController _denetleyici = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 18),
  )..repeat();

  @override
  void dispose() {
    _denetleyici.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: AnimatedBuilder(
      animation: _denetleyici,
      builder: (context, _) => CustomPaint(
        painter: _MasaCerceveReklamCizici(
          ilerleme: _denetleyici.value,
          compact: widget.compact,
        ),
        child: const SizedBox.expand(),
      ),
    ),
  );
}

class _MasaCerceveReklamCizici extends CustomPainter {
  const _MasaCerceveReklamCizici({
    required this.ilerleme,
    required this.compact,
  });

  final double ilerleme;
  final bool compact;

  @override
  void paint(Canvas canvas, Size size) {
    // Reklam yüzeyi ahşap rayın üst ve iki yan parçasını tamamen kaplar.
    // Üç ayrı ince şerit yerine köşelerde kopmayan tek bir U biçimli yüzey
    // çizildiği için reklam masanın çerçevesiyle bütün görünür.
    final ray = masaUstRayi(size);
    final sol = Path()
      ..moveTo(size.width * .025, size.height * .952)
      ..lineTo(size.width * .105, size.height * ray.dis)
      ..lineTo(size.width * .155, size.height * ray.ic)
      ..lineTo(size.width * .095, size.height * .855)
      ..close();
    final sag = Path()
      ..moveTo(size.width * .895, size.height * ray.dis)
      ..lineTo(size.width * .975, size.height * .952)
      ..lineTo(size.width * .905, size.height * .855)
      ..lineTo(size.width * .845, size.height * ray.ic)
      ..close();
    final ust = Path()
      ..moveTo(size.width * .105, size.height * ray.dis)
      ..lineTo(size.width * .895, size.height * ray.dis)
      ..lineTo(size.width * .845, size.height * ray.ic)
      ..lineTo(size.width * .155, size.height * ray.ic)
      ..close();
    final butunReklamYuzu = Path()
      ..moveTo(size.width * .025, size.height * .952)
      ..lineTo(size.width * .105, size.height * ray.dis)
      ..lineTo(size.width * .895, size.height * ray.dis)
      ..lineTo(size.width * .975, size.height * .952)
      ..lineTo(size.width * .905, size.height * .855)
      ..lineTo(size.width * .845, size.height * ray.ic)
      ..lineTo(size.width * .155, size.height * ray.ic)
      ..lineTo(size.width * .095, size.height * .855)
      ..close();
    _panelCiz(canvas, butunReklamYuzu);

    canvas.save();
    canvas.clipPath(sol);
    _dikeyYazi(canvas, size.width * .078, size.height * .07, size.height * .91);
    canvas.restore();

    canvas.save();
    canvas.clipPath(sag);
    _dikeyYazi(canvas, size.width * .922, size.height * .07, size.height * .91);
    canvas.restore();

    canvas.save();
    canvas.clipPath(ust);
    _yatayYazi(
      canvas,
      size.height * (ray.dis + ray.ic) / 2,
      size.width * .105,
      size.width * .895,
      false,
    );
    canvas.restore();
  }

  void _panelCiz(Canvas canvas, Path yol) {
    final dolgu = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xff8759d6), Color(0xff401c8d), Color(0xff261553)],
        stops: [0, .48, 1],
      ).createShader(yol.getBounds());
    final kenar = Paint()
      ..color = const Color(0xffffd47b)
      ..style = PaintingStyle.stroke
      ..strokeWidth = compact ? 1.4 : 2.2;
    canvas.drawPath(yol, dolgu);
    canvas.drawPath(yol, kenar);
  }

  TextPainter _yazi() {
    return TextPainter(
      text: TextSpan(
        text: ceviri(' ATLAS MASASI  •  KPSS  • '),
        style: TextStyle(
          color: const Color(0xffffdd83),
          fontSize: compact ? 7.5 : 10.5,
          fontWeight: FontWeight.w900,
          letterSpacing: compact ? .25 : .45,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
  }

  void _yatayYazi(
    Canvas canvas,
    double y,
    double baslangic,
    double bitis,
    bool ters,
  ) {
    final metin = _yazi();
    final birim = metin.width + 20;
    final kayma = (ilerleme * birim) % birim;
    for (var x = baslangic - birim - kayma; x < bitis + birim; x += birim) {
      metin.paint(
        canvas,
        Offset(ters ? bitis - (x - baslangic) : x, y - metin.height / 2),
      );
    }
  }

  void _dikeyYazi(Canvas canvas, double x, double ust, double alt) {
    canvas.save();
    canvas.translate(x, alt);
    canvas.rotate(-pi / 2);
    _yatayYazi(canvas, 0, 0, alt - ust, false);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_MasaCerceveReklamCizici oldDelegate) =>
      oldDelegate.ilerleme != ilerleme || oldDelegate.compact != compact;
}

class _KeceKesici extends CustomClipper<Path> {
  const _KeceKesici();

  @override
  Path getClip(Size size) => Path()
    ..moveTo(size.width * .155, size.height * masaUstRayi(size).ic)
    ..lineTo(size.width * .845, size.height * masaUstRayi(size).ic)
    ..lineTo(size.width * .905, size.height * .855)
    ..lineTo(size.width * .095, size.height * .855)
    ..close();

  @override
  bool shouldReclip(_KeceKesici oldClipper) => false;
}

class _MasaMenuDugmesi extends StatelessWidget {
  const _MasaMenuDugmesi({required this.compact, required this.onTap});
  final bool compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xaa132349),
      borderRadius: BorderRadius.circular(11),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(11),
        child: Padding(
          padding: EdgeInsets.all(compact ? 6 : 8),
          child: Icon(
            Icons.menu_rounded,
            color: const Color(0xffffdf8c),
            size: compact ? 20 : 25,
          ),
        ),
      ),
    );
  }
}

class _MasadanCikDugmesi extends StatelessWidget {
  const _MasadanCikDugmesi({required this.compact, required this.onTap});

  final bool compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: const Color(0xe07c2932),
    borderRadius: BorderRadius.circular(10),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 7 : 10,
          vertical: compact ? 5 : 7,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.logout_rounded,
              color: Colors.white,
              size: compact ? 15 : 18,
            ),
            SizedBox(width: compact ? 3 : 5),
            Text(
              'MASADAN ÇIK',
              style: TextStyle(
                color: Colors.white,
                fontSize: compact ? 7 : 9,
                fontWeight: FontWeight.w900,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _MasaUstBilgi extends StatelessWidget {
  const _MasaUstBilgi({
    required this.masa,
    required this.jeton,
    required this.compact,
  });
  final SanalMasa masa;
  final ValueNotifier<int> jeton;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 7 : 10,
        vertical: compact ? 4 : 6,
      ),
      decoration: BoxDecoration(
        color: const Color(0xdd361d76),
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: const Color(0xffb991f2)),
        boxShadow: const [BoxShadow(color: Color(0x66000000), blurRadius: 5)],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.table_restaurant_rounded,
            color: const Color(0xffffdc7a),
            size: compact ? 14 : 17,
          ),
          SizedBox(width: compact ? 4 : 6),
          Text(
            masa.ad,
            style: TextStyle(
              color: Colors.white,
              fontSize: compact ? 10 : 12,
              fontWeight: FontWeight.w900,
            ),
          ),
          SizedBox(width: compact ? 6 : 9),
          ValueListenableBuilder<int>(
            valueListenable: jeton,
            builder: (context, deger, _) => Text(
              '◉ ' + deger.toString(),
              style: TextStyle(
                color: const Color(0xffffd768),
                fontSize: compact ? 9 : 11,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Robot rakiplere verilen gerçekçi jeton bakiyesi.
int robotJetonu(Random rastgele) => 1500 + rastgele.nextInt(80) * 250;

/// 1.250 / 25,3 B gibi kısa jeton yazımı; dar kartlara sığar.
String kisaJeton(int jeton) {
  if (jeton < 100000) return binlikAyir(jeton);
  final bin = jeton / 1000;
  return '${bin.round()} B';
}

/// Oyuncu kartındaki ikinci satır: seviye ve herkesin gördüğü jeton bakiyesi.
class _OyuncuRozeti extends StatelessWidget {
  const _OyuncuRozeti({required this.oyuncu, required this.boyut});

  final MasaOyuncusu oyuncu;
  final double boyut;

  @override
  Widget build(BuildContext context) {
    final seviye = max(1, (oyuncu.basari / 10).ceil());
    Widget satir(int jeton) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'Lv $seviye ',
          style: TextStyle(
            color: const Color(0xffd8e8e4),
            fontSize: boyut * .85,
            fontWeight: FontWeight.w700,
          ),
        ),
        Icon(
          Icons.monetization_on_rounded,
          size: boyut + 1.5,
          color: const Color(0xffffc857),
        ),
        const SizedBox(width: 1.5),
        Flexible(
          child: Text(
            kisaJeton(jeton),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: const Color(0xffffd978),
              fontSize: boyut,
              fontWeight: FontWeight.w900,
            ),
          ),
        ),
      ],
    );
    if (!oyuncu.ben) return satir(oyuncu.jeton);
    return ValueListenableBuilder<int>(
      valueListenable: atlasJetonu,
      builder: (context, jeton, _) => satir(jeton),
    );
  }
}

class _MasaProfilAvatar extends StatelessWidget {
  const _MasaProfilAvatar({
    required this.renk,
    required this.simge,
    required this.yaricap,
    required this.aktif,
  });

  final Color renk;
  final IconData simge;
  final double yaricap;
  final bool aktif;

  @override
  Widget build(BuildContext context) {
    final boyut = yaricap * 2 + 10;
    return SizedBox(
      width: boyut,
      height: boyut,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (aktif) _DonenKirmiziIsikHalkasi(boyut: boyut),
          Container(
            width: yaricap * 2 + 4,
            height: yaricap * 2 + 4,
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: aktif ? const Color(0xffff5a5f) : const Color(0xffe9c47a),
              boxShadow: aktif
                  ? const [
                      BoxShadow(
                        color: Color(0xaaff343d),
                        blurRadius: 12,
                        spreadRadius: 1,
                      ),
                    ]
                  : const [BoxShadow(color: Color(0x70000000), blurRadius: 3)],
            ),
            child: CircleAvatar(
              backgroundColor: renk,
              child: Icon(
                simge,
                size: yaricap * 1.2,
                color: const Color(0xff122142),
              ),
            ),
          ),
          Positioned(
            right: 1,
            bottom: 1,
            child: Container(
              width: max(7, yaricap * .52),
              height: max(7, yaricap * .52),
              decoration: BoxDecoration(
                color: const Color(0xff55d26f),
                shape: BoxShape.circle,
                border: Border.all(color: const Color(0xffffdf88), width: 1.2),
                boxShadow: const [
                  BoxShadow(color: Color(0x8855e779), blurRadius: 5),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DonenKirmiziIsikHalkasi extends StatefulWidget {
  const _DonenKirmiziIsikHalkasi({required this.boyut});
  final double boyut;

  @override
  State<_DonenKirmiziIsikHalkasi> createState() =>
      _DonenKirmiziIsikHalkasiState();
}

class _DonenKirmiziIsikHalkasiState extends State<_DonenKirmiziIsikHalkasi>
    with SingleTickerProviderStateMixin {
  late final AnimationController _denetleyici = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1150),
  )..repeat();

  @override
  void dispose() {
    _denetleyici.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RotationTransition(
    turns: _denetleyici,
    child: CustomPaint(
      size: Size.square(widget.boyut),
      painter: const _KirmiziIsikHalkasiCizici(),
    ),
  );
}

class _KirmiziIsikHalkasiCizici extends CustomPainter {
  const _KirmiziIsikHalkasiCizici();

  @override
  void paint(Canvas canvas, Size size) {
    final alan = Rect.fromCircle(
      center: Offset(size.width / 2, size.height / 2),
      radius: size.shortestSide / 2 - 2,
    );
    final parlama = Paint()
      ..color = const Color(0x99ff303a)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.round
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4);
    final cizgi = Paint()
      ..color = const Color(0xffff4d56)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(alan, -.35, 2.15, false, parlama);
    canvas.drawArc(alan, -.35, 2.15, false, cizgi);
    canvas.drawArc(alan, pi + .18, 1.1, false, parlama);
    canvas.drawArc(alan, pi + .18, 1.1, false, cizgi);
  }

  @override
  bool shouldRepaint(_KirmiziIsikHalkasiCizici oldDelegate) => false;
}

class _MasaAltOyuncu extends StatelessWidget {
  const _MasaAltOyuncu({
    required this.oyuncu,
    required this.aktif,
    required this.compact,
  });

  final MasaOyuncusu oyuncu;
  final bool aktif;
  final bool compact;

  @override
  Widget build(BuildContext context) => Container(
    padding: EdgeInsets.symmetric(
      horizontal: compact ? 4 : 7,
      vertical: compact ? 2 : 4,
    ),
    decoration: BoxDecoration(
      color: const Color(0xe6251450),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(
        color: aktif ? const Color(0xffff5a5f) : const Color(0xff6d8bc2),
        width: aktif ? 2 : 1,
      ),
      boxShadow: aktif
          ? const [
              BoxShadow(
                color: Color(0x88ff3c45),
                blurRadius: 12,
                spreadRadius: 1,
              ),
            ]
          : null,
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _MasaProfilAvatar(
          renk: oyuncu.renk,
          simge: oyuncu.simge,
          yaricap: compact ? 10 : 15,
          aktif: aktif,
        ),
        SizedBox(width: compact ? 3 : 5),
        Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              oyuncu.ad,
              style: TextStyle(
                color: Colors.white,
                fontSize: compact ? 8 : 11,
                fontWeight: FontWeight.w900,
              ),
            ),
            _OyuncuRozeti(oyuncu: oyuncu, boyut: compact ? 7 : 9),
          ],
        ),
      ],
    ),
  );
}

class _MasaUstOyuncu extends StatelessWidget {
  const _MasaUstOyuncu({
    required this.oyuncu,
    required this.aktif,
    required this.compact,
  });
  final MasaOyuncusu oyuncu;
  final bool aktif;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: BoxConstraints(minWidth: compact ? 74 : 104),
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 4 : 6,
        vertical: compact ? 1.5 : 3,
      ),
      decoration: BoxDecoration(
        color: aktif ? const Color(0xff421d81) : const Color(0xe6251450),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(
          color: aktif ? const Color(0xffff5a5f) : const Color(0xff6d8bc2),
          width: aktif ? 2 : 1,
        ),
        boxShadow: aktif
            ? const [
                BoxShadow(
                  color: Color(0x88ff3c45),
                  blurRadius: 16,
                  spreadRadius: 2,
                ),
              ]
            : null,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _MasaProfilAvatar(
            renk: oyuncu.renk,
            simge: oyuncu.simge,
            yaricap: compact ? 9 : 13,
            aktif: aktif,
          ),
          SizedBox(width: compact ? 4 : 6),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                oyuncu.ad,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: compact ? 8 : 11,
                  fontWeight: FontWeight.w900,
                ),
              ),
              _OyuncuRozeti(oyuncu: oyuncu, boyut: compact ? 6.5 : 9),
            ],
          ),
        ],
      ),
    );
  }
}

class _MasaKenarOyuncusu extends StatelessWidget {
  const _MasaKenarOyuncusu({
    required this.oyuncu,
    required this.aktif,
    required this.sol,
    required this.compact,
  });
  final MasaOyuncusu oyuncu;
  final bool aktif;
  final bool sol;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: sol
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.end,
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: compact ? 50 : 70,
          padding: EdgeInsets.all(compact ? 2 : 4),
          decoration: BoxDecoration(
            color: aktif ? const Color(0xff421d81) : const Color(0xe6251450),
            borderRadius: BorderRadius.circular(9),
            border: Border.all(
              color: aktif ? const Color(0xffff5a5f) : const Color(0xff6d8bc2),
              width: aktif ? 2 : 1,
            ),
            boxShadow: aktif
                ? const [
                    BoxShadow(
                      color: Color(0x88ff3c45),
                      blurRadius: 16,
                      spreadRadius: 2,
                    ),
                  ]
                : null,
          ),
          child: Column(
            children: [
              _MasaProfilAvatar(
                renk: oyuncu.renk,
                simge: oyuncu.simge,
                yaricap: compact ? 9 : 13,
                aktif: aktif,
              ),
              const SizedBox(height: 2),
              Text(
                oyuncu.ad,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: compact ? 7.5 : 9.5,
                  fontWeight: FontWeight.w900,
                ),
              ),
              _OyuncuRozeti(oyuncu: oyuncu, boyut: compact ? 6.5 : 8.5),
            ],
          ),
        ),
      ],
    );
  }
}

/// Rakiplerin önünde duran kapalı ahşap ıstaka. Reklam bu bileşene değil,
/// masanın dış çerçevesindeki gömülü şeride aittir.
class _RakipSponsorIstakasi extends StatelessWidget {
  const _RakipSponsorIstakasi({
    required this.oyuncu,
    required this.aktif,
    required this.compact,
    this.ikiKatli = false,
  });

  final MasaOyuncusu oyuncu;
  final bool aktif;
  final bool compact;
  final bool ikiKatli;

  Widget _kapaliTas() => Container(
    width: ikiKatli ? (compact ? 13 : 18) : (compact ? 11 : 16),
    height: double.infinity,
    margin: EdgeInsets.symmetric(
      horizontal: compact ? 1 : 1.4,
      vertical: compact ? 1 : 1.5,
    ),
    decoration: BoxDecoration(
      gradient: const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xfffff8e8), Color(0xffdfcfaf)],
      ),
      borderRadius: BorderRadius.circular(2.4),
      border: Border.all(color: const Color(0xff502aa6)),
      boxShadow: const [
        BoxShadow(
          color: Color(0x66000000),
          blurRadius: 1.5,
          offset: Offset(0, 1),
        ),
      ],
    ),
    child: Center(
      child: Container(
        width: compact ? 3 : 5,
        height: compact ? 7 : 11,
        decoration: BoxDecoration(
          color: const Color(0xff2a3d6b),
          borderRadius: BorderRadius.circular(1),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final kapaliSayi = max(
      1,
      min(11, oyuncu.el.isEmpty ? oyuncu.kapaliTasSayisi : oyuncu.el.length),
    );
    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      width: ikiKatli ? (compact ? 200 : 320) : (compact ? 168 : 260),
      height: ikiKatli ? (compact ? 58 : 86) : (compact ? 40 : 56),
      padding: EdgeInsets.fromLTRB(
        compact ? 5 : 8,
        compact ? 4 : 6,
        compact ? 5 : 8,
        compact ? 4 : 6,
      ),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xff6837cd), Color(0xff2f1a66)],
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
        ),
        borderRadius: BorderRadius.circular(7),
        border: Border.all(
          color: aktif ? const Color(0xffff5a5f) : const Color(0xffaf86f0),
          width: aktif ? 2 : 1.2,
        ),
        boxShadow: aktif
            ? const [
                BoxShadow(
                  color: Color(0x99ff343d),
                  blurRadius: 11,
                  spreadRadius: 1,
                ),
              ]
            : const [
                BoxShadow(
                  color: Color(0x55000000),
                  blurRadius: 4,
                  offset: Offset(0, 2),
                ),
              ],
      ),
      child: ikiKatli
          ? Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (final satir in [
                  min(6, kapaliSayi).toInt(),
                  max(0, kapaliSayi - min(6, kapaliSayi)).toInt(),
                ])
                  if (satir > 0)
                    Expanded(
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: List<Widget>.generate(
                          satir,
                          (_) => _kapaliTas(),
                        ),
                      ),
                    ),
              ],
            )
          : Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: List<Widget>.generate(kapaliSayi, (_) => _kapaliTas()),
            ),
    );
  }
}

class _MasaKapaliTaslar extends StatelessWidget {
  const _MasaKapaliTaslar({required this.sayi, this.yatay = false});
  final int sayi;
  final bool yatay;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      direction: yatay ? Axis.horizontal : Axis.vertical,
      spacing: 2,
      runSpacing: 2,
      children: List.generate(
        sayi,
        (_) => Container(
          width: yatay ? 9 : 18,
          height: yatay ? 13 : 8,
          decoration: BoxDecoration(
            color: const Color(0xfffaf3de),
            borderRadius: BorderRadius.circular(2),
            border: Border.all(color: const Color(0xff6731c5)),
          ),
        ),
      ),
    );
  }
}

class _MasaAcikElGosterimi extends StatelessWidget {
  const _MasaAcikElGosterimi({
    required this.kartlar,
    required this.islenen,
    required this.acikMi,
    required this.compact,
  });
  final List<GeoCard> kartlar;
  final List<GeoCard> islenen;
  final bool acikMi;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final gorunen = acikMi
        ? kartlar.take(acmaDogru).followedBy(islenen).toList()
        : <GeoCard>[];
    return Container(
      constraints: BoxConstraints(maxWidth: compact ? 190 : 255),
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 5 : 7,
        vertical: compact ? 3 : 4,
      ),
      decoration: BoxDecoration(
        color: const Color(0xbb0c235e),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xff89c9bf)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            acikMi ? 'Açık' : 'El',
            style: TextStyle(
              color: Colors.white,
              fontSize: compact ? 7 : 9,
              fontWeight: FontWeight.w900,
            ),
          ),
          SizedBox(width: compact ? 4 : 6),
          Flexible(
            child: Wrap(
              spacing: 2,
              runSpacing: 2,
              children: [
                for (final kart in gorunen.take(16))
                  _MasaMiniTas(kart: kart, compact: compact),
                if (!acikMi)
                  Text(
                    kartlar.length.toString() + '/10',
                    style: TextStyle(
                      color: const Color(0xffffdc83),
                      fontSize: compact ? 8 : 10,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MasaMiniTas extends StatelessWidget {
  const _MasaMiniTas({required this.kart, required this.compact});
  final GeoCard kart;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: compact ? 14 : 18,
      height: compact ? 20 : 25,
      decoration: BoxDecoration(
        color: const Color(0xfffff8e8),
        borderRadius: BorderRadius.circular(2),
        border: Border.all(color: _konuRengi(kart.konu)),
      ),
      child: Center(
        child: Text(
          kart.cevap.substring(0, 1).toUpperCase(),
          style: TextStyle(
            color: _konuRengi(kart.konu),
            fontSize: compact ? 7 : 9,
            fontWeight: FontWeight.w900,
          ),
        ),
      ),
    );
  }
}

class _MasaSureCubugu extends StatelessWidget {
  const _MasaSureCubugu({
    required this.sure,
    required this.robotSuresi,
    required this.rakipSirasi,
    required this.compact,
  });

  final int sure;
  final int robotSuresi;
  final bool rakipSirasi;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final kalan = rakipSirasi ? robotSuresi : sure;
    final toplam = rakipSirasi ? robotBeklemeSuresi : turSuresi;
    final oran = (kalan / toplam).clamp(0.0, 1.0).toDouble();
    final renk = oran > .55
        ? const Color(0xff6bd48d)
        : oran > .25
        ? const Color(0xffffcc57)
        : const Color(0xffef625b);
    return Container(
      width: compact ? 170 : 235,
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 7 : 10,
        vertical: compact ? 5 : 7,
      ),
      decoration: BoxDecoration(
        color: const Color(0xe50d1e4a),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: const Color(0xff89c9bf)),
        boxShadow: const [BoxShadow(color: Color(0x66000000), blurRadius: 6)],
      ),
      child: Row(
        children: [
          Icon(
            rakipSirasi ? Icons.smart_toy_rounded : Icons.timer_rounded,
            color: renk,
            size: compact ? 13 : 17,
          ),
          SizedBox(width: compact ? 4 : 6),
          Text(
            '$kalan sn',
            style: TextStyle(
              color: renk,
              fontSize: compact ? 8 : 11,
              fontWeight: FontWeight.w900,
            ),
          ),
          SizedBox(width: compact ? 5 : 8),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: LinearProgressIndicator(
                value: oran,
                minHeight: compact ? 7 : 9,
                color: renk,
                backgroundColor: const Color(0xff2f4069),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MasaBirakmaKutusu extends StatelessWidget {
  const _MasaBirakmaKutusu({
    required this.baslik,
    required this.aciklama,
    required this.vurgulu,
    required this.aktif,
    required this.compact,
    this.dar = false,
    this.yanlis = false,
  });

  final String baslik;
  final String aciklama;
  final bool vurgulu;
  final bool aktif;
  final bool compact;
  final bool dar;
  final bool yanlis;

  @override
  Widget build(BuildContext context) {
    final etkinRenk = yanlis
        ? const Color(0xffff5a5f)
        : baslik.startsWith('TAŞI')
        ? const Color(0xffffc857)
        : const Color(0xff74e6b5);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      width: dar ? (compact ? 124 : 150) : (compact ? 270 : 380),
      height: dar ? (compact ? 40 : 48) : (compact ? 28 : 40),
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 7 : 10,
        vertical: compact ? 4 : 6,
      ),
      decoration: BoxDecoration(
        color: yanlis
            ? const Color(0xd99d2633)
            : vurgulu
            ? etkinRenk.withValues(alpha: .25)
            : const Color(0x2b0c1834),
        borderRadius: BorderRadius.circular(11),
        border: Border.all(
          color: yanlis
              ? const Color(0xffffb0ab)
              : aktif
              ? etkinRenk
              : const Color(0xff546c95),
          width: yanlis || vurgulu ? 2.4 : 1.5,
        ),
        boxShadow: yanlis || vurgulu
            ? [
                BoxShadow(
                  color: etkinRenk.withValues(alpha: .8),
                  blurRadius: 18,
                  spreadRadius: 2,
                ),
              ]
            : null,
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            yanlis
                ? Icons.close_rounded
                : dar
                ? Icons.delete_outline_rounded
                : Icons.pan_tool_alt_rounded,
            color: yanlis
                ? Colors.white
                : aktif
                ? etkinRenk
                : const Color(0xff9dbdb8),
            size: yanlis ? (compact ? 20 : 26) : (compact ? 15 : 20),
          ),
          SizedBox(width: compact ? 5 : 8),
          Flexible(
            child: Text(
              baslik,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white,
                fontSize: compact ? 8 : (dar ? 8 : 11),
                letterSpacing: compact ? .15 : .3,
                fontWeight: FontWeight.w900,
                shadows: const [
                  Shadow(color: Color(0xcc060d1d), blurRadius: 4),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

const dogruCevapGosterimSuresi = Duration(seconds: 5);

/// Yanlış cevap ya da süre dolduğunda doğru taşı 5 saniye boyunca masanın
/// üstündeki soru şeridinde gösterir; alttaki çubuk kalan süreyi anlatır.
class _DogruCevapGosterimi extends StatelessWidget {
  const _DogruCevapGosterimi({required this.kart, required this.compact});

  final GeoCard kart;
  final bool compact;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: TweenAnimationBuilder<double>(
      key: ValueKey('dogru-cevap-${kart.id}'),
      tween: Tween(begin: 1, end: 0),
      duration: dogruCevapGosterimSuresi,
      builder: (context, kalan, _) {
        final giris = ((1 - kalan) * 12).clamp(0.0, 1.0);
        const golge = [
          Shadow(
            color: Color(0xcc000000),
            blurRadius: 6,
            offset: Offset(0, 1.5),
          ),
          Shadow(color: Color(0x88000000), blurRadius: 14),
        ];
        return Opacity(
          opacity: giris,
          child: Column(
            children: [
              Expanded(
                flex: 5,
                child: _SiganMetin(
                  metin: 'Doğru cevap: ${kart.cevap}',
                  enBuyuk: compact ? 17 : 24,
                  enKucuk: compact ? 11 : 14,
                  satir: 1,
                  stil: const TextStyle(
                    color: Color(0xff9ff0bb),
                    fontWeight: FontWeight.w900,
                    height: 1.1,
                    shadows: golge,
                  ),
                ),
              ),
              if (kart.aciklama.isNotEmpty)
                Expanded(
                  flex: 4,
                  child: _SiganMetin(
                    metin: kart.aciklama,
                    enBuyuk: compact ? 11.5 : 14.5,
                    enKucuk: compact ? 8.5 : 10.5,
                    satir: 2,
                    stil: const TextStyle(
                      color: Color(0xffe8f7ee),
                      fontWeight: FontWeight.w700,
                      height: 1.12,
                      shadows: golge,
                    ),
                  ),
                ),
              SizedBox(height: compact ? 2 : 4),
              FractionallySizedBox(
                widthFactor: .5,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(3),
                  child: LinearProgressIndicator(
                    value: kalan,
                    minHeight: compact ? 2.5 : 3.5,
                    backgroundColor: const Color(0x33ffffff),
                    color: const Color(0xff9ff0bb),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
}

class _YanlisCevapEfekti extends StatelessWidget {
  const _YanlisCevapEfekti({required this.anahtar, required this.compact});

  final String anahtar;
  final bool compact;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    key: ValueKey('yanlis-$anahtar'),
    tween: Tween(begin: .15, end: 1),
    duration: const Duration(milliseconds: 260),
    curve: Curves.elasticOut,
    builder: (context, ilerleme, _) => Center(
      child: Opacity(
        opacity: ilerleme.clamp(0.0, 1.0),
        child: Transform.rotate(
          angle: -.12 * (1 - ilerleme),
          child: Transform.scale(
            scale: .55 + (.45 * ilerleme),
            child: Container(
              width: compact ? 38 : 50,
              height: compact ? 38 : 50,
              decoration: const BoxDecoration(
                color: Color(0xffd82535),
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: Color(0xb8ff6972),
                    blurRadius: 16,
                    spreadRadius: 2,
                  ),
                ],
              ),
              child: Icon(
                Icons.close_rounded,
                color: Colors.white,
                size: compact ? 31 : 41,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// Haritalı bir sorunun doğru cevabında, işaretli bölgeyi kısa süreliğine
/// görünür kılar. Bu yalnızca üstte duran bir efekt katmanıdır; masa ve soru
/// kartının yerleşimini değiştirmez.
/// DoÄŸru taÅŸ iÅŸlendiÄŸinde keÃ§e Ã¼zerindeki TÃ¼rkiye haritasÄ±nda, cevabÄ±n
/// ait olduÄŸu coÄŸrafi ÅŸekli canlandÄ±rÄ±r. Ã–rneÄŸin Gediz'de akan su,
/// daÄŸlarda yÃ¼kselti Ã§izgileri, ovalarda yeÅŸil yayÄ±lma gÃ¶rÃ¼nÃ¼r.
/// Soru masadayken metinde geçen il, nehir, dağ, ova ve gölleri haritada
/// kabartır; haritalı sorularda işaretli noktayı da gösterir. Yanlış cevabın
/// ardındaki 5 saniyede doğru cevabın yerini gösterir.
class _HaritaVurgusu extends StatefulWidget {
  const _HaritaVurgusu({required this.ogeler, this.pin, required this.anahtar});

  final List<HaritaOgesi> ogeler;
  final MapPin? pin;
  final String anahtar;

  @override
  State<_HaritaVurgusu> createState() => _HaritaVurgusuState();
}

class _HaritaVurgusuState extends State<_HaritaVurgusu>
    with TickerProviderStateMixin {
  late final AnimationController _giris = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  )..forward();
  late final AnimationController _nabiz = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2400),
  )..repeat();

  @override
  void didUpdateWidget(covariant _HaritaVurgusu oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.anahtar != widget.anahtar) _giris.forward(from: 0);
  }

  @override
  void dispose() {
    _giris.dispose();
    _nabiz.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.ogeler.isEmpty && widget.pin == null) {
      return const SizedBox.expand();
    }
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: Listenable.merge([_giris, _nabiz]),
        builder: (context, _) => CustomPaint(
          painter: _HaritaVurguCizici(
            ogeler: widget.ogeler,
            pin: widget.pin,
            ilerleme: Curves.easeInOutCubic.transform(_giris.value),
            nabiz: _nabiz.value,
          ),
          child: const SizedBox.expand(),
        ),
      ),
    );
  }
}

class _HaritaVurguCizici extends CustomPainter {
  const _HaritaVurguCizici({
    required this.ogeler,
    required this.pin,
    required this.ilerleme,
    required this.nabiz,
  });

  final List<HaritaOgesi> ogeler;
  final MapPin? pin;
  final double ilerleme;
  final double nabiz;

  @override
  void paint(Canvas canvas, Size size) {
    final harita = TurkiyeHaritasi.yuklu;
    if (harita == null) return;
    final alan = harita.yerlesim(masaHaritaKutusu(size));
    // Soluma 0→1→0 olsun diye üçgen dalga.
    final soluma = 1 - (nabiz * 2 - 1).abs();
    // Büyük alanlar (bölge) önce, küçükler ve çizgiler üstte çizilir.
    final sirali = [...ogeler]
      ..sort((a, b) => _katman(a.tur).compareTo(_katman(b.tur)));
    for (final oge in sirali) {
      harita.kabartmaCiz(
        canvas,
        alan,
        oge,
        ilerleme: ilerleme,
        nabiz: oge.tur == HaritaOgesiTuru.nehir ? nabiz : soluma,
      );
    }
    final isaret = pin;
    if (isaret != null) {
      final konum = harita.konum(alan, isaret.boylam, isaret.enlem);
      final r = (alan.width * .028).clamp(8.0, 15.0).toDouble();
      canvas.drawCircle(
        konum,
        r * (1.6 + soluma * .8),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = const Color(0xffff6b7a).withValues(alpha: .8 - soluma * .5),
      );
      canvas.drawCircle(
        konum + const Offset(1.5, 3),
        r,
        Paint()
          ..color = const Color(0x88000000)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
      );
      canvas.drawCircle(konum, r, Paint()..color = const Color(0xffd1495b));
      canvas.drawCircle(
        konum,
        r,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6
          ..color = Colors.white,
      );
      final yazi = TextPainter(
        text: TextSpan(
          text: isaret.isaret,
          style: TextStyle(
            color: Colors.white,
            fontSize: r * 1.05,
            fontWeight: FontWeight.w900,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      yazi.paint(canvas, konum - Offset(yazi.width / 2, yazi.height / 2));
    }
  }

  static int _katman(HaritaOgesiTuru tur) => switch (tur) {
    HaritaOgesiTuru.bolge => 0,
    HaritaOgesiTuru.il => 1,
    HaritaOgesiTuru.plato => 2,
    HaritaOgesiTuru.ova => 3,
    HaritaOgesiTuru.gol => 4,
    HaritaOgesiTuru.dag => 5,
    HaritaOgesiTuru.nehir => 6,
    HaritaOgesiTuru.zirve => 7,
  };

  @override
  bool shouldRepaint(_HaritaVurguCizici oldDelegate) => true;
}

class _CografiSekilEfekti extends StatelessWidget {
  const _CografiSekilEfekti({
    required this.efekt,
    required this.anahtar,
    required this.compact,
  });

  final CografiEfekt efekt;
  final int anahtar;
  final bool compact;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    key: ValueKey('cografi-efekt-$anahtar'),
    tween: Tween(begin: 0, end: 1),
    duration: cografiEfektSuresi,
    builder: (context, ilerleme, _) => CustomPaint(
      painter: _CografiSekilEfektiCizici(
        efekt: efekt,
        ilerleme: ilerleme,
        compact: compact,
      ),
      child: const SizedBox.expand(),
    ),
  );
}

class _CografiSekilEfektiCizici extends CustomPainter {
  const _CografiSekilEfektiCizici({
    required this.efekt,
    required this.ilerleme,
    required this.compact,
  });

  final CografiEfekt efekt;
  final double ilerleme;
  final bool compact;

  @override
  void paint(Canvas canvas, Size size) {
    // CografiEfekt gerçek boylam/enlem taşır; masadaki haritayla aynı
    // yerleşim kullanıldığı için efekt ilgili yerin üstünde açılır.
    canvas.save();
    canvas.clipPath(const _KeceKesici().getClip(size));
    final harita = TurkiyeHaritasi.yuklu;
    if (harita != null && efekt.ogeler.isNotEmpty) {
      // Gerçek yer: nehir kaynaktan ağza akar, alanlar kabarır. Son
      // %18'lik dilimde yavaşça söner.
      final alan = harita.yerlesim(masaHaritaKutusu(size));
      final giris = Curves.easeInOutCubic.transform(
        (ilerleme / .55).clamp(0.0, 1.0),
      );
      final sonme = ((1 - ilerleme) / .18).clamp(0.0, 1.0);
      for (final oge in efekt.ogeler) {
        harita.kabartmaCiz(
          canvas,
          alan,
          oge,
          ilerleme: giris,
          nabiz: (ilerleme * 3) % 1,
          opaklik: sonme,
        );
      }
      canvas.restore();
      return;
    }
    // Hızlı simge efekti ilk 1,2 saniyede biter.
    final hizli = Curves.easeOutCubic.transform(
      (this.ilerleme / .36).clamp(0.0, 1.0),
    );
    final merkez = harita == null
        ? masaHaritaKutusu(size).center
        : harita.konum(
            harita.yerlesim(masaHaritaKutusu(size)),
            efekt.boylam,
            efekt.enlem,
          );
    final kaybolma = hizli < .72 ? 1.0 : ((1 - hizli) / .28).clamp(0.0, 1.0);
    final olcek = compact ? .78 : 1.0;
    final parlama = Paint()
      ..color = const Color(0x99ffd15c).withValues(alpha: .62 * kaybolma)
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, 15 * olcek);
    canvas.drawCircle(merkez, (18 + hizli * 18) * olcek, parlama);
    final halka = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4 * olcek
      ..color = const Color(0xffffd66e).withValues(alpha: kaybolma);
    canvas.drawCircle(merkez, (8 + hizli * 28) * olcek, halka);

    switch (efekt.tur) {
      case CografiEfektTuru.akarsu:
        _akarsuCiz(canvas, merkez, olcek, kaybolma);
        break;
      case CografiEfektTuru.dag:
        _dagCiz(canvas, merkez, olcek, kaybolma);
        break;
      case CografiEfektTuru.ova:
        _ovaCiz(canvas, merkez, olcek, kaybolma);
        break;
      case CografiEfektTuru.plato:
        _platoCiz(canvas, merkez, olcek, kaybolma);
        break;
      case CografiEfektTuru.gol:
        _golCiz(canvas, merkez, olcek, kaybolma);
        break;
      case CografiEfektTuru.karstik:
        _karstikCiz(canvas, merkez, olcek, kaybolma);
        break;
      case CografiEfektTuru.maden:
        _madenCiz(canvas, merkez, olcek, kaybolma);
        break;
      case CografiEfektTuru.bitki:
        _bitkiCiz(canvas, merkez, olcek, kaybolma);
        break;
    }
    _etiketCiz(canvas, merkez, olcek, kaybolma);
    canvas.restore();
  }

  void _akarsuCiz(Canvas canvas, Offset merkez, double olcek, double opaklik) {
    final boya = Paint()
      ..color = const Color(0xff65dcff).withValues(alpha: opaklik)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.4 * olcek
      ..strokeCap = StrokeCap.round;
    for (var iz = 0; iz < 3; iz++) {
      final yol = Path()
        ..moveTo(merkez.dx - 48 * olcek, merkez.dy + (iz - 1) * 7 * olcek);
      for (var adim = 1; adim <= 8; adim++) {
        final x = merkez.dx - 48 * olcek + adim * 12 * olcek;
        final y =
            merkez.dy +
            (iz - 1) * 7 * olcek +
            sin(adim * 1.55 + ilerleme * 9) * 6 * olcek;
        yol.lineTo(x, y);
      }
      canvas.drawPath(yol, boya);
    }
  }

  void _dagCiz(Canvas canvas, Offset merkez, double olcek, double opaklik) {
    final yol = Path()
      ..moveTo(merkez.dx - 38 * olcek, merkez.dy + 26 * olcek)
      ..lineTo(merkez.dx - 10 * olcek, merkez.dy - 28 * olcek)
      ..lineTo(merkez.dx + 5 * olcek, merkez.dy + 4 * olcek)
      ..lineTo(merkez.dx + 24 * olcek, merkez.dy - 22 * olcek)
      ..lineTo(merkez.dx + 45 * olcek, merkez.dy + 26 * olcek)
      ..close();
    canvas.drawPath(
      yol,
      Paint()..color = const Color(0xff784bd2).withValues(alpha: .9 * opaklik),
    );
    canvas.drawPath(
      yol,
      Paint()
        ..color = const Color(0xffffe4a3).withValues(alpha: opaklik)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5 * olcek,
    );
  }

  void _ovaCiz(Canvas canvas, Offset merkez, double olcek, double opaklik) {
    for (var i = 0; i < 3; i++) {
      canvas.drawOval(
        Rect.fromCenter(
          center: merkez,
          width: (90 - i * 18) * olcek,
          height: (44 - i * 8) * olcek,
        ),
        Paint()
          ..color = const Color(
            0xff79cf72,
          ).withValues(alpha: (.20 + i * .14) * opaklik),
      );
    }
  }

  void _platoCiz(Canvas canvas, Offset merkez, double olcek, double opaklik) {
    final boya = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5 * olcek
      ..strokeCap = StrokeCap.round
      ..color = const Color(0xff9a6fe5).withValues(alpha: opaklik);
    for (var i = 0; i < 3; i++) {
      final y = merkez.dy - 15 * olcek + i * 14 * olcek;
      canvas.drawLine(
        Offset(merkez.dx - (36 - i * 3) * olcek, y),
        Offset(merkez.dx + (36 - i * 3) * olcek, y),
        boya,
      );
    }
  }

  void _golCiz(Canvas canvas, Offset merkez, double olcek, double opaklik) {
    canvas.drawOval(
      Rect.fromCenter(center: merkez, width: 74 * olcek, height: 38 * olcek),
      Paint()..color = const Color(0xff3d68ec).withValues(alpha: .75 * opaklik),
    );
    canvas.drawOval(
      Rect.fromCenter(center: merkez, width: 74 * olcek, height: 38 * olcek),
      Paint()
        ..color = const Color(0xffb6f3ff).withValues(alpha: opaklik)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2 * olcek,
    );
  }

  void _karstikCiz(Canvas canvas, Offset merkez, double olcek, double opaklik) {
    canvas.drawCircle(
      merkez,
      27 * olcek,
      Paint()..color = const Color(0xff3a1e78).withValues(alpha: .75 * opaklik),
    );
    canvas.drawCircle(
      merkez,
      27 * olcek,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4 * olcek
        ..color = const Color(0xffd9d0ae).withValues(alpha: opaklik),
    );
  }

  void _madenCiz(Canvas canvas, Offset merkez, double olcek, double opaklik) {
    final yol = Path()
      ..moveTo(merkez.dx, merkez.dy - 30 * olcek)
      ..lineTo(merkez.dx + 27 * olcek, merkez.dy)
      ..lineTo(merkez.dx, merkez.dy + 30 * olcek)
      ..lineTo(merkez.dx - 27 * olcek, merkez.dy)
      ..close();
    canvas.drawPath(
      yol,
      Paint()..color = const Color(0xffaf82df).withValues(alpha: .82 * opaklik),
    );
    canvas.drawPath(
      yol,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4 * olcek
        ..color = const Color(0xffffdf75).withValues(alpha: opaklik),
    );
  }

  void _bitkiCiz(Canvas canvas, Offset merkez, double olcek, double opaklik) {
    final boya = Paint()
      ..color = const Color(0xff8bd46e).withValues(alpha: .88 * opaklik);
    for (var i = 0; i < 5; i++) {
      final aci = (i / 5) * pi * 2 + ilerleme * .5;
      final konum =
          merkez + Offset(cos(aci) * 19 * olcek, sin(aci) * 15 * olcek);
      canvas.drawOval(
        Rect.fromCenter(center: konum, width: 20 * olcek, height: 12 * olcek),
        boya,
      );
    }
  }

  void _etiketCiz(Canvas canvas, Offset merkez, double olcek, double opaklik) {
    final yazi = TextPainter(
      text: TextSpan(
        text: efekt.baslik,
        style: TextStyle(
          color: Colors.white.withValues(alpha: opaklik),
          fontSize: 10 * olcek,
          fontWeight: FontWeight.w900,
          shadows: const [Shadow(color: Colors.black, blurRadius: 4)],
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: 115 * olcek);
    yazi.paint(
      canvas,
      Offset(merkez.dx - yazi.width / 2, merkez.dy + 34 * olcek),
    );
  }

  @override
  bool shouldRepaint(_CografiSekilEfektiCizici oldDelegate) => true;
}

class _MasaSoruKutusu extends StatelessWidget {
  const _MasaSoruKutusu({
    required this.soru,
    required this.mesaj,
    required this.sure,
    required this.robotSuresi,
    required this.rakipSirasi,
    required this.compact,
  });
  final GeoCard soru;
  final String mesaj;
  final int sure;
  final int robotSuresi;
  final bool rakipSirasi;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final haritali = soru.harita != null;
    return Container(
      width: haritali ? (compact ? 300 : 390) : (compact ? 264 : 340),
      height: haritali ? (compact ? 108 : 138) : (compact ? 75 : 92),
      padding: EdgeInsets.all(compact ? 5 : 7),
      decoration: BoxDecoration(
        color: const Color(0x660f1f49),
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: const Color(0xffffd274), width: 2),
        boxShadow: const [BoxShadow(color: Color(0x66000000), blurRadius: 8)],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.auto_stories_rounded,
                color: const Color(0xffffd274),
                size: compact ? 12 : 15,
              ),
              const SizedBox(width: 3),
              Expanded(
                child: Text(
                  soru.konu.toUpperCase(),
                  style: TextStyle(
                    color: const Color(0xffffdf9a),
                    fontSize: compact ? 7 : 9,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
              Container(
                padding: EdgeInsets.symmetric(
                  horizontal: compact ? 4 : 6,
                  vertical: compact ? 2 : 3,
                ),
                decoration: BoxDecoration(
                  color: const Color(0x4530446a),
                  borderRadius: BorderRadius.circular(5),
                ),
                child: Text(
                  'SORU',
                  style: TextStyle(
                    color: const Color(0xffffe2a3),
                    fontSize: compact ? 6 : 7,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
            ],
          ),
          SizedBox(height: compact ? 2 : 3),
          if (haritali)
            Expanded(
              child: Row(
                children: [
                  Expanded(
                    flex: 6,
                    child: Text(
                      soru.soru,
                      maxLines: compact ? 3 : 4,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: compact ? 8 : 10,
                        height: 1.08,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    flex: 5,
                    child: Container(
                      decoration: BoxDecoration(
                        color: const Color(0x55324973),
                        borderRadius: BorderRadius.circular(7),
                        border: Border.all(color: const Color(0xff4c72ac)),
                      ),
                      child: CustomPaint(
                        painter: _TurkiyeCizici(soru.harita!),
                        child: const SizedBox.expand(),
                      ),
                    ),
                  ),
                ],
              ),
            )
          else ...[
            Expanded(
              child: Text(
                soru.soru,
                maxLines: compact ? 3 : 4,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: compact ? 10 : 12,
                  height: 1.1,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
            Text(
              mesaj,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: const Color(0xffd8eee7),
                fontSize: compact ? 7 : 9,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _MasaDesteKontrolleri extends StatelessWidget {
  const _MasaDesteKontrolleri({
    required this.deste,
    required this.atiklar,
    required this.aktif,
    required this.compact,
    required this.onDeste,
  });
  final int deste;
  final List<GeoCard> atiklar;
  final bool aktif;
  final bool compact;
  final VoidCallback onDeste;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        _MasaAtikAlani(kartlar: atiklar, compact: compact),
        SizedBox(height: compact ? 4 : 6),
        _MasaKaynakTasi(
          baslik: 'DESTE',
          alt: deste.toString(),
          aktif: aktif && deste > 0,
          compact: compact,
          onTap: onDeste,
        ),
      ],
    );
  }
}

class _MasaAtikAlani extends StatelessWidget {
  const _MasaAtikAlani({required this.kartlar, required this.compact});
  final List<GeoCard> kartlar;
  final bool compact;

  void _listeyiAc(BuildContext context) {
    SesEfektleri.cal(Ses.dokunma);
    showDialog<void>(
      context: context,
      builder: (pencere) => AlertDialog(
        backgroundColor: const Color(0xff2e1470),
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: const BorderSide(color: Color(0xffff6b7a), width: 2),
        ),
        title: const Row(
          children: [
            Icon(Icons.cancel_rounded, color: Color(0xffff6b7a)),
            SizedBox(width: 8),
            Text(
              'Yanlış atılan taşlar',
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w900,
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: 420,
          child: kartlar.isEmpty
              ? const Text(
                  'Henüz yanlış atılan taş yok.',
                  style: TextStyle(color: Color(0xffe2dcff)),
                )
              : SingleChildScrollView(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final kart in kartlar.reversed)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0x33ff6b7a),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: const Color(0x99ff9aa4)),
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                kart.cevap,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                              Text(
                                kart.konu,
                                style: const TextStyle(
                                  color: Color(0xffffc9cf),
                                  fontSize: 11,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(pencere).pop(),
            child: const Text(
              'Kapat',
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: () => _listeyiAc(context),
    child: Container(
      constraints: BoxConstraints(maxWidth: compact ? 112 : 146),
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 5 : 7,
        vertical: compact ? 3 : 5,
      ),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xe0a3243d), Color(0xe0611636)],
        ),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xffff8a96), width: 1.3),
        boxShadow: const [BoxShadow(color: Color(0x66ff3d5a), blurRadius: 10)],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'YANLIŞ CEVAPLAR',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: compact ? 6.5 : 8.5,
                  fontWeight: FontWeight.w900,
                ),
              ),
              SizedBox(width: compact ? 3 : 4),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                decoration: BoxDecoration(
                  color: const Color(0x55000000),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  '${kartlar.length}',
                  style: TextStyle(
                    color: const Color(0xffffd86b),
                    fontSize: compact ? 6.5 : 8.5,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
            ],
          ),
          SizedBox(height: compact ? 2 : 3),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.zoom_in_rounded,
                color: Colors.white,
                size: compact ? 12 : 15,
              ),
              SizedBox(width: compact ? 3 : 4),
              Flexible(
                child: SizedBox(
                  height: compact ? 24 : 31,
                  child: kartlar.isEmpty
                      ? Center(
                          child: Text(
                            'Henüz yok',
                            style: TextStyle(
                              color: const Color(0xccffffff),
                              fontSize: compact ? 7 : 9,
                            ),
                          ),
                        )
                      : ListView(
                          scrollDirection: Axis.horizontal,
                          shrinkWrap: true,
                          children: [
                            for (final kart in kartlar.reversed)
                              Padding(
                                padding: const EdgeInsets.only(right: 2),
                                child: _MasaMiniTas(
                                  kart: kart,
                                  compact: compact,
                                ),
                              ),
                          ],
                        ),
                ),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}

class _MasaKaynakTasi extends StatelessWidget {
  const _MasaKaynakTasi({
    required this.baslik,
    required this.alt,
    required this.aktif,
    required this.compact,
    required this.onTap,
    this.acik = false,
  });
  final String baslik;
  final String alt;
  final bool aktif;
  final bool compact;
  final bool acik;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: aktif ? const Color(0xfffff3d6) : const Color(0xffc0a5e9),
      borderRadius: BorderRadius.circular(5),
      child: InkWell(
        onTap: aktif ? onTap : null,
        borderRadius: BorderRadius.circular(5),
        child: Container(
          width: compact ? 35 : 43,
          height: compact ? 54 : 68,
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(5),
            border: Border.all(
              color: aktif ? const Color(0xffffc857) : const Color(0xff6631c3),
              width: aktif ? 2 : 1,
            ),
          ),
          child: Column(
            children: [
              Text(
                baslik,
                style: TextStyle(
                  fontSize: compact ? 6 : 7,
                  fontWeight: FontWeight.w900,
                ),
              ),
              const Spacer(),
              Icon(
                acik ? Icons.reply_rounded : Icons.layers_rounded,
                size: compact ? 14 : 17,
              ),
              const Spacer(),
              Text(
                alt,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: compact ? 6 : 7,
                  height: 1,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MasaYanBilgi extends StatelessWidget {
  const _MasaYanBilgi({
    required this.dogru,
    required this.puan,
    required this.compact,
  });
  final int dogru;
  final int puan;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.all(compact ? 4 : 6),
      decoration: BoxDecoration(
        color: const Color(0xdd13234b),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '✓ ' + dogru.toString() + '/16',
            style: TextStyle(
              color: Colors.white,
              fontSize: compact ? 8 : 10,
              fontWeight: FontWeight.w900,
            ),
          ),
          Text(
            '★ ' + puan.toString(),
            style: TextStyle(
              color: const Color(0xffffd76a),
              fontSize: compact ? 7 : 9,
              fontWeight: FontWeight.w900,
            ),
          ),
        ],
      ),
    );
  }
}

class _MasaIstakasi extends StatelessWidget {
  const _MasaIstakasi({
    required this.kartlar,
    required this.dogruKartlar,
    required this.elAcik,
    required this.asama,
    required this.yanlis,
    required this.compact,
  });
  final List<GeoCard> kartlar;
  final List<GeoCard> dogruKartlar;
  final bool elAcik;
  final OyunAsamasi asama;
  final String? yanlis;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final dokun = asama == OyunAsamasi.cevapSec || asama == OyunAsamasi.kartAt;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _DogruCevapIstakasi(
          kartlar: dogruKartlar,
          elAcik: elAcik,
          compact: compact,
        ),
        SizedBox(height: compact ? 3 : 5),
        Container(
          height: compact ? 62 : 79,
          padding: EdgeInsets.fromLTRB(
            compact ? 5 : 7,
            compact ? 4 : 6,
            compact ? 5 : 7,
            compact ? 5 : 7,
          ),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [Color(0xff5e30be), Color(0xff301a6a)],
            ),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: const Color(0xffa27ae4), width: 2),
            boxShadow: const [
              BoxShadow(
                color: Color(0x66000000),
                blurRadius: 6,
                offset: Offset(0, 3),
              ),
            ],
          ),
          child: LayoutBuilder(
            builder: (context, sinirlar) {
              final aralik = compact ? 3.0 : 4.0;
              final varsayilanGenislik = compact ? 39.0 : 48.0;
              final tasYuksekligi = compact ? 52.0 : 64.0;
              final toplamAralik = max(0, kartlar.length - 1) * aralik;
              final siganGenislik = kartlar.isEmpty
                  ? varsayilanGenislik
                  : (sinirlar.maxWidth - toplamAralik) / kartlar.length;
              final tasGenisligi = min(varsayilanGenislik, siganGenislik);
              return Center(
                child: Wrap(
                  alignment: WrapAlignment.center,
                  spacing: aralik,
                  children: kartlar
                      .map(
                        (kart) => SizedBox(
                          width: tasGenisligi,
                          height: tasYuksekligi,
                          child: Draggable<GeoCard>(
                            data: kart,
                            onDragStarted: () {
                              SesEfektleri.cal(Ses.tas);
                              titret();
                            },
                            maxSimultaneousDrags: dokun ? 1 : 0,
                            dragAnchorStrategy: (_, _, _) =>
                                Offset(tasGenisligi * .6, tasYuksekligi * 1.35),
                            feedback: Material(
                              color: Colors.transparent,
                              child: Container(
                                width: tasGenisligi * 1.25,
                                height: tasYuksekligi * 1.25,
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(8),
                                  boxShadow: const [
                                    BoxShadow(
                                      color: Color(0x99ffc83d),
                                      blurRadius: 16,
                                      spreadRadius: 1,
                                    ),
                                  ],
                                ),
                                child: _OkeyTasi(
                                  kart: kart,
                                  aktif: false,
                                  atiliyor: asama == OyunAsamasi.kartAt,
                                  yanlis: false,
                                  onTap: () {},
                                  compact: compact,
                                ),
                              ),
                            ),
                            childWhenDragging: Opacity(
                              opacity: .35,
                              child: _OkeyTasi(
                                kart: kart,
                                aktif: false,
                                atiliyor: asama == OyunAsamasi.kartAt,
                                yanlis: false,
                                onTap: () {},
                                compact: compact,
                              ),
                            ),
                            child: _OkeyTasi(
                              kart: kart,
                              aktif: dokun,
                              atiliyor: asama == OyunAsamasi.kartAt,
                              yanlis: yanlis == kart.id,
                              onTap: () {},
                              compact: compact,
                            ),
                          ),
                        ),
                      )
                      .toList(),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _DogruCevapIstakasi extends StatelessWidget {
  const _DogruCevapIstakasi({
    required this.kartlar,
    required this.elAcik,
    required this.compact,
  });
  final List<GeoCard> kartlar;
  final bool elAcik;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final hedef = elAcik ? bitisDogru : acmaDogru;
    final gorunen = kartlar.take(hedef).toList();
    return Container(
      height: compact ? 25 : 32,
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 4 : 6,
        vertical: compact ? 2 : 3,
      ),
      decoration: BoxDecoration(
        color: const Color(0xdd2c175c),
        borderRadius: BorderRadius.circular(7),
        border: Border.all(
          color: elAcik ? const Color(0xffffcb60) : const Color(0xff7848d1),
        ),
      ),
      child: Row(
        children: [
          Icon(
            elAcik ? Icons.lock_open_rounded : Icons.workspace_premium_rounded,
            color: const Color(0xffffd67a),
            size: compact ? 11 : 14,
          ),
          SizedBox(width: compact ? 3 : 5),
          Text(
            elAcik ? 'İŞLENEN' : 'DOĞRU CEVAPLAR',
            style: TextStyle(
              color: const Color(0xffffe5ad),
              fontSize: compact ? 6 : 8,
              fontWeight: FontWeight.w900,
            ),
          ),
          SizedBox(width: compact ? 3 : 5),
          Expanded(
            child: LayoutBuilder(
              builder: (context, sinirlar) {
                final aralik = compact ? 2.0 : 3.0;
                final genislik = max(
                  compact ? 11.0 : 14.0,
                  min(
                    compact ? 18.0 : 23.0,
                    (sinirlar.maxWidth - (hedef - 1) * aralik) / hedef,
                  ),
                );
                return Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: List.generate(hedef, (index) {
                    final kart = index < gorunen.length ? gorunen[index] : null;
                    return Container(
                      width: genislik,
                      height: compact ? 17 : 22,
                      decoration: BoxDecoration(
                        color: kart == null
                            ? const Color(0xff1b2e57)
                            : const Color(0xffffedbd),
                        borderRadius: BorderRadius.circular(3),
                        border: Border.all(
                          color: kart == null
                              ? const Color(0xff617fb1)
                              : _konuRengi(kart.konu),
                          width: kart == null ? 1 : 1.5,
                        ),
                      ),
                      child: kart == null
                          ? const SizedBox.shrink()
                          : Center(
                              child: Icon(
                                _konuIkonu(kart.konu),
                                color: _konuRengi(kart.konu),
                                size: compact ? 9 : 12,
                              ),
                            ),
                    );
                  }),
                );
              },
            ),
          ),
          SizedBox(width: compact ? 3 : 5),
          Text(
            '${kartlar.length}/$hedef',
            style: TextStyle(
              color: const Color(0xffffd67a),
              fontSize: compact ? 7 : 9,
              fontWeight: FontWeight.w900,
            ),
          ),
        ],
      ),
    );
  }
}

class _OkeyUstBilgi extends StatelessWidget {
  const _OkeyUstBilgi({
    required this.masa,
    required this.jeton,
    required this.deste,
    required this.onCikis,
    required this.compact,
  });
  final SanalMasa masa;
  final ValueNotifier<int> jeton;
  final int deste;
  final VoidCallback onCikis;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        IconButton(
          onPressed: onCikis,
          icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
          visualDensity: compact ? VisualDensity.compact : null,
        ),
        Container(
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 7 : 11,
            vertical: compact ? 4 : 6,
          ),
          decoration: BoxDecoration(
            color: const Color(0xff4a3427),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Text(
            masa.ad + ' • ' + masa.durum,
            style: TextStyle(
              color: Colors.white,
              fontSize: compact ? 11 : 14,
              fontWeight: FontWeight.w900,
            ),
          ),
        ),
        SizedBox(width: compact ? 4 : 8),
        Text(
          (compact ? 'Ödül: ' : 'Ödül havuzu: ') + masa.odul.toString(),
          style: TextStyle(
            color: Color(0xffffd785),
            fontSize: compact ? 10 : 14,
            fontWeight: FontWeight.w800,
          ),
        ),
        const Spacer(),
        Text(
          'Deste: ' + deste.toString(),
          style: TextStyle(
            color: Color(0xffe6d8be),
            fontSize: compact ? 10 : 14,
            fontWeight: FontWeight.w800,
          ),
        ),
        SizedBox(width: compact ? 5 : 12),
        ValueListenableBuilder<int>(
          valueListenable: jeton,
          builder: (context, deger, _) => _JetonKutusu(jeton: deger),
        ),
      ],
    );
  }
}

class _OkeyRakip extends StatelessWidget {
  const _OkeyRakip({
    required this.oyuncu,
    required this.aktif,
    this.yatay = false,
    this.compact = false,
  });
  final MasaOyuncusu oyuncu;
  final bool aktif;
  final bool yatay;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final durum = oyuncu.acildi
        ? 'Açık ' + oyuncu.dogruKartlar.length.toString() + '/16'
        : 'Kapalı ' + oyuncu.dogruKartlar.length.toString() + '/10';
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 5 : 8,
        vertical: compact ? 3 : 6,
      ),
      decoration: BoxDecoration(
        color: aktif ? const Color(0xffffedba) : const Color(0xff245a52),
        borderRadius: BorderRadius.circular(15),
        border: Border.all(
          color: aktif ? const Color(0xffffc857) : const Color(0xff75a69c),
          width: aktif ? 2 : 1,
        ),
      ),
      child: yatay
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircleAvatar(
                  radius: compact ? 10 : 13,
                  backgroundColor: oyuncu.renk,
                  child: Icon(
                    oyuncu.simge,
                    size: compact ? 12 : 15,
                    color: const Color(0xff173b38),
                  ),
                ),
                SizedBox(width: compact ? 3 : 6),
                Text(
                  oyuncu.ad,
                  style: TextStyle(
                    color: aktif ? const Color(0xff173b38) : Colors.white,
                    fontSize: compact ? 10 : 14,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                SizedBox(width: compact ? 4 : 8),
                _KapaliTaslar(sayi: compact ? 4 : 7, yatay: true),
                SizedBox(width: compact ? 4 : 7),
                Text(
                  durum,
                  style: TextStyle(
                    color: aktif
                        ? const Color(0xff173b38)
                        : const Color(0xffd5e8e2),
                    fontSize: compact ? 8 : 10,
                  ),
                ),
              ],
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircleAvatar(
                  radius: compact ? 12 : 16,
                  backgroundColor: oyuncu.renk,
                  child: Icon(
                    oyuncu.simge,
                    size: compact ? 14 : 18,
                    color: const Color(0xff173b38),
                  ),
                ),
                SizedBox(height: compact ? 2 : 4),
                Text(
                  oyuncu.ad,
                  style: TextStyle(
                    color: aktif ? const Color(0xff173b38) : Colors.white,
                    fontSize: compact ? 9 : 14,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                SizedBox(height: compact ? 2 : 4),
                _KapaliTaslar(sayi: compact ? 3 : 4),
                SizedBox(height: compact ? 2 : 4),
                Text(
                  durum,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: aktif
                        ? const Color(0xff173b38)
                        : const Color(0xffd5e8e2),
                    fontSize: compact ? 7 : 9,
                  ),
                ),
              ],
            ),
    );
  }
}

class _KapaliTaslar extends StatelessWidget {
  const _KapaliTaslar({required this.sayi, this.yatay = false});
  final int sayi;
  final bool yatay;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      direction: yatay ? Axis.horizontal : Axis.vertical,
      spacing: 2,
      runSpacing: 2,
      children: List.generate(
        sayi,
        (index) => Container(
          width: yatay ? 10 : 18,
          height: yatay ? 17 : 10,
          decoration: BoxDecoration(
            color: const Color(0xffefe6d1),
            borderRadius: BorderRadius.circular(2),
            border: Border.all(color: const Color(0xff9e7650)),
          ),
        ),
      ),
    );
  }
}

class _KeceMasa extends StatelessWidget {
  const _KeceMasa({
    required this.soru,
    required this.asama,
    required this.sure,
    required this.kenar,
    required this.deste,
    required this.acilan,
    required this.islenen,
    required this.elAcik,
    required this.mesaj,
    required this.rakipKalanSure,
    required this.onDeste,
    required this.onKenar,
    required this.onEliAc,
    required this.compact,
  });
  final GeoCard soru;
  final OyunAsamasi asama;
  final int sure;
  final GeoCard? kenar;
  final int deste;
  final List<GeoCard> acilan;
  final List<GeoCard> islenen;
  final bool elAcik;
  final String mesaj;
  final int rakipKalanSure;
  final VoidCallback onDeste;
  final VoidCallback onKenar;
  final VoidCallback onEliAc;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final siraSende = asama != OyunAsamasi.rakipler;
    return Padding(
      padding: EdgeInsets.fromLTRB(4, compact ? 2 : 4, 4, compact ? 2 : 3),
      child: Column(
        children: [
          Row(
            children: [
              _AsamaRozeti(
                text: elAcik
                    ? 'EL AÇILDI'
                    : asama == OyunAsamasi.eliAc
                    ? 'ELİNİ AÇ'
                    : 'KAPALI EL',
                renk: elAcik || asama == OyunAsamasi.eliAc
                    ? const Color(0xfff5b842)
                    : const Color(0xffc9dfd5),
              ),
              const Spacer(),
              _AsamaRozeti(
                text: siraSende
                    ? sure.toString() + ' sn'
                    : rakipKalanSure > 0
                    ? 'Robot ' + rakipKalanSure.toString() + ' sn'
                    : 'Rakip sırası',
                renk: sure <= 5
                    ? const Color(0xffe67468)
                    : const Color(0xffc9dfd5),
              ),
            ],
          ),
          SizedBox(height: compact ? 2 : 4),
          Expanded(
            child: Row(
              children: [
                _KaynakTasi(
                  baslik: 'DESTE',
                  alt: deste.toString(),
                  aktif: asama == OyunAsamasi.kaynakSec && deste > 0,
                  onTap: onDeste,
                  compact: compact,
                ),
                SizedBox(width: compact ? 4 : 7),
                _KaynakTasi(
                  baslik: 'KENAR',
                  alt: kenar?.cevap ?? 'Boş',
                  aktif: asama == OyunAsamasi.kaynakSec && kenar != null,
                  onTap: onKenar,
                  acik: true,
                  compact: compact,
                ),
                SizedBox(width: compact ? 5 : 9),
                Expanded(
                  child: Container(
                    padding: EdgeInsets.all(compact ? 5 : 8),
                    decoration: BoxDecoration(
                      color: const Color(0xfff9f4e7),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: const Color(0xffffd785),
                        width: 2,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          soru.konu.toUpperCase(),
                          style: TextStyle(
                            color: Color(0xff1d7169),
                            fontSize: compact ? 8 : 10,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        SizedBox(height: compact ? 2 : 3),
                        Text(
                          soru.soru,
                          maxLines: soru.harita == null
                              ? (compact ? 3 : 4)
                              : (compact ? 1 : 2),
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: compact ? 10 : 13,
                            height: 1.18,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        if (soru.harita != null)
                          Expanded(
                            child: Padding(
                              padding: EdgeInsets.only(top: compact ? 2 : 4),
                              child: SizedBox(
                                width: double.infinity,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: const Color(0xffedf6ee),
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color: const Color(0xff79a99a),
                                    ),
                                  ),
                                  child: CustomPaint(
                                    painter: _TurkiyeCizici(soru.harita!),
                                    child: const SizedBox.expand(),
                                  ),
                                ),
                              ),
                            ),
                          )
                        else
                          const Spacer(),
                        if (soru.harita == null)
                          Text(
                            mesaj,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Color(0xff5a615a),
                              fontSize: compact ? 8 : 10,
                              height: 1.1,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          SizedBox(height: compact ? 2 : 4),
          if (asama == OyunAsamasi.eliAc)
            Padding(
              padding: EdgeInsets.only(bottom: compact ? 2 : 4),
              child: SizedBox(
                height: compact ? 29 : 35,
                child: FilledButton.icon(
                  onPressed: onEliAc,
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xffffc857),
                    foregroundColor: const Color(0xff173b38),
                    padding: EdgeInsets.symmetric(horizontal: compact ? 9 : 14),
                  ),
                  icon: Icon(Icons.style_rounded, size: compact ? 14 : 17),
                  label: Text(
                    'ELİNİ AÇ',
                    style: TextStyle(
                      fontSize: compact ? 10 : 12,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
              ),
            ),
          _AcikTasRafi(
            kartlar: acilan,
            islenen: islenen,
            acikMi: elAcik,
            compact: compact,
          ),
        ],
      ),
    );
  }
}

class _AsamaRozeti extends StatelessWidget {
  const _AsamaRozeti({required this.text, required this.renk});
  final String text;
  final Color renk;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: renk.withValues(alpha: .9),
        borderRadius: BorderRadius.circular(9),
      ),
      child: Text(
        text,
        style: const TextStyle(
          color: Color(0xff173b38),
          fontSize: 10,
          fontWeight: FontWeight.w900,
        ),
      ),
    );
  }
}

class _KaynakTasi extends StatelessWidget {
  const _KaynakTasi({
    required this.baslik,
    required this.alt,
    required this.aktif,
    required this.onTap,
    this.acik = false,
    this.compact = false,
  });
  final String baslik;
  final String alt;
  final bool aktif;
  final bool acik;
  final bool compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: aktif ? const Color(0xffeee1c5) : const Color(0xffb7a890),
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: aktif ? onTap : null,
        child: Container(
          width: compact ? 42 : 54,
          height: compact ? 66 : 98,
          padding: EdgeInsets.all(compact ? 3 : 5),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: aktif ? const Color(0xffffc857) : const Color(0xff8b765d),
              width: aktif ? 2 : 1,
            ),
          ),
          child: Column(
            children: [
              Text(
                baslik,
                style: TextStyle(
                  fontSize: compact ? 7 : 8,
                  fontWeight: FontWeight.w900,
                ),
              ),
              const Spacer(),
              Icon(
                acik ? Icons.reply_rounded : Icons.style_rounded,
                size: compact ? 15 : 20,
                color: const Color(0xff3d3a35),
              ),
              const Spacer(),
              Text(
                alt,
                maxLines: 3,
                textAlign: TextAlign.center,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: compact ? 7 : 8,
                  height: 1.0,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AcikTasRafi extends StatelessWidget {
  const _AcikTasRafi({
    required this.kartlar,
    required this.islenen,
    required this.acikMi,
    required this.compact,
  });
  final List<GeoCard> kartlar;
  final List<GeoCard> islenen;
  final bool acikMi;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final gorunen = acikMi ? kartlar.take(acmaDogru).toList() : <GeoCard>[];
    return Container(
      width: double.infinity,
      height: compact ? 34 : 46,
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 4 : 6,
        vertical: compact ? 2 : 4,
      ),
      decoration: BoxDecoration(
        color: const Color(0x66452d20),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          SizedBox(
            width: compact ? 45 : 54,
            child: Text(
              acikMi
                  ? 'Açık\n' + kartlar.length.toString() + '/16'
                  : kartlar.length >= acmaDogru
                  ? 'Hazır\n10/10'
                  : 'Kapalı\n' + kartlar.length.toString() + '/10',
              style: TextStyle(
                color: Colors.white,
                fontSize: compact ? 7 : 9,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
          Expanded(
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                for (final kart in gorunen)
                  _MiniTas(kart: kart, parlak: true, compact: compact),
                for (final kart in islenen)
                  _MiniTas(kart: kart, parlak: false, compact: compact),
                for (
                  var i = kartlar.length;
                  i < (acikMi ? bitisDogru : acmaDogru);
                  i++
                )
                  _BosMiniTas(compact: compact),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MiniTas extends StatelessWidget {
  const _MiniTas({
    required this.kart,
    required this.parlak,
    required this.compact,
  });
  final GeoCard kart;
  final bool parlak;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: compact ? 18 : 23,
      margin: EdgeInsets.only(right: compact ? 2 : 3),
      decoration: BoxDecoration(
        color: parlak ? const Color(0xffffe7a6) : _konuRengi(kart.konu),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: const Color(0xffe8d5b5)),
      ),
      child: Center(
        child: Text(
          kart.cevap.substring(0, 1).toUpperCase(),
          style: TextStyle(
            fontSize: compact ? 8 : 10,
            fontWeight: FontWeight.w900,
            color: Color(0xff173b38),
          ),
        ),
      ),
    );
  }
}

class _BosMiniTas extends StatelessWidget {
  const _BosMiniTas({required this.compact});
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: compact ? 18 : 23,
      margin: EdgeInsets.only(right: compact ? 2 : 3),
      decoration: BoxDecoration(
        color: const Color(0xff2f6d62),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: const Color(0xff7bad9d)),
      ),
    );
  }
}

class _OyuncuTasiEli extends StatelessWidget {
  const _OyuncuTasiEli({
    required this.kartlar,
    required this.asama,
    required this.yanlis,
    required this.onKart,
    required this.compact,
  });
  final List<GeoCard> kartlar;
  final OyunAsamasi asama;
  final String? yanlis;
  final ValueChanged<GeoCard> onKart;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final dokun = asama == OyunAsamasi.cevapSec || asama == OyunAsamasi.kartAt;
    return Container(
      width: double.infinity,
      height: compact ? 63 : 83,
      padding: EdgeInsets.fromLTRB(
        compact ? 4 : 7,
        compact ? 3 : 4,
        compact ? 4 : 7,
        compact ? 4 : 6,
      ),
      decoration: const BoxDecoration(
        color: Color(0xff624630),
        borderRadius: BorderRadius.vertical(bottom: Radius.circular(17)),
      ),
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: kartlar.length,
        separatorBuilder: (_, __) => SizedBox(width: compact ? 3 : 4),
        itemBuilder: (context, index) {
          final kart = kartlar[index];
          return SizedBox(
            width: compact ? 43 : 52,
            child: _OkeyTasi(
              kart: kart,
              aktif: dokun,
              atiliyor: asama == OyunAsamasi.kartAt,
              yanlis: yanlis == kart.id,
              onTap: () => onKart(kart),
              compact: compact,
            ),
          );
        },
      ),
    );
  }
}

class _OkeyTasi extends StatelessWidget {
  const _OkeyTasi({
    required this.kart,
    required this.aktif,
    required this.atiliyor,
    required this.yanlis,
    required this.onTap,
    required this.compact,
  });
  final GeoCard kart;
  final bool aktif;
  final bool atiliyor;
  final bool yanlis;
  final VoidCallback onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final cizgi = yanlis
        ? const Color(0xffd1495b)
        : atiliyor
        ? const Color(0xffffc857)
        : _konuRengi(kart.konu);
    return Material(
      color: aktif ? const Color(0xfff7f1e3) : const Color(0xffd2c9b9),
      borderRadius: BorderRadius.circular(5),
      child: InkWell(
        borderRadius: BorderRadius.circular(5),
        onTap: aktif ? onTap : null,
        child: Container(
          padding: EdgeInsets.fromLTRB(2, compact ? 2 : 3, 2, 2),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(5),
            border: Border.all(color: cizgi, width: yanlis || atiliyor ? 2 : 1),
          ),
          child: Column(
            children: [
              Container(
                height: 3,
                decoration: BoxDecoration(
                  color: _konuRengi(kart.konu),
                  borderRadius: BorderRadius.circular(9),
                ),
              ),
              SizedBox(height: compact ? 2 : 3),
              Expanded(
                child: Center(
                  child: Text(
                    kart.cevap,
                    textAlign: TextAlign.center,
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: compact ? 7 : 8,
                      height: 1.0,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
              ),
              Icon(
                atiliyor
                    ? Icons.north_east_rounded
                    : Icons.pan_tool_alt_rounded,
                size: compact ? 9 : 10,
                color: cizgi,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DogruTasUcusEfekti extends StatelessWidget {
  const _DogruTasUcusEfekti({
    required this.kart,
    required this.anahtar,
    required this.compact,
  });

  final GeoCard kart;
  final int anahtar;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final tasGenisligi = compact ? 38.0 : 48.0;
    final tasYuksekligi = compact ? 52.0 : 64.0;
    return TweenAnimationBuilder<double>(
      key: ValueKey(anahtar),
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 650),
      curve: Curves.easeInOutCubicEmphasized,
      builder: (context, ilerleme, child) {
        return Align(
          alignment: Alignment(
            0.14 - (0.14 * ilerleme),
            0.84 - (1.14 * ilerleme),
          ),
          child: Transform.rotate(
            angle: -0.12 * ilerleme,
            child: Transform.scale(scale: 1 - (0.26 * ilerleme), child: child),
          ),
        );
      },
      child: Container(
        width: tasGenisligi,
        height: tasYuksekligi,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: const Color(0xffffe7a6),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: const Color(0xff48a971), width: 3),
          boxShadow: const [
            BoxShadow(
              color: Color(0x66000000),
              blurRadius: 7,
              offset: Offset(1, 3),
            ),
          ],
        ),
        child: Column(
          children: [
            Container(
              height: 4,
              decoration: BoxDecoration(
                color: const Color(0xff48a971),
                borderRadius: BorderRadius.circular(4),
              ),
            ),
            const Spacer(),
            Text(
              kart.cevap,
              textAlign: TextAlign.center,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: const Color(0xff173b38),
                fontSize: compact ? 7 : 9,
                height: 1,
                fontWeight: FontWeight.w900,
              ),
            ),
            const Spacer(),
            Icon(
              Icons.check_circle_rounded,
              color: const Color(0xff2f8a5f),
              size: compact ? 13 : 16,
            ),
          ],
        ),
      ),
    );
  }
}

Color _konuRengi(String konu) {
  if (konu.contains('Akarsu') || konu.contains('Göl'))
    return const Color(0xff63a7d6);
  if (konu.contains('Dağ') || konu.contains('Ova') || konu.contains('Plato'))
    return const Color(0xffd08d55);
  if (konu.contains('Harita')) return const Color(0xffd75e69);
  if (konu.contains('Maden') || konu.contains('Enerji'))
    return const Color(0xff9f7dc2);
  if (konu.contains('İklim') || konu.contains('Toprak'))
    return const Color(0xff6eaf7c);
  if (konu.contains('Karst')) return const Color(0xffa7a28c);
  return const Color(0xff65a7a0);
}

IconData _konuIkonu(String konu) {
  if (konu.contains('Akarsu') || konu.contains('Göl'))
    return Icons.water_rounded;
  if (konu.contains('Dağ')) return Icons.terrain_rounded;
  if (konu.contains('Ova') || konu.contains('Plato'))
    return Icons.landscape_rounded;
  if (konu.contains('Harita')) return Icons.map_rounded;
  if (konu.contains('Maden') || konu.contains('Enerji'))
    return Icons.diamond_rounded;
  if (konu.contains('İklim') || konu.contains('Toprak'))
    return Icons.park_rounded;
  if (konu.contains('Karst')) return Icons.filter_hdr_rounded;
  return Icons.explore_rounded;
}

class OkeySonucEkrani extends StatelessWidget {
  const OkeySonucEkrani({
    super.key,
    required this.masa,
    required this.oyuncular,
    required this.kazanan,
    required this.neden,
    required this.jeton,
    required this.tekrar,
    required this.cikis,
  });
  final SanalMasa masa;
  final List<MasaOyuncusu> oyuncular;
  final MasaOyuncusu kazanan;
  final String neden;
  final ValueNotifier<int> jeton;
  final VoidCallback tekrar;
  final VoidCallback cikis;

  @override
  Widget build(BuildContext context) {
    final sirali = List<MasaOyuncusu>.of(oyuncular)
      ..sort((a, b) {
        final fark = b.dogruKartlar.length.compareTo(a.dogruKartlar.length);
        return fark == 0 ? b.puan.compareTo(a.puan) : fark;
      });
    final senKazandin = kazanan == oyuncular.first;
    const madalyalar = [
      Color(0xffffc83d),
      Color(0xffd7dde8),
      Color(0xffe39a5a),
      Color(0xff8f86c9),
    ];
    return Scaffold(
      backgroundColor: const Color(0xff2e1470),
      body: YarismaZemini(
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Row(
              children: [
                Expanded(
                  flex: 4,
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        TweenAnimationBuilder<double>(
                          tween: Tween(begin: .4, end: 1),
                          duration: const Duration(milliseconds: 900),
                          curve: Curves.elasticOut,
                          builder: (context, olcek, cocuk) =>
                              Transform.scale(scale: olcek, child: cocuk),
                          child: Container(
                            width: 92,
                            height: 92,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              gradient: RadialGradient(
                                colors: senKazandin
                                    ? const [
                                        Color(0xffffe27a),
                                        Color(0xffff9f1c),
                                      ]
                                    : const [
                                        Color(0xff9d8cff),
                                        Color(0xff4a2bb8),
                                      ],
                              ),
                              border: Border.all(color: Colors.white, width: 3),
                              boxShadow: [
                                BoxShadow(
                                  color:
                                      (senKazandin
                                              ? const Color(0xffffc83d)
                                              : const Color(0xff9d7bff))
                                          .withValues(alpha: .7),
                                  blurRadius: 28,
                                  spreadRadius: 4,
                                ),
                              ],
                            ),
                            child: Icon(
                              senKazandin
                                  ? Icons.emoji_events_rounded
                                  : Icons.military_tech_rounded,
                              color: Colors.white,
                              size: 54,
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          senKazandin
                              ? 'Elini açtın!'
                              : '${kazanan.ad} bitirdi',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 28,
                            fontWeight: FontWeight.w900,
                            shadows: [
                              Shadow(
                                color: Color(0x88000000),
                                offset: Offset(0, 2),
                                blurRadius: 4,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          neden,
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Color(0xffe2dcff)),
                        ),
                        const SizedBox(height: 14),
                        if (senKazandin)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              gradient: const LinearGradient(
                                colors: [Color(0xff34d399), Color(0xff16a34a)],
                              ),
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(color: Colors.white70),
                            ),
                            child: Text(
                              'Masa ödülü: +${binlikAyir(masa.odul)} Atlas Jetonu',
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                          ),
                        const SizedBox(height: 16),
                        SizedBox(
                          width: 260,
                          child: ParlakDugme(
                            renk: const Color(0xffff8a1f),
                            simge: Icons.refresh_rounded,
                            yazi: 'AYNI MASADA YENİ EL',
                            onTap: tekrar,
                          ),
                        ),
                        const SizedBox(height: 6),
                        TextButton.icon(
                          onPressed: cikis,
                          icon: const Icon(
                            Icons.home_rounded,
                            color: Colors.white,
                          ),
                          label: const Text(
                            'Salona dön',
                            style: TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 22),
                Expanded(
                  flex: 5,
                  child: Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: const Color(0x26ffffff),
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(
                        color: const Color(0x66ffffff),
                        width: 1.5,
                      ),
                      boxShadow: const [
                        BoxShadow(color: Color(0x44000000), blurRadius: 18),
                      ],
                    ),
                    child: SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(
                                Icons.leaderboard_rounded,
                                color: Color(0xffffc83d),
                              ),
                              const SizedBox(width: 8),
                              const Text(
                                'Masa skoru',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 20,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                              const Spacer(),
                              ValueListenableBuilder<int>(
                                valueListenable: jeton,
                                builder: (context, deger, _) =>
                                    _JetonKutusu(jeton: deger),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          for (var i = 0; i < sirali.length; i++)
                            Container(
                              margin: const EdgeInsets.only(bottom: 7),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 7,
                              ),
                              decoration: BoxDecoration(
                                color: sirali[i] == oyuncular.first
                                    ? const Color(0x40ffc83d)
                                    : const Color(0x1fffffff),
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: sirali[i] == oyuncular.first
                                      ? const Color(0xffffc83d)
                                      : const Color(0x33ffffff),
                                ),
                              ),
                              child: Row(
                                children: [
                                  Container(
                                    width: 30,
                                    height: 30,
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: madalyalar[min(i, 3)],
                                      border: Border.all(
                                        color: Colors.white,
                                        width: 1.5,
                                      ),
                                    ),
                                    child: Text(
                                      '${i + 1}',
                                      style: const TextStyle(
                                        color: Color(0xff2a1450),
                                        fontWeight: FontWeight.w900,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  CircleAvatar(
                                    radius: 13,
                                    backgroundColor: sirali[i].renk,
                                    child: Icon(
                                      sirali[i].simge,
                                      size: 15,
                                      color: Colors.white,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          sirali[i].ad,
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontWeight: FontWeight.w900,
                                          ),
                                        ),
                                        Text(
                                          '${sirali[i].acildi ? 'Açık' : 'Kapalı'} • ${sirali[i].dogruKartlar.length} doğru taş',
                                          style: const TextStyle(
                                            color: Color(0xffd5c9ff),
                                            fontSize: 11,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 9,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color: const Color(0x33000000),
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: Text(
                                      '${sirali[i].puan} P',
                                      style: const TextStyle(
                                        color: Color(0xffffd86b),
                                        fontWeight: FontWeight.w900,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          const SizedBox(height: 6),
                          const Text(
                            'Senin işlediğin taşlar',
                            style: TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            oyuncular.first.islenenKartlar.isEmpty
                                ? 'El açıldıktan sonra işlenen taş yok.'
                                : oyuncular.first.islenenKartlar
                                      .map((kart) => kart.cevap)
                                      .join(' • '),
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Color(0xffe2dcff)),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

GeoCard _kart(
  String id,
  String konu,
  String cevap,
  String soru,
  String aciklama,
) {
  return GeoCard(
    id: id,
    konu: konu,
    cevap: cevap,
    soru: soru,
    aciklama: aciklama,
  );
}

List<GeoCard> _grup(String id, String konu, List<String> satirlar) {
  return [
    for (var i = 0; i < satirlar.length; i++)
      _kart(
        id + '-' + i.toString(),
        konu,
        satirlar[i].split('~')[0],
        satirlar[i].split('~')[1],
        satirlar[i].split('~')[2],
      ),
  ];
}

List<GeoCard> _dersGrubu(
  Ders ders,
  String id,
  String konu,
  List<String> satirlar,
) {
  return [
    for (var i = 0; i < satirlar.length; i++)
      GeoCard(
        id: id + '-' + i.toString(),
        konu: konu,
        cevap: satirlar[i].split('~')[0],
        soru: satirlar[i].split('~')[1],
        aciklama: satirlar[i].split('~')[2],
        ders: ders,
      ),
  ];
}

GeoCard _harita(
  String id,
  String cevap,
  String soru,
  String aciklama,
  double x,
  double y,
  String isaret,
) {
  return GeoCard(
    id: id,
    konu: 'Numaralı Harita',
    cevap: cevap,
    soru: soru,
    aciklama: aciklama,
    harita: MapPin(x, y, isaret),
  );
}

final List<GeoCard> _temelCografyaHavuzu = [
  ..._grup('dag', 'Dağlar', [
    'Kaçkar Dağları~Türkiye’nin en fazla yağış alan dağ kuşağı hangisidir?~Kaçkarlar Doğu Karadeniz kıyısına paralel uzanır ve nemli havayı yükseltir.',
    'Toros Dağları~Akdeniz kıyısına paralel uzanıp iç kesimlerle ulaşımı zorlaştıran dağlar hangileridir?~Toroslar Akdeniz ikliminin içeriye sokulmasını sınırlar.',
    'Kuzey Anadolu Dağları~Karadeniz kıyısında ulaşımın güç olmasına neden olan dağ kuşağı hangisidir?~Kuzey Anadolu Dağları kıyıya paralel uzanır.',
    'Amanos Dağları~İskenderun Körfezi’nin doğusunda yükselen dağlar hangileridir?~Amanoslar Hatay çevresindedir.',
    'Cilo-Sat Dağları~Türkiye’nin güneydoğusunda yüksek ve sarp alan oluşturan dağlar hangileridir?~Cilo-Sat Dağları Hakkâri çevresindedir.',
    'Uludağ~Marmara Bölgesi’nde kış turizmiyle öne çıkan dağ hangisidir?~Uludağ Bursa il sınırları içindedir.',
    'Erciyes Dağı~Kayseri yakınındaki volkanik dağ hangisidir?~Erciyes İç Anadolu’daki yüksek volkanik dağlardandır.',
    'Ağrı Dağı~Türkiye’nin en yüksek noktası hangi dağdır?~Ağrı Dağı Doğu Anadolu’da İran sınırına yakındır.',
    'Süphan Dağı~Van Gölü’nün kuzeyinde bulunan volkanik dağ hangisidir?~Süphan Türkiye’nin yüksek volkanik dağlarındandır.',
    'Nemrut Dağı (Bitlis)~Van Gölü’nün batısındaki volkanik dağ hangisidir?~Bitlis’teki Nemrut kalderasıyla bilinir.',
    'Yıldız Dağları~Trakya’da Karadeniz kıyısına yakın alçak dağlar hangileridir?~Yıldız Dağları Trakya’nın kuzeyindedir.',
    'Küre Dağları~Batı Karadeniz’de orman örtüsüyle dikkat çeken dağlar hangileridir?~Küre Dağları Karadeniz dağ kuşağının parçasıdır.',
    'Canik Dağları~Samsun-Ordu çevresinde uzanan Orta Karadeniz dağları hangileridir?~Canik Dağları kıyı gerisinde yer alır.',
    'Menteşe Dağlık Yöresi~Muğla çevresindeki engebeli Ege-Akdeniz geçiş alanı hangisidir?~Menteşe yöresinde engebelilik ve orman alanı geniştir.',
    'Bozdağlar~Gediz ve Küçük Menderes grabenleri arasında yükselen dağlar hangileridir?~Bozdağlar Ege horst-graben sisteminin parçasıdır.',
    'Aydın Dağları~Büyük Menderes ile Küçük Menderes ovaları arasında uzanan horst hangisidir?~Aydın Dağları doğu-batı doğrultusunda uzanır.',
    'Ilgaz Dağları~Batı Karadeniz ile İç Anadolu geçişinde bulunan dağlar hangileridir?~Ilgaz Dağları Kastamonu-Çankırı çevresindedir.',
    'Sultan Dağları~Göller Yöresi ile İç Anadolu arasında uzanan dağ hangisidir?~Sultan Dağları Afyonkarahisar-Isparta çevresindedir.',
  ]),
  ..._grup('ova', 'Ovalar ve Platolar', [
    'Çukurova~Seyhan ve Ceyhan nehirlerinin oluşturduğu geniş delta ovası hangisidir?~Çukurova önemli pamuk, narenciye ve mısır alanıdır.',
    'Konya Ovası~Türkiye’nin en geniş düzlüklerinden biri olan ova hangisidir?~Konya Ovası kapalı havza özelliği gösterir.',
    'Bafra Ovası~Kızılırmak’ın Karadeniz’e döküldüğü yerde oluşturduğu delta hangisidir?~Bafra Ovası Samsun çevresindedir.',
    'Çarşamba Ovası~Yeşilırmak’ın oluşturduğu Karadeniz deltası hangisidir?~Çarşamba Ovası Samsun’un doğusundadır.',
    'Ergene Ovası~Trakya’da ayçiçeği üretiminin yaygın olduğu ova hangisidir?~Ergene Ovası Marmara’da geniş tarım alanları sunar.',
    'Erzurum Ovası~Yüksekliği fazla olduğu için yazları serin geçen Doğu Anadolu ovası hangisidir?~Erzurum Ovası karasal iklimin sert görüldüğü alanlardandır.',
    'Iğdır Ovası~Doğu Anadolu’da mikroklima etkisiyle tarımsal çeşitliliği artan ova hangisidir?~Iğdır çevresine göre daha alçakta kalır.',
    'Muş Ovası~Doğu Anadolu’nun geniş tarım ovalarından biri hangisidir?~Muş Ovası yüksek plato ve dağlarla çevrilidir.',
    'Harran Ovası~GAP sulamalarıyla pamuk ve tahıl üretimi artan ova hangisidir?~Harran Ovası Şanlıurfa çevresindedir.',
    'Amik Ovası~Hatay’da Asi Nehri çevresinde yer alan verimli ova hangisidir?~Amik Ovası Akdeniz ile Güneydoğu geçişindedir.',
    'Erzurum-Kars Platosu~Büyükbaş hayvancılığın yaygın olduğu yüksek plato hangisidir?~Erzurum-Kars Platosu uzun kış koşullarıyla bilinir.',
    'Haymana Platosu~Ankara’nın güneyinde uzanan İç Anadolu platosu hangisidir?~Haymana Platosu bozkır görünümündedir.',
    'Cihanbeyli Platosu~Tuz Gölü çevresindeki kurak ve düz plato hangisidir?~Cihanbeyli karstik obrukların da görüldüğü alandır.',
    'Obruk Platosu~Karstik çöküntü çukurlarının yoğun olduğu İç Anadolu platosu hangisidir?~Obruk Platosu Konya çevresindedir.',
    'Teke Platosu~Antalya’nın batısındaki kalkerli ve engebeli plato hangisidir?~Teke Platosu karstik şekiller bakımından zengindir.',
    'Taşeli Platosu~Akdeniz’de nüfusu seyrek, karstik şekilleri yaygın plato hangisidir?~Taşeli Platosu Mersin-Antalya arasında uzanır.',
    'Gaziantep Platosu~Fıstık üretimiyle öne çıkan Güneydoğu Anadolu platosu hangisidir?~Gaziantep Platosu Fırat’ın batısındadır.',
    'Bozok Platosu~Yozgat çevresinde görülen İç Anadolu platosu hangisidir?~Bozok Platosu bozkır görünümüyle bilinir.',
  ]),
  ..._grup('su', 'Akarsular ve Göller', [
    'Kızılırmak~Tamamı Türkiye sınırları içinde doğup denize dökülen en uzun akarsu hangisidir?~Kızılırmak Bafra Ovası’nı oluşturur.',
    'Fırat Nehri~GAP kapsamında barajlarla hidroelektrik üretilen akarsu hangisidir?~Fırat üzerinde Keban, Karakaya ve Atatürk barajları vardır.',
    'Dicle Nehri~Güneydoğu Anadolu’dan doğup Irak’a geçen akarsu hangisidir?~Dicle, Fırat ile birleşerek Şattülarap’ı oluşturur.',
    'Sakarya Nehri~İç Anadolu’dan doğup Karadeniz’e ulaşan akarsu hangisidir?~Sakarya Adapazarı çevresinden geçer.',
    'Gediz Nehri~Manisa çevresinden geçerek Ege’ye dökülen akarsu hangisidir?~Gediz Havzası üzüm üretimi ve alüvyal ovalarıyla bilinir.',
    'Büyük Menderes Nehri~Aydın çevresindeki incir alanlarını sulayan Ege akarsuyu hangisidir?~Büyük Menderes geniş kıvrımlar çizerek akar.',
    'Küçük Menderes Nehri~Efes çevresindeki alüvyon birikimiyle ilişkilendirilen akarsu hangisidir?~Küçük Menderes deltası antik limanları etkilemiştir.',
    'Yeşilırmak~Çarşamba Ovası’nı oluşturan Karadeniz akarsuyu hangisidir?~Yeşilırmak Kelkit ve Çekerek kollarıyla beslenir.',
    'Çoruh Nehri~Hızlı akışı ve hidroelektrik potansiyeli yüksek akarsu hangisidir?~Çoruh Artvin’den geçerek Karadeniz’e ulaşır.',
    'Asi Nehri~Türkiye’de güneye doğru akarak Hatay’da denize dökülen akarsu hangisidir?~Asi Nehri Amik Ovası’yla ilişkilidir.',
    'Ceyhan Nehri~Çukurova’yı besleyen Akdeniz akarsularından biri hangisidir?~Ceyhan Seyhan ile birlikte Çukurova tarımını destekler.',
    'Seyhan Nehri~Adana’dan geçerek Akdeniz’e ulaşan akarsu hangisidir?~Seyhan Nehri Çukurova’nın sulanmasında önemlidir.',
    'Aras Nehri~Doğu Anadolu’dan doğup Kura ile birleşen sınır aşan akarsu hangisidir?~Aras Iğdır Ovası çevresinden geçer.',
    'Van Gölü~Türkiye’nin en büyük gölü ve sodalı gölü hangisidir?~Van Gölü kapalı havzada yer alır.',
    'Tuz Gölü~Tuz üretimiyle öne çıkan sığ göl hangisidir?~Tuz Gölü İç Anadolu’daki kapalı havzadadır.',
    'Beyşehir Gölü~Türkiye’nin en büyük tatlı su gölü hangisidir?~Beyşehir Gölü Göller Yöresi’ndedir.',
    'Eğirdir Gölü~Isparta çevresindeki önemli tatlı su gölü hangisidir?~Eğirdir karstik arazide oluşmuş göllerdendir.',
    'Sapanca Gölü~Marmara’da tektonik oluğa yerleşmiş göl hangisidir?~Sapanca Gölü İzmit Körfezi ile Sakarya arasındadır.',
  ]),
  ..._grup('sekil', 'Yer Şekilleri', [
    'Horst-Graben Sistemi~Ege’de dağların doğu-batı uzanmasına ve çöküntü ovalarına yol açan tektonik yapı nedir?~Horstlar yükselen, grabenler çöken bloklardır.',
    'Delta Ovası~Akarsuyun denize döküldüğü yerde alüvyon biriktirmesiyle oluşan şekil nedir?~Delta için gelgit ve dalga etkisi zayıf olmalıdır.',
    'Menderes~Eğimin azaldığı yerlerde akarsuyun kıvrımlar çizerek akmasına ne denir?~Büyük Menderes bu şekle adını vermiştir.',
    'Birikinti Konisi~Dağ eteğinde eğimin aniden azaldığı yerde akarsuyun bıraktığı yelpaze biçimli şekil nedir?~Birikinti konileri iç kesimlerde sık görülür.',
    'Peribacaları~Volkanik tüflerin aşınmasıyla Kapadokya’da oluşan şekiller hangileridir?~Peribacaları iç ve dış kuvvetlerin ortak ürünüdür.',
    'Falez~Dalga aşındırmasıyla kıyıda oluşan dik yamaçlara ne denir?~Falezler Antalya kıyılarında yaygındır.',
    'Kıyı Oku~Dalga ve akıntıların malzemeyi kıyı boyunca biriktirmesiyle oluşan şekil nedir?~Kıyı okları koyların önünü kapatabilir.',
    'Tombolo~Bir adanın birikme sonucunda karaya bağlanmasıyla oluşan şekil nedir?~Tombolo saplı ada olarak da bilinir.',
    'Lagün~Kıyı kordonu gerisinde kalan sığ göle ne denir?~Lagünler kıyı birikim şekilleriyle ilişkilidir.',
    'Traverten~Kalsiyum karbonatlı suların çökelmesiyle oluşan basamaklı şekil nedir?~Pamukkale travertenleri bunun ünlü örneğidir.',
    'Heyelan~Eğimli ve yağışlı arazilerde toprağın kütle hâlinde kaymasına ne denir?~Heyelan Doğu Karadeniz’de sık görülür.',
    'Erozyon~Toprağın su ve rüzgârla taşınarak verim kaybetmesine ne denir?~Bitki örtüsünün zayıf olduğu eğimli alanlarda artar.',
    'Kırgıbayır~Kurak bölgelerde sel sularının aşındırmasıyla oluşan engebeli arazi nedir?~Kırgıbayırlar İç Anadolu ve Güneydoğu’da görülür.',
    'Kumul~Rüzgârın taşıdığı kumları biriktirmesiyle oluşan şekil nedir?~Kumullar kurak alanlarda ve bazı kıyılarda görülür.',
    'Seki (Taraça)~Akarsu vadilerinde eski taban seviyelerinin basamak hâlinde kalmasına ne denir?~Seki oluşumu akarsuyun yeniden canlanmasıyla ilişkilidir.',
    'Boğaz Vadi~Akarsuyun dağ sıralarını yararak açtığı dar ve derin yarılma hangisidir?~Boğaz vadiler ulaşım güzergâhlarında önemlidir.',
  ]),
  ..._grup('karst', 'Karstik Şekiller', [
    'Lapya~Kalkerli arazide çözünme sonucu oluşan küçük oluklu yüzey şekli nedir?~Lapya karstlaşmanın ilk aşamalarındandır.',
    'Dolin~Karstik arazide oluşan çanak biçimli küçük çukura ne denir?~Dolinler zamanla birleşebilir.',
    'Uvala~Birden fazla dolinin birleşmesiyle oluşan karstik çukurluk nedir?~Uvala dolinden büyük, polyeden küçüktür.',
    'Polye~Karstik bölgelerde tabanı düz geniş kapalı çukurlara ne denir?~Polyeler tarım alanı olarak değerlendirilebilir.',
    'Obruk~Yer altındaki boşlukların çökmesiyle oluşan derin karstik çukur nedir?~Konya çevresinde obruklar yaygındır.',
    'Düden~Yüzey sularının yer altına geçtiği karstik yutak nedir?~Düdenler kalkerli arazilerde akarsuları kesintiye uğratır.',
    'Karstik Mağara~Kalkerli alanlarda yer altı sularının çözündürmesiyle oluşan boşluk nedir?~Mağaralarda sarkıt ve dikitler gelişebilir.',
    'Sarkıt ve Dikit~Mağaralarda damlayan kireçli suların birikmesiyle oluşan şekiller hangileridir?~Sarkıt tavandan, dikit tabandan gelişir.',
    'Toros Karst Kuşağı~Kalkerli yapısı nedeniyle çözünme şekillerinin en yaygın görüldüğü dağ kuşağı hangisidir?~Toroslar kalkerli yapısı nedeniyle karstlaşmaya elverişlidir.',
    'Göller Yöresi~Tektonik ve karstik çanakların yoğun olduğu Isparta-Burdur çevresi hangi adla anılır?~Göller Yöresi karstik ve tektonik göller barındırır.',
  ]),
  ..._grup('iklim', 'İklim, Toprak ve Bitki', [
    'Akdeniz İklimi~Yazları sıcak-kurak, kışları ılık-yağışlı iklim tipi hangisidir?~Akdeniz ikliminde turunçgil ve zeytin yaygındır.',
    'Karadeniz İklimi~Her mevsim yağışlı olup ormanların geniş yer kapladığı iklim tipi hangisidir?~Karadeniz ikliminde çay ve fındık önemlidir.',
    'Karasal İklim~Yaz-kış sıcaklık farkının fazla olduğu İç ve Doğu Anadolu iklimi hangisidir?~Karasal iklimde bozkır yaygındır.',
    'Maki~Akdeniz ikliminde görülen kısa boylu her dem yeşil çalılara ne denir?~Maki kızılçamların tahribiyle genişleyebilir.',
    'Bozkır~Kurak ve yarı kurak İç Anadolu’da görülen kısa boylu ot topluluğu nedir?~Bozkır yağış yetersizliği nedeniyle yaygındır.',
    'Alpin Çayır~Yüksek dağların orman üst sınırında görülen ot topluluğu nedir?~Alpin çayırlar yazın hayvancılık için kullanılır.',
    'Terra Rossa~Akdeniz kıyılarındaki kalkerli arazilerde görülen kırmızı toprak türü hangisidir?~Terra rossa demir oksit nedeniyle kırmızıdır.',
    'Alüvyal Toprak~Akarsuların taşıdığı malzemeleri biriktirmesiyle oluşan verimli toprak türü hangisidir?~Alüvyal topraklar ova tabanlarında yaygındır.',
    'Kahverengi Orman Toprağı~Karadeniz ve Marmara’da ağaç örtüsü altında gelişen toprak türü hangisidir?~Bu toprak Karadeniz ve Marmara’da yaygındır.',
    'Çernezyom~Erzurum-Kars çevresinde çayır örtüsü altında gelişen koyu renkli toprak türü hangisidir?~Çernezyom humus bakımından zengindir.',
    'Tundra Toprağı~Yüksek dağlarda soğuk koşullarda görülen sığ toprak türü hangisidir?~Tundra toprakları Türkiye’de sınırlı görülür.',
    'Rüzgâr Erozyonu~Kurak alanlarda toprağı taşıyan dış kuvvet hangisidir?~Rüzgâr erozyonu İç Anadolu’da tarımı etkileyebilir.',
  ]),
  ..._grup('ekonomi', 'Tarım, Maden ve Enerji', [
    'Ordu ve Giresun~Türkiye’de fındık üretiminin en yoğun olduğu iller hangileridir?~Doğu Karadeniz’in nemli iklimi fındık için uygundur.',
    'Rize~Yıl boyu yağış alması nedeniyle çay üretiminin merkezi olan il hangisidir?~Rize Türkiye çay üretiminde ilk sıradadır.',
    'Ege ve Marmara Kıyıları~Zeytin üretiminin en yaygın olduğu kıyı kuşakları hangileridir?~Akdeniz iklimi zeytinin yayılış alanını belirler.',
    'Aydın~Kuru incir üretimiyle öne çıkan il hangisidir?~Büyük Menderes Havzası incir için elverişlidir.',
    'Manisa~Gediz Ovası’nda çekirdeksiz kuru üzüm üretimiyle öne çıkan il hangisidir?~Manisa Türkiye üzüm üretiminde öndedir.',
    'Pamuk~Çukurova ve Harran’da sulamayla yoğun olarak yetiştirilen lifli sanayi bitkisi hangisidir?~Sıcaklık ve su isteği yüksektir.',
    'Fıstık~Gaziantep, Şanlıurfa ve Siirt çevresinde kurak koşullara uyumlu yetiştirilen kuru meyve hangisidir?~Güneydoğu Anadolu bu üründe öndedir.',
    'Malatya~Kuru kayısı üretiminde dünyada öne çıkan il hangisidir?~Karasal iklim ve sulama kayısı için uygundur.',
    'Isparta~Göller Yöresi’nde elma ve gül yağı üretimiyle öne çıkan il hangisidir?~Isparta çevresinde meyvecilik gelişmiştir.',
    'Ayçiçeği~Trakya’da en geniş alanda yetiştirilen yağ bitkisi hangisidir?~Ergene Havzası bu ürünün merkezidir.',
    'Şeker Pancarı~İç Anadolu’daki tatlandırıcı fabrikalarının hammaddesi olan sanayi bitkisi hangisidir?~Fabrikalar üretim alanlarına yakın kurulur.',
    'Buğday~Konya Ovası’nda en geniş alanda ekilen tahıl hangisidir?~İç Anadolu “tahıl ambarı” olarak bilinir.',
    'Bor~Eskişehir, Kütahya ve Balıkesir çevresinde çıkarılan, rezervinde Türkiye’nin dünyada önde olduğu element hangisidir?~Türkiye dünya rezervlerinin büyük bölümüne sahiptir.',
    'Divriği~Sivas’ta demir yataklarıyla özdeşleşen ilçe hangisidir?~Karabük ve Ereğli demir-çelik fabrikalarını besler.',
    'Taş Kömürü~Zonguldak havzasında çıkarılan ve demir-çelik sanayisinde kullanılan yakıt hangisidir?~Türkiye’de yalnızca Batı Karadeniz’de çıkarılır.',
    'Afşin-Elbistan~Büyük termik santralleriyle bilinen Kahramanmaraş yöresi hangisidir?~Bu yöredeki linyit santrallerde yakılır.',
    'Batman~Karasal ham petrol üretimiyle öne çıkan il hangisidir?~Batman’da rafineri de bulunur.',
    'Murgul~Artvin’de bakır yataklarıyla bilinen ilçe hangisidir?~Murgul Türkiye’nin eski bakır işletmelerindendir.',
    'Seydişehir~Alüminyum tesisleriyle bilinen Konya ilçesi hangisidir?~Bu tesislerde boksit cevheri işlenir.',
    'Jeotermal Enerji~Aydın-Denizli fay hatları boyunca sıcak sulardan elde edilen enerji türü hangisidir?~Fay hatları yer altı ısısının yüzeye çıkmasını sağlar.',
    'Çeşme~Santrallerinin yoğun olduğu, sürekli esen havasıyla bilinen İzmir yarımadası hangisidir?~Çeşme-Alaçatı rüzgâr enerjisi potansiyeliyle bilinir.',
    'Fırat Havzası~Keban, Karakaya ve Atatürk barajlarıyla enerji üretiminin öne çıktığı havza hangisidir?~Bu havzada büyük baraj projeleri vardır.',
  ]),
  ..._grup('beseri', 'Nüfus ve Ulaşım', [
    'Marmara Bölgesi~Nüfus yoğunluğu, sanayi ve ticaretin en fazla olduğu bölge hangisidir?~Marmara İstanbul etkisiyle en yoğun nüfuslu bölgedir.',
    'Doğu Anadolu Bölgesi~Yükselti ve sert iklim nedeniyle nüfus yoğunluğu en az olan bölge hangisidir?~Doğu Anadolu’da yerleşmeler seyrektir.',
    'İstanbul Boğazı~Karadeniz ile Marmara Denizi’ni birleştiren doğal su yolu hangisidir?~İstanbul Boğazı dünya deniz ulaşımı için stratejiktir.',
    'Çanakkale Boğazı~Marmara Denizi ile Ege Denizi’ni bağlayan boğaz hangisidir?~Çanakkale ve İstanbul Türk Boğazları Sistemidir.',
    'Samsun Limanı~Orta Karadeniz’in iç kesimlerle bağlantısında öne çıkan liman hangisidir?~Samsun Limanı ulaşım merkezi niteliğindedir.',
    'GAP~Fırat ve Dicle üzerinde sulama-enerji amaçlı yürütülen proje hangisidir?~GAP Güneydoğu Anadolu’da tarım ve enerjiyi kapsar.',
    'DAP~Doğu Anadolu’da hayvancılık ve tarım altyapısını geliştiren proje hangisidir?~DAP bölgesel kalkınmaya yöneliktir.',
    'Konya Kapalı Havzası~Sularını denize ulaştıramayan göl ve ovaların bulunduğu havza hangisidir?~Tuz Gölü çevresi kapalı havzadır.',
    'Enine Kıyı Tipi~Dağların kıyıya dik uzanması nedeniyle koy ve körfezlerin çok olduğu kıyı tipi hangisidir?~Ege kıyılarında enine kıyı tipi görülür.',
    'Boyuna Kıyı Tipi~Dağların kıyıya paralel uzandığı kıyı tipi hangisidir?~Karadeniz ve Akdeniz kıyılarında boyuna kıyı tipi görülür.',
    'Mevsimlik Göç~Tarım, turizm veya hayvancılığa bağlı dönemsel nüfus hareketi nedir?~Yaylacılık ve turizm buna örnektir.',
    'Yaylacılık~Yazın hayvanları otlatmak için yüksek alanlara çıkma faaliyeti nedir?~Yaylacılık Karadeniz ve Doğu Anadolu’da yaygındır.',
  ]),
  ..._grup('konum', 'Konum ve Bölgeler', [
    'Kuzey Yarım Küre~Türkiye Ekvator’un hangi tarafında yer alır?~Türkiye 36°-42° kuzey enlemleri arasındadır.',
    '76 Dakika~Türkiye’nin en doğusu ile en batısı arasındaki yerel saat farkı ne kadardır?~Türkiye 26°-45° doğu boylamları arasında 19 boylam genişliğindedir.',
    'Sinop~Türkiye’nin en kuzey noktası İnceburun hangi ildedir?~İnceburun yaklaşık 42° kuzey enlemindedir.',
    'Hatay~Türkiye’nin en güney noktası Beysun Köyü hangi ildedir?~Bu nokta yaklaşık 36° kuzey enlemindedir.',
    'Iğdır~Türkiye’nin en doğu noktası Dilucu hangi ildedir?~Dilucu Nahçıvan sınırındadır.',
    'Çanakkale~Türkiye’nin en batı noktası Avlaka Burnu hangi ildedir?~Avlaka Burnu Gökçeada’dadır.',
    'Gökçeada~Türkiye’nin yüz ölçümü en büyük adası hangisidir?~Çanakkale’ye bağlıdır.',
    'Matematik Konum~Bir yerin enlem ve boylam değerleriyle belirtilen yerine ne denir?~Özel konum ise çevresindeki denizler, komşular ve yer şekilleriyle açıklanır.',
    'Özel Konum~Bir yerin denizlere, komşu ülkelere ve yer şekillerine göre durumuna ne denir?~Türkiye’nin üç yanının denizlerle çevrili olması buna örnektir.',
    'Suriye~Türkiye’nin en uzun kara sınırına sahip olduğu komşusu hangisidir?~Bu sınır yaklaşık 900 km’dir.',
    'Nahçıvan~Türkiye’nin en kısa kara sınırını paylaştığı komşu toprak hangisidir?~Bu sınır yaklaşık 11 km’dir ve Azerbaycan’a bağlıdır.',
    '21 Haziran~Türkiye’de en uzun gündüzün yaşandığı tarih hangisidir?~Kuzey Yarım Küre’de yaz gün dönümüdür.',
    '21 Aralık~Türkiye’de en uzun gecenin yaşandığı tarih hangisidir?~Kuzey Yarım Küre’de kış gün dönümüdür.',
    'Karadeniz Bölgesi~Türkiye’de en fazla yağış alan coğrafi bölge hangisidir?~Rize çevresinde yıllık yağış 2000 mm’yi aşar.',
    'Güneydoğu Anadolu Bölgesi~Yüz ölçümü en küçük coğrafi bölgemiz hangisidir?~GAP bu bölgededir.',
    'İç Anadolu Bölgesi~Türkiye’de en az yağış alan coğrafi bölge hangisidir?~Tuz Gölü çevresi en kurak alandır.',
    'Akdeniz Bölgesi~Örtü altı tarımının en yaygın olduğu bölge hangisidir?~Antalya ve Mersin bu alanda öndedir.',
    'Ege Bölgesi~Dağların kıyıya dik uzandığı ve çöküntü ovalarının denize açıldığı bölge hangisidir?~Bu yapı deniz etkisinin iç kesimlere sokulmasını sağlar.',
  ]),
  ..._grup('sss', 'Sık Sorulan Sorular', [
    'Konya~Yüz ölçümü en büyük ilimiz hangisidir?~Konya’nın yüz ölçümü 38 bin km²’yi aşar.',
    'Yalova~Yüz ölçümü en küçük ilimiz hangisidir?~Yalova Marmara Bölgesi’ndedir.',
    'Bayburt~Nüfusu en az olan ilimiz hangisidir?~Bayburt Karadeniz Bölgesi’nin iç kesimindedir.',
    'Tunceli~Nüfus yoğunluğu en düşük ilimiz hangisidir?~Dağlık ve engebeli yapı yerleşmeyi sınırlar.',
    'Ardahan~Yıllık ortalama sıcaklığı en düşük illerimizden biri olan kuzeydoğu ili hangisidir?~Yükselti ve karasallık kışları çok sertleştirir.',
    'Kuzey Anadolu Fay Hattı~Marmara’dan Erzincan’a uzanan, en etkin deprem kuşağımız hangisidir?~1999 Gölcük depremi bu hat üzerinde oldu.',
    'Lodos~Marmara’da güneybatıdan esen, kar erimelerine ve deniz fırtınalarına yol açan rüzgâr hangisidir?~Lodos ılık ve nemli bir rüzgârdır.',
    'Poyraz~Kuzeydoğudan esen, kışın kar yağışı getiren soğuk rüzgâr hangisidir?~Marmara ve Karadeniz’de etkilidir.',
    'Samyeli~Güneydoğu Anadolu’ya Suriye çöllerinden gelen sıcak ve kuru rüzgâr hangisidir?~Ekinleri kavurabilir.',
    'Keban Barajı~Fırat üzerinde kurulan ilk büyük baraj hangisidir?~Elazığ’dadır, 1974’te tamamlandı.',
    'Atatürk Barajı~Hacim ve kurulu güç bakımından Türkiye’nin en büyük barajı hangisidir?~Fırat üzerindedir ve GAP’ın merkezidir.',
    'Nadas~Toprağın nem biriktirmesi için bir yıl boş bırakılmasına ne denir?~Kuraklık nedeniyle İç Anadolu’da yaygındır.',
    'Ekim Nöbeti~Aynı tarlaya her yıl farklı ürün ekilerek verimin korunmasına ne denir?~Nadas alanlarının azaltılmasında kullanılır.',
    'Seracılık~Turfanda sebze yetiştirilen örtü altı tarım yöntemi nedir?~Akdeniz kıyılarında kış ılıklığı nedeniyle yaygındır.',
    'Edremit Körfezi~Kaz Dağları eteğinde zeytinlikleriyle ünlü Ege körfezi hangisidir?~Balıkesir sınırları içindedir.',
    'Palandöken~Erzurum’da kış turizmiyle bilinen dağ hangisidir?~2011 Kış Üniversite Oyunları burada yapıldı.',
    'Kapalı Havza~Sularını denize ulaştıramayan akarsu havzalarına ne denir?~Van Gölü ve Tuz Gölü havzaları örnektir.',
    'Mikroklima~Çevresinden farklı, küçük bir alana özgü iklime ne denir?~Iğdır ve Rize çevresi örnek gösterilir.',
  ]),
  _harita(
    'map-1',
    'Erzurum-Kars Platosu',
    'Haritada I numaralı yüksek düzlük hangi platodur?',
    'I numaralı alan kuzeydoğudaki Erzurum-Kars Platosu’dur.',
    42,
    40.3,
    'I',
  ),
  _harita(
    'map-2',
    'Çukurova',
    'Haritada II numaralı delta ovası hangisidir?',
    'II numaralı alan Seyhan ve Ceyhan’ın oluşturduğu Çukurova’dır.',
    35.3,
    36.9,
    'II',
  ),
  _harita(
    'map-3',
    'Bafra Ovası',
    'Haritada III numaralı Karadeniz deltası hangisidir?',
    'III numaralı alan Kızılırmak’ın oluşturduğu Bafra Ovası’dır.',
    35.9,
    41.6,
    'III',
  ),
  _harita(
    'map-4',
    'Ağrı Dağı',
    'Haritada IV numaralı Türkiye’nin en yüksek dağı hangisidir?',
    'IV numaralı işaret Ağrı Dağı’nı gösterir.',
    44.3,
    39.7,
    'IV',
  ),
  _harita(
    'map-5',
    'Tuz Gölü',
    'Haritada V numaralı tuz üretim gölü hangisidir?',
    'V numaralı nokta İç Anadolu’daki Tuz Gölü’dür.',
    33.4,
    38.8,
    'V',
  ),
  _harita(
    'map-6',
    'Kaçkar Dağları',
    'Haritada VI numaralı yoğun yağış alan dağ kuşağı hangisidir?',
    'VI numaralı nokta Doğu Karadeniz’deki Kaçkar Dağları’dır.',
    41.15,
    40.85,
    'VI',
  ),
  _harita(
    'map-7',
    'Van Gölü',
    'Haritada VII numaralı Türkiye’nin en büyük gölü hangisidir?',
    'VII numaralı alan Van Gölü’dür.',
    42.9,
    38.65,
    'VII',
  ),
  _harita(
    'map-8',
    'Gediz Nehri',
    'Haritada VIII numaralı Ege akarsuyu hangisidir?',
    'VIII numaralı alan Manisa çevresinden Ege’ye ulaşan Gediz’dir.',
    27.9,
    38.6,
    'VIII',
  ),
  _harita(
    'map-9',
    'Fırat Nehri',
    'Haritada IX numaralı GAP barajlarıyla öne çıkan akarsu hangisidir?',
    'IX numaralı alan Fırat Nehri’dir.',
    39,
    38.5,
    'IX',
  ),
  _harita(
    'map-10',
    'Istranca Dağları',
    'Haritada X numaralı Trakya dağ kuşağı hangisidir?',
    'X numaralı işaret Istranca Dağları’nı gösterir.',
    27.6,
    41.8,
    'X',
  ),
  _harita(
    'map-11',
    'Konya Ovası',
    'Haritada XI numaralı geniş İç Anadolu ovası hangisidir?',
    'XI numaralı alan Konya Ovası’dır.',
    32.8,
    37.7,
    'XI',
  ),
  _harita(
    'map-12',
    'Toros Dağları',
    'Haritada XII numaralı Akdeniz’e paralel dağ kuşağı hangisidir?',
    'XII numaralı alan Toroslar’dır.',
    33.5,
    37,
    'XII',
  ),
  _harita(
    'map-13',
    'Çoruh Nehri',
    'Haritada XIII numaralı hızlı akışıyla bilinen akarsu hangisidir?',
    'XIII numaralı nokta Çoruh Nehri’dir.',
    41.6,
    40.9,
    'XIII',
  ),
  _harita(
    'map-14',
    'Menteşe Yöresi',
    'Haritada XIV numaralı engebeli Ege-Akdeniz geçiş alanı hangisidir?',
    'XIV numaralı alan Menteşe Yöresi’dir.',
    28.4,
    37.2,
    'XIV',
  ),
  _harita(
    'map-15',
    'Harran Ovası',
    'Haritada XV numaralı GAP sulamalarıyla gelişen ova hangisidir?',
    'XV numaralı alan Harran Ovası’dır.',
    39,
    36.85,
    'XV',
  ),
  _harita(
    'map-16',
    'Zonguldak Havzası',
    'Haritada XVI numaralı maden havzası hangisidir?',
    'XVI numaralı nokta Zonguldak havzasıdır.',
    31.8,
    41.45,
    'XVI',
  ),
];

final List<GeoCard> cografyaSoruHavuzu = List<GeoCard>.unmodifiable(
  _temelCografyaHavuzu,
);
