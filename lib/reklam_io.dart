import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter/widgets.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

/// AdMob geçiş reklamı birimi (Atlas Masası, "el sonu"). Yalnız yayın
/// (release) derlemesinde gerçek birim kullanılır; geliştirme sırasında
/// Google'ın deneme birimi gösterilir ki kendi tıklamalarımız hesaba geçersiz
/// trafik olarak yazılmasın. Uygulama kimliği AndroidManifest.xml içindedir.
/// Telefonda release denemesi için `--dart-define=DENEME_REKLAM=true` ile
/// derlenirse yine deneme birimleri kullanılır.
const bool _gercekReklam =
    kReleaseMode && !bool.fromEnvironment('DENEME_REKLAM');

const String _gecisBirimi = _gercekReklam
    ? 'ca-app-pub-5399041518311094/8371938201'
    : 'ca-app-pub-3940256099942544/1033173712';

/// İki geçiş reklamı arasındaki en kısa süre. Geçiş reklamı yalnız doğal
/// duraklarda (masaya giriş/çıkış, el sonu, maç sonu) gösterilir; bundan
/// daha sık gösterim AdMob politikasına aykırı sayılıp hesabın
/// kısıtlanmasına yol açabilir.
const Duration _enKisaAralik = Duration(seconds: 30);

InterstitialAd? _hazirReklam;
bool _yukleniyor = false;
bool _baslatildi = false;
bool _onayIstendi = false;
bool _gosteriliyor = false;
DateTime? _sonGosterim;

bool get _destekleniyor => Platform.isAndroid || Platform.isIOS;

/// Reklamları başlatır. Önce Google'ın onay (UMP / GDPR) adımı çalışır:
/// AB/İngiltere'deki oyunculara AdMob'da hazırlanan gizlilik mesajı
/// gösterilir; Türkiye gibi onay gerekmeyen yerlerde hiçbir şey görünmez.
/// Reklam isteği yalnız onay alınabildiyse (canRequestAds) yapılır.
void reklamlariBaslat() {
  if (!_destekleniyor || _onayIstendi) return;
  _onayIstendi = true;
  ConsentInformation.instance.requestConsentInfoUpdate(
    ConsentRequestParameters(),
    () async {
      await ConsentForm.loadAndShowConsentFormIfRequired((_) {});
      await _izinVarsaBaslat();
    },
    (_) => unawaited(_izinVarsaBaslat()),
  );
}

Future<void> _izinVarsaBaslat() async {
  if (_baslatildi) return;
  try {
    if (!await ConsentInformation.instance.canRequestAds()) return;
    _baslatildi = true;
    await MobileAds.instance.initialize();
    _yukle();
    _odulluYukle();
    _afisBekleyenler
      ..forEach((f) => f())
      ..clear();
  } catch (_) {}
}

/// Afişler, reklam sistemi başlamadan oluşturulursa başlayınca yüklenir.
final List<void Function()> _afisBekleyenler = [];

/// AB'deki oyuncunun reklam onayını sonradan değiştirebilmesi gerekiyorsa
/// `true` (Ayarlar'da "Gizlilik seçenekleri" düğmesi gösterilir).
Future<bool> gizlilikSecenekleriGerekli() async {
  if (!_destekleniyor) return false;
  try {
    return await ConsentInformation.instance
            .getPrivacyOptionsRequirementStatus() ==
        PrivacyOptionsRequirementStatus.required;
  } catch (_) {
    return false;
  }
}

Future<void> gizlilikSecenekleriniGoster() async {
  if (!_destekleniyor) return;
  await ConsentForm.showPrivacyOptionsForm((_) {});
  await _izinVarsaBaslat();
}

void _yukle() {
  if (!_baslatildi || _yukleniyor || _hazirReklam != null) return;
  _yukleniyor = true;
  InterstitialAd.load(
    adUnitId: _gecisBirimi,
    request: const AdRequest(),
    adLoadCallback: InterstitialAdLoadCallback(
      onAdLoaded: (reklam) {
        _yukleniyor = false;
        _hazirReklam = reklam;
      },
      onAdFailedToLoad: (_) {
        _yukleniyor = false;
        // Ağ yoksa ya da reklam bulunamazsa bir süre sonra yeniden denenir.
        Timer(const Duration(seconds: 30), _yukle);
      },
    ),
  );
}

/// Hazır bir reklam varsa ve son gösterimden beri yeterli süre geçtiyse
/// geçiş reklamını gösterir; reklam kapanınca tamamlanır.
Future<void> gecisReklamiGoster() async {
  if (!_destekleniyor) return;
  if (!_baslatildi) reklamlariBaslat();
  final reklam = _hazirReklam;
  final son = _sonGosterim;
  if (reklam == null || _gosteriliyor) {
    _yukle();
    return;
  }
  if (son != null && DateTime.now().difference(son) < _enKisaAralik) return;
  _hazirReklam = null;
  _gosteriliyor = true;
  final bitti = Completer<void>();
  void kapat() {
    _gosteriliyor = false;
    _sonGosterim = DateTime.now();
    reklam.dispose();
    _yukle();
    if (!bitti.isCompleted) bitti.complete();
  }

  reklam.fullScreenContentCallback = FullScreenContentCallback(
    onAdDismissedFullScreenContent: (_) => kapat(),
    onAdFailedToShowFullScreenContent: (_, _) => kapat(),
  );
  try {
    await reklam.show();
  } catch (_) {
    kapat();
  }
  return bitti.future;
}

