import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter/widgets.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

/// AdMob geçiş reklamı birimi (Atlas Masası, "el sonu"). Yalnız yayın
/// (release) derlemesinde gerçek birim kullanılır; geliştirme sırasında
/// Google'ın deneme birimi gösterilir ki kendi tıklamalarımız hesaba geçersiz
/// trafik olarak yazılmasın. Uygulama kimliği AndroidManifest.xml içindedir.
const String _gecisBirimi = kReleaseMode
    ? 'ca-app-pub-5399041518311094/8371938201'
    : 'ca-app-pub-3940256099942544/1033173712';

/// İki geçiş reklamı arasındaki en kısa süre. Daha sık gösterim AdMob
/// politikasına aykırı sayılıp hesabın kısıtlanmasına yol açabilir.
const Duration _enKisaAralik = Duration(seconds: 40);

InterstitialAd? _hazirReklam;
bool _yukleniyor = false;
bool _baslatildi = false;
bool _gosteriliyor = false;
DateTime? _sonGosterim;

bool get _destekleniyor => Platform.isAndroid || Platform.isIOS;

void reklamlariBaslat() {
  if (!_destekleniyor || _baslatildi) return;
  _baslatildi = true;
  unawaited(
    MobileAds.instance.initialize().then((_) {
      _yukle();
      _odulluYukle();
    }).catchError((_) {}),
  );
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

const String _odulluBirim = kReleaseMode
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

const String _afisBirimi = kReleaseMode
    ? 'ca-app-pub-5399041518311094/6652109535'
    : 'ca-app-pub-3940256099942544/6300978111';

class ReklamAfisi extends StatefulWidget {
  const ReklamAfisi({super.key});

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
    if (!_baslatildi) reklamlariBaslat();
    _afis = BannerAd(
      adUnitId: _afisBirimi,
      size: AdSize.banner,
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