// ---------------------------------------------------------------------------
// Ödüllü reklam: oyuncu isteyerek izler, sonunda Atlas Jetonu kazanır.

const String _odulluBirim = _gercekReklam
    ? 'ca-app-pub-5399041518311094/4205075445'
    : 'ca-app-pub-3940256099942544/5224354917';

RewardedAd? _hazirOdullu;
bool _odulluYukleniyor = false;

bool get odulluReklamHazir => _hazirOdullu != null;

void _odulluYukle() {
  if (!_baslatildi || _odulluYukleniyor || _hazirOdullu != null) return;
  _odulluYukleniyor = true;
  RewardedAd.load(
    adUnitId: _odulluBirim,
    request: const AdRequest(),
    rewardedAdLoadCallback: RewardedAdLoadCallback(
      onAdLoaded: (reklam) {
        _odulluYukleniyor = false;
        _hazirOdullu = reklam;
      },
      onAdFailedToLoad: (_) {
        _odulluYukleniyor = false;
        Timer(const Duration(seconds: 30), _odulluYukle);
      },
    ),
  );
}

/// Ödüllü reklamı gösterir. Oyuncu reklamı sonuna kadar izlediyse `true`,
/// reklam hazır değilse `null`, yarıda kapattıysa `false` döner.
Future<bool?> odulluReklamGoster() async {
  if (!_destekleniyor) return null;
  if (!_baslatildi) reklamlariBaslat();
  final reklam = _hazirOdullu;
  if (reklam == null) {
    _odulluYukle();
    return null;
  }
  _hazirOdullu = null;
  var kazandi = false;
  final bitti = Completer<bool>();
  void kapat() {
    reklam.dispose();
    _odulluYukle();
    // Geçiş reklamı hemen ardından üst üste gelmesin.
    _sonGosterim = DateTime.now();
    if (!bitti.isCompleted) bitti.complete(kazandi);
  }

  reklam.fullScreenContentCallback = FullScreenContentCallback(
    onAdDismissedFullScreenContent: (_) => kapat(),
    onAdFailedToShowFullScreenContent: (_, _) => kapat(),
  );
  try {
    await reklam.show(onUserEarnedReward: (_, _) => kazandi = true);
  } catch (_) {
    kapat();
  }
  return bitti.future;
}

// ---------------------------------------------------------------------------
// Afiş (banner) reklamı: salonun altında sabit şerit.

const String _afisBirimi = _gercekReklam
    ? 'ca-app-pub-5399041518311094/6652109535'
    : 'ca-app-pub-3940256099942544/6300978111';

/// Standart AdMob afişi. [boyut] verilmezse 320×50; masada geniş ekranlarda
/// 468×60 ya da 728×90 kullanılır. Afiş yerinde sabit durur (kaydırma,
/// döndürme, üstüne çizim AdMob kurallarına aykırıdır).
class ReklamAfisi extends StatefulWidget {
  const ReklamAfisi({super.key, this.boyut});

  final Size? boyut;

  @override
  State<ReklamAfisi> createState() => _ReklamAfisiState();
}

class _ReklamAfisiState extends State<ReklamAfisi> {
  BannerAd? _afis;
  bool _yuklendi = false;

  @override
  void initState() {
    super.initState();
    if (!_destekleniyor) return;
    if (_baslatildi) {
      _olustur();
    } else {
      reklamlariBaslat();
      _afisBekleyenler.add(_olustur);
    }
  }

  void _olustur() {
    if (!mounted || _afis != null) return;
    final b = widget.boyut;
    _afis = BannerAd(
      adUnitId: _afisBirimi,
      size: b == null
          ? AdSize.banner
          : AdSize(width: b.width.round(), height: b.height.round()),
      request: const AdRequest(),
      listener: BannerAdListener(
        onAdLoaded: (_) {
          if (mounted) setState(() => _yuklendi = true);
        },
        onAdFailedToLoad: (reklam, _) {
          reklam.dispose();
          _afis = null;
        },
      ),
    )..load();
  }

  @override
  void dispose() {
    _afisBekleyenler.remove(_olustur);
    _afis?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final afis = _afis;
    if (afis == null || !_yuklendi) return const SizedBox.shrink();
    return SizedBox(
      width: afis.size.width.toDouble(),
      height: afis.size.height.toDouble(),
      child: AdWidget(ad: afis),
    );
  }
}
