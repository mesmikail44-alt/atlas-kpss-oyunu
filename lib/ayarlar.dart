part of 'main.dart';

// Ses, titreşim ve tema tercihleri; ses efektleri, ayarlar penceresi,
// uygulama logosu ve açılış ekranı.

final ValueNotifier<bool> sesAcik = ValueNotifier<bool>(true);
final ValueNotifier<bool> titresimAcik = ValueNotifier<bool>(true);
final ValueNotifier<ThemeMode> temaModu = ValueNotifier<ThemeMode>(
  ThemeMode.dark,
);

void _oyunAyarlariniOku(SharedPreferences kayit) {
  sesAcik.value = kayit.getBool('ayar_ses') ?? true;
  titresimAcik.value = kayit.getBool('ayar_titresim') ?? true;
  temaModu.value = switch (kayit.getString('ayar_tema')) {
    'acik' => ThemeMode.light,
    'sistem' => ThemeMode.system,
    _ => ThemeMode.dark,
  };
}

Future<void> sesiAyarla(bool acik) async {
  sesAcik.value = acik;
  final kayit = await SharedPreferences.getInstance();
  await kayit.setBool('ayar_ses', acik);
}

Future<void> titresimiAyarla(bool acik) async {
  titresimAcik.value = acik;
  final kayit = await SharedPreferences.getInstance();
  await kayit.setBool('ayar_titresim', acik);
}

Future<void> temayiAyarla(ThemeMode mod) async {
  temaModu.value = mod;
  final kayit = await SharedPreferences.getInstance();
  await kayit.setString('ayar_tema', switch (mod) {
    ThemeMode.light => 'acik',
    ThemeMode.system => 'sistem',
    ThemeMode.dark => 'koyu',
  });
}

/// Oyundaki kısa ses efektleri. Dosyalar assets/sounds altında üretilmiş
/// WAV'lardır; ayarlardan ses kapatılınca hiçbiri çalmaz.
enum Ses {
  tas,
  dokunma,
  dogru,
  yanlis,
  sira,
  tik,
  sure,
  elac,
  zafer,
  yenilgi,
  acilis,
}

class SesEfektleri {
  static final Map<Ses, AudioPlayer> _calarlar = {};
  static bool _baglamKuruldu = false;

  static Future<void> _baglamiKur() async {
    if (_baglamKuruldu) return;
    _baglamKuruldu = true;
    try {
      // Kısa efektler kullanıcının çaldığı müziği durdurmasın.
      await AudioPlayer.global.setAudioContext(
        AudioContextConfig(
          focus: AudioContextConfigFocus.mixWithOthers,
        ).build(),
      );
    } catch (_) {
      // Bazı platformlar ses bağlamını desteklemez; varsayılanla devam edilir.
    }
  }

  static void cal(Ses ses, {double duzey = 1}) {
    if (!sesAcik.value) return;
    unawaited(_cal(ses, duzey));
  }

  static Future<void> _cal(Ses ses, double duzey) async {
    try {
      await _baglamiKur();
      final calar = _calarlar.putIfAbsent(ses, AudioPlayer.new);
      await calar.stop();
      await calar.play(
        AssetSource('sounds/${ses.name}.wav'),
        volume: duzey,
        mode: PlayerMode.lowLatency,
      );
    } catch (_) {
      // Ses çalınamazsa oyun sessiz devam eder.
    }
  }
}

/// Titreşim ayarına uyan dokunsal geri bildirim.
void titret({bool guclu = false}) {
  if (!titresimAcik.value) return;
  unawaited(guclu ? HapticFeedback.vibrate() : HapticFeedback.lightImpact());
}

/// Lobi ve menülerin yarışma teması. Koyu tema gece moru, açık tema gündüz
/// mavisidir; ikisinde de yazılar beyaz, kartlar yarı saydam ve parlaktır.
/// Masa (keçe ve ahşap) iki temada da aynı kalır.
class Renkler {
  Renkler.of(BuildContext context)
    : koyu = Theme.of(context).brightness == Brightness.dark;

  final bool koyu;

  List<Color> get zeminGradyani => koyu
      ? const [Color(0xff2b0f63), Color(0xff4a1fa8), Color(0xff1b3fae)]
      : const [Color(0xff2f8cff), Color(0xff6a6cff), Color(0xffb565f5)];
  Color get zemin => koyu ? const Color(0xff2e1470) : const Color(0xff4b6fe6);
  Color get yuzey => const Color(0x2effffff);
  Color get kenar => const Color(0x55ffffff);
  Color get yazi => Colors.white;
  Color get ikincil => koyu ? const Color(0xffd5c9ff) : const Color(0xffeef0ff);
  Color get pasifDugme => const Color(0x33ffffff);
  Color get pasifDugmeYazi => Colors.white;
  Color get vurgu => const Color(0xffffc83d);
  Color get vurguYazi => const Color(0xff3a1d00);
}

/// Yarışma sahnesi zemini: renk geçişi, logonun ardında ışın patlaması,
/// parıltılar ve soluk soru işaretleri.
class YarismaZemini extends StatelessWidget {
  const YarismaZemini({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final r = Renkler.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: r.zeminGradyani,
        ),
      ),
      child: CustomPaint(
        painter: _YarismaZeminiCizici(koyu: r.koyu),
        child: child,
      ),
    );
  }
}

class _YarismaZeminiCizici extends CustomPainter {
  const _YarismaZeminiCizici({required this.koyu});

  final bool koyu;

  @override
  void paint(Canvas canvas, Size size) {
    // Sol üstteki logonun ardından yayılan ışınlar.
    final merkez = Offset(size.width * .08, size.height * .05);
    final yaricap = size.longestSide * 1.2;
    final isin = Paint()
      ..color = Colors.white.withValues(alpha: koyu ? .045 : .07);
    for (var i = 0; i < 18; i++) {
      final aci = i * pi / 9;
      final yol = Path()
        ..moveTo(merkez.dx, merkez.dy)
        ..lineTo(
          merkez.dx + cos(aci - .07) * yaricap,
          merkez.dy + sin(aci - .07) * yaricap,
        )
        ..lineTo(
          merkez.dx + cos(aci + .07) * yaricap,
          merkez.dy + sin(aci + .07) * yaricap,
        )
        ..close();
      canvas.drawPath(yol, isin);
    }
    canvas.drawCircle(
      merkez,
      size.shortestSide * .45,
      Paint()
        ..shader = ui.Gradient.radial(merkez, size.shortestSide * .45, [
          Colors.white.withValues(alpha: .16),
          Colors.white.withValues(alpha: 0),
        ]),
    );

    // Sabit tohumla dağıtılmış parıltılar ve soru işaretleri.
    final rastgele = Random(7);
    final parilti = Paint()..color = Colors.white;
    for (var i = 0; i < 46; i++) {
      final nokta = Offset(
        rastgele.nextDouble() * size.width,
        rastgele.nextDouble() * size.height,
      );
      final boy = .8 + rastgele.nextDouble() * 2.2;
      parilti.color = Colors.white.withValues(
        alpha: .15 + rastgele.nextDouble() * .35,
      );
      if (i % 6 == 0) {
        // Dört köşeli yıldız.
        final yildiz = Path()
          ..moveTo(nokta.dx, nokta.dy - boy * 3)
          ..quadraticBezierTo(nokta.dx, nokta.dy, nokta.dx + boy * 3, nokta.dy)
          ..quadraticBezierTo(nokta.dx, nokta.dy, nokta.dx, nokta.dy + boy * 3)
          ..quadraticBezierTo(nokta.dx, nokta.dy, nokta.dx - boy * 3, nokta.dy)
          ..quadraticBezierTo(nokta.dx, nokta.dy, nokta.dx, nokta.dy - boy * 3)
          ..close();
        canvas.drawPath(yildiz, parilti);
      } else {
        canvas.drawCircle(nokta, boy * .7, parilti);
      }
    }
    for (var i = 0; i < 7; i++) {
      final yazi = TextPainter(
        text: TextSpan(
          text: i.isEven ? '?' : '!',
          style: TextStyle(
            color: Colors.white.withValues(alpha: .06),
            fontSize: 40 + rastgele.nextDouble() * 50,
            fontWeight: FontWeight.w900,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      canvas.save();
      canvas.translate(
        rastgele.nextDouble() * size.width,
        rastgele.nextDouble() * size.height,
      );
      canvas.rotate(rastgele.nextDouble() * .8 - .4);
      yazi.paint(canvas, Offset.zero);
      canvas.restore();
      yazi.dispose();
    }
  }

  @override
  bool shouldRepaint(covariant _YarismaZeminiCizici eski) => eski.koyu != koyu;
}

/// Yarışma oyunlarındaki gibi alt kenarı koyu, üstü parlak "şeker" düğme.
class ParlakDugme extends StatelessWidget {
  const ParlakDugme({
    super.key,
    required this.renk,
    required this.simge,
    required this.yazi,
    required this.onTap,
    this.secili = true,
    this.yukseklik = 44,
  });

  final Color renk;
  final IconData simge;
  final String yazi;
  final VoidCallback? onTap;
  final bool secili;
  final double yukseklik;

  @override
  Widget build(BuildContext context) {
    final govde = secili ? renk : const Color(0x33ffffff);
    final alt = secili
        ? Color.lerp(renk, Colors.black, .35)!
        : const Color(0x22000000);
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        height: yukseklik,
        decoration: BoxDecoration(
          color: alt,
          borderRadius: BorderRadius.circular(yukseklik * .42),
          boxShadow: secili
              ? [BoxShadow(color: renk.withValues(alpha: .55), blurRadius: 14)]
              : null,
        ),
        padding: const EdgeInsets.only(bottom: 4),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(yukseklik * .42),
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Color.lerp(govde, Colors.white, secili ? .28 : .05)!,
                govde,
              ],
            ),
            border: Border.all(
              color: Colors.white.withValues(alpha: secili ? .7 : .3),
              width: 1.4,
            ),
          ),
          child: Stack(
            children: [
              // Üstteki parlama şeridi.
              Positioned(
                left: 12,
                right: 12,
                top: 3,
                height: yukseklik * .22,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: secili ? .32 : .12),
                    borderRadius: BorderRadius.circular(20),
                  ),
                ),
              ),
              Center(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(simge, color: Colors.white, size: yukseklik * .45),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        yazi,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: yukseklik * .33,
                          fontWeight: FontWeight.w900,
                          letterSpacing: .6,
                          shadows: const [
                            Shadow(
                              color: Color(0x66000000),
                              offset: Offset(0, 1.5),
                              blurRadius: 2,
                            ),
                          ],
                        ),
                      ),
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

/// Ses, titreşim ve tema seçeneklerinin bulunduğu pencere.
class AyarlarPenceresi extends StatelessWidget {
  const AyarlarPenceresi({super.key});

  static Future<void> ac(BuildContext context) {
    SesEfektleri.cal(Ses.dokunma);
    return showDialog<void>(
      context: context,
      builder: (_) => const AyarlarPenceresi(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final r = Renkler.of(context);
    Widget satir({
      required IconData simge,
      required String baslik,
      required String aciklama,
      required ValueNotifier<bool> deger,
      required ValueChanged<bool> degisti,
    }) => ValueListenableBuilder<bool>(
      valueListenable: deger,
      builder: (context, acik, _) => SwitchListTile(
        contentPadding: EdgeInsets.zero,
        dense: true,
        secondary: Icon(simge, color: acik ? r.vurgu : r.ikincil),
        title: Text(
          baslik,
          style: TextStyle(color: r.yazi, fontWeight: FontWeight.w800),
        ),
        subtitle: Text(aciklama, style: TextStyle(color: r.ikincil)),
        value: acik,
        activeThumbColor: r.vurguYazi,
        activeTrackColor: r.vurgu,
        onChanged: degisti,
      ),
    );
    return AlertDialog(
      backgroundColor: r.zemin,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
      title: Row(
        children: [
          Icon(Icons.settings_rounded, color: r.vurgu),
          const SizedBox(width: 10),
          Text(
            'Ayarlar',
            style: TextStyle(
              color: r.yazi,
              fontSize: 19,
              fontWeight: FontWeight.w900,
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              satir(
                simge: Icons.volume_up_rounded,
                baslik: 'Ses efektleri',
                aciklama: 'Taş, doğru-yanlış ve sıra sesleri',
                deger: sesAcik,
                degisti: (acik) {
                  unawaited(sesiAyarla(acik));
                  if (acik) SesEfektleri.cal(Ses.dokunma);
                },
              ),
              satir(
                simge: Icons.vibration_rounded,
                baslik: 'Titreşim',
                aciklama: 'Doğru, yanlış ve süre bitiminde titreşim',
                deger: titresimAcik,
                degisti: (acik) {
                  unawaited(titresimiAyarla(acik));
                  if (acik) titret();
                },
              ),
              const SizedBox(height: 10),
              Text(
                'Tema',
                style: TextStyle(color: r.yazi, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 8),
              ValueListenableBuilder<ThemeMode>(
                valueListenable: temaModu,
                builder: (context, mod, _) => SegmentedButton<ThemeMode>(
                  showSelectedIcon: false,
                  style: SegmentedButton.styleFrom(
                    backgroundColor: r.yuzey,
                    foregroundColor: r.yazi,
                    selectedBackgroundColor: r.vurgu,
                    selectedForegroundColor: r.vurguYazi,
                    side: BorderSide(color: r.kenar),
                  ),
                  segments: const [
                    ButtonSegment(
                      value: ThemeMode.dark,
                      icon: Icon(Icons.dark_mode_rounded),
                      label: Text('Koyu'),
                    ),
                    ButtonSegment(
                      value: ThemeMode.light,
                      icon: Icon(Icons.light_mode_rounded),
                      label: Text('Açık', en: 'Light'),
                    ),
                    ButtonSegment(
                      value: ThemeMode.system,
                      icon: Icon(Icons.brightness_auto_rounded),
                      label: Text('Sistem'),
                    ),
                  ],
                  selected: {mod},
                  onSelectionChanged: (secim) {
                    SesEfektleri.cal(Ses.dokunma);
                    unawaited(temayiAyarla(secim.first));
                  },
                ),
              ),
              const SizedBox(height: 14),
              Text(
                'Dil / Language',
                en: 'Language / Dil',
                style: TextStyle(color: r.yazi, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 8),
              ValueListenableBuilder<UygulamaDili>(
                valueListenable: uygulamaDili,
                builder: (context, dil, _) => SegmentedButton<UygulamaDili>(
                  showSelectedIcon: false,
                  style: SegmentedButton.styleFrom(
                    backgroundColor: r.yuzey,
                    foregroundColor: r.yazi,
                    selectedBackgroundColor: r.vurgu,
                    selectedForegroundColor: r.vurguYazi,
                    side: BorderSide(color: r.kenar),
                  ),
                  segments: const [
                    ButtonSegment(
                      value: UygulamaDili.tr,
                      label: Text('Türkçe', en: 'Türkçe'),
                    ),
                    ButtonSegment(
                      value: UygulamaDili.en,
                      label: Text('English', en: 'English'),
                    ),
                  ],
                  selected: {dil},
                  onSelectionChanged: (secim) {
                    SesEfektleri.cal(Ses.dokunma);
                    unawaited(diliAyarla(secim.first));
                  },
                ),
              ),
              // AB/İngiltere'deki oyuncular reklam onayını buradan değiştirir
              // (Google onay kuralı). Gerekmeyen yerlerde görünmez.
              FutureBuilder<bool>(
                future: gizlilikSecenekleriGerekli(),
                builder: (context, durum) => durum.data == true
                    ? Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: r.yazi,
                            side: BorderSide(color: r.kenar),
                          ),
                          icon: const Icon(Icons.privacy_tip_rounded),
                          label: const Text('Reklam gizlilik seçenekleri'),
                          onPressed: () =>
                              unawaited(gizlilikSecenekleriniGoster()),
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
            ],
          ),
        ),
      ),
      actions: [
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: r.vurgu,
            foregroundColor: r.vurguYazi,
          ),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('TAMAM'),
        ),
      ],
    );
  }
}

/// Lobi başlığındaki ayarlar düğmesi.
class _AyarlarDugmesi extends StatelessWidget {
  const _AyarlarDugmesi();

  @override
  Widget build(BuildContext context) {
    final r = Renkler.of(context);
    return Material(
      color: r.yuzey,
      shape: CircleBorder(side: BorderSide(color: r.kenar)),
      child: IconButton(
        tooltip: ceviri('Ayarlar'),
        onPressed: () => AyarlarPenceresi.ac(context),
        icon: Icon(Icons.settings_rounded, color: r.yazi),
      ),
    );
  }
}

/// Ders seçicinin sağındaki açılır konu menüsü. "Tüm konular" ya da dersin
/// tek bir konusu (Sık Sorulan Sorular dahil) seçilebilir.
class _KonuSecici extends StatelessWidget {
  const _KonuSecici({required this.ders});

  final Ders ders;

  @override
  Widget build(BuildContext context) {
    final r = Renkler.of(context);
    final konular = dersKonulari(ders);
    return ValueListenableBuilder<String?>(
      valueListenable: seciliKonu,
      builder: (context, secili, _) {
        final etiket = secili ?? 'Tüm konular';
        return PopupMenuButton<String>(
          tooltip: ceviri('Konu seç'),
          color: r.zemin,
          position: PopupMenuPosition.under,
          constraints: const BoxConstraints(minWidth: 230, maxHeight: 340),
          onOpened: () => SesEfektleri.cal(Ses.dokunma),
          onSelected: (deger) {
            SesEfektleri.cal(Ses.dokunma);
            unawaited(konuyuSec(deger.isEmpty ? null : deger));
          },
          itemBuilder: (context) => [
            for (final konu in ['', ...konular])
              PopupMenuItem<String>(
                value: konu,
                height: 38,
                child: Row(
                  children: [
                    Icon(
                      konu.isEmpty
                          ? Icons.select_all_rounded
                          : konu == sikSorulanKonu
                          ? Icons.star_rounded
                          : Icons.label_outline_rounded,
                      size: 18,
                      color: konu == sikSorulanKonu ? r.vurgu : ders.renk,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        konu.isEmpty ? 'Tüm konular' : konu,
                        style: TextStyle(
                          color: r.yazi,
                          fontWeight: (secili ?? '') == konu
                              ? FontWeight.w900
                              : FontWeight.w600,
                        ),
                      ),
                    ),
                    if ((secili ?? '') == konu)
                      Icon(Icons.check_rounded, size: 18, color: r.vurgu),
                  ],
                ),
              ),
          ],
          child: Container(
            height: 36,
            constraints: const BoxConstraints(maxWidth: 230),
            padding: const EdgeInsets.only(left: 10, right: 6),
            decoration: BoxDecoration(
              color: secili == null ? r.yuzey : ders.renk.withValues(alpha: .9),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: secili == null ? r.kenar : Colors.white70,
                width: secili == null ? 1.2 : 2,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  secili == sikSorulanKonu
                      ? Icons.star_rounded
                      : Icons.topic_rounded,
                  size: 16,
                  color: secili == null ? ders.renk : const Color(0xff1f1712),
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    etiket,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: secili == null ? r.yazi : const Color(0xff1f1712),
                      fontSize: 13,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
                Icon(
                  Icons.arrow_drop_down_rounded,
                  color: secili == null ? r.ikincil : const Color(0xff1f1712),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Atlas Masası logosu: önde fildişi bir okey taşı, üzerinde pusula yıldızı
/// ve okey renkleri; arkada eğik duran ikinci bir taş.
class AtlasLogo extends StatelessWidget {
  const AtlasLogo({
    super.key,
    this.boyut = 120,
    this.arkaTas = 1,
    this.onTas = 1,
    this.pusulaAcisi = 0,
  });

  final double boyut;

  /// 0..1 arası giriş oranları; açılış animasyonu bunları sürer.
  final double arkaTas;
  final double onTas;
  final double pusulaAcisi;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: boyut,
    child: CustomPaint(
      painter: _AtlasLogoCizici(
        arkaTas: arkaTas,
        onTas: onTas,
        pusulaAcisi: pusulaAcisi,
      ),
    ),
  );
}

class _AtlasLogoCizici extends CustomPainter {
  const _AtlasLogoCizici({
    required this.arkaTas,
    required this.onTas,
    required this.pusulaAcisi,
  });

  final double arkaTas;
  final double onTas;
  final double pusulaAcisi;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    final merkez = size.center(Offset.zero);
    final tasG = s * .56;
    final tasY = s * .74;

    void tas({
      required double aci,
      required Offset kayma,
      required double olcek,
      required List<Color> renkler,
      required Color kenar,
      required double opaklik,
    }) {
      if (opaklik <= 0) return;
      canvas.save();
      canvas.translate(merkez.dx + kayma.dx, merkez.dy + kayma.dy);
      canvas.rotate(aci);
      canvas.scale(olcek);
      final kutu = RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset.zero, width: tasG, height: tasY),
        Radius.circular(s * .085),
      );
      canvas.drawRRect(
        kutu.shift(Offset(0, s * .035)),
        Paint()
          ..color = Colors.black.withValues(alpha: .35 * opaklik)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, s * .04),
      );
      canvas.drawRRect(
        kutu,
        Paint()
          ..shader =
              ui.Gradient.linear(Offset(0, -tasY / 2), Offset(0, tasY / 2), [
                renkler[0].withValues(alpha: opaklik),
                renkler[1].withValues(alpha: opaklik),
              ]),
      );
      canvas.drawRRect(
        kutu.deflate(s * .012),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = s * .018
          ..color = kenar.withValues(alpha: opaklik),
      );
      canvas.restore();
    }

    // Arkadaki koyu turkuaz taş.
    final a = Curves.easeOutBack.transform(arkaTas.clamp(0.0, 1.0));
    tas(
      aci: .30 * a,
      kayma: Offset(s * .13 * a, -s * .02),
      olcek: .92,
      renkler: const [Color(0xff2a8f86), Color(0xff15524f)],
      kenar: const Color(0xff7fd6c8),
      opaklik: arkaTas.clamp(0.0, 1.0),
    );

    // Öndeki fildişi taş.
    final o = Curves.elasticOut.transform(onTas.clamp(0.0, 1.0));
    final onOpak = (onTas * 3).clamp(0.0, 1.0);
    tas(
      aci: -.13 * o,
      kayma: Offset(-s * .07 * o, s * .01),
      olcek: .35 + .65 * o,
      renkler: const [Color(0xfffffbf1), Color(0xffeedfc2)],
      kenar: const Color(0xffcfa660),
      opaklik: onOpak,
    );
    if (onOpak <= 0) return;

    canvas.save();
    canvas.translate(merkez.dx - s * .07 * o, merkez.dy + s * .01);
    canvas.rotate(-.13 * o);
    canvas.scale(.35 + .65 * o);

    // Pusula: turkuaz daire ve altın yıldız.
    final pMerkez = Offset(0, -tasY * .1);
    final r = s * .17;
    canvas.drawCircle(
      pMerkez,
      r,
      Paint()
        ..shader =
            ui.Gradient.radial(pMerkez.translate(-r * .3, -r * .3), r * 1.4, [
              const Color(0xff2fa79b).withValues(alpha: onOpak),
              const Color(0xff0f4f55).withValues(alpha: onOpak),
            ]),
    );
    canvas.drawCircle(
      pMerkez,
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = s * .014
        ..color = const Color(0xffcfa660).withValues(alpha: onOpak),
    );
    canvas.save();
    canvas.translate(pMerkez.dx, pMerkez.dy);
    canvas.rotate(pusulaAcisi * 2 * pi);
    final yildiz = Path();
    for (var i = 0; i < 16; i++) {
      final aci = -pi / 2 + i * pi / 8;
      final uzunluk = i.isEven ? (i % 4 == 0 ? r * .86 : r * .52) : r * .16;
      final nokta = Offset(cos(aci) * uzunluk, sin(aci) * uzunluk);
      if (i == 0) {
        yildiz.moveTo(nokta.dx, nokta.dy);
      } else {
        yildiz.lineTo(nokta.dx, nokta.dy);
      }
    }
    yildiz.close();
    canvas.drawPath(
      yildiz,
      Paint()
        ..shader = ui.Gradient.linear(Offset(0, -r), Offset(0, r), [
          const Color(0xffffe6a3).withValues(alpha: onOpak),
          const Color(0xffe0a43a).withValues(alpha: onOpak),
        ]),
    );
    // Kuzey ucu kırmızı.
    final kuzey = Path()
      ..moveTo(0, -r * .86)
      ..lineTo(r * .16 * cos(-pi / 2 + pi / 8), r * .16 * sin(-pi / 2 + pi / 8))
      ..lineTo(0, 0)
      ..lineTo(
        -r * .16 * cos(-pi / 2 + pi / 8),
        r * .16 * sin(-pi / 2 + pi / 8),
      )
      ..close();
    canvas.drawPath(
      kuzey,
      Paint()..color = const Color(0xffe34b4b).withValues(alpha: onOpak),
    );
    canvas.drawCircle(
      Offset.zero,
      r * .09,
      Paint()..color = const Color(0xfffffbf1).withValues(alpha: onOpak),
    );
    canvas.restore();

    // Okey renkleri: kırmızı, turkuaz, altın, siyah noktalar.
    const okeyRenkleri = [
      Color(0xffd84343),
      Color(0xff1f8f86),
      Color(0xffe0a43a),
      Color(0xff2c211a),
    ];
    for (var i = 0; i < 4; i++) {
      canvas.drawCircle(
        Offset((i - 1.5) * s * .085, tasY * .3),
        s * .03,
        Paint()..color = okeyRenkleri[i].withValues(alpha: onOpak),
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _AtlasLogoCizici eski) =>
      eski.arkaTas != arkaTas ||
      eski.onTas != onTas ||
      eski.pusulaAcisi != pusulaAcisi;
}

/// Açılış ekranı: logo taşları yerine oturur, pusula döner, başlık parlar.
/// Bu sırada harita, kayıtlı ayarlar ve çevrimiçi bağlantı hazırlanır.
class AcilisEkrani extends StatefulWidget {
  const AcilisEkrani({super.key});

  @override
  State<AcilisEkrani> createState() => _AcilisEkraniState();
}

class _AcilisEkraniState extends State<AcilisEkrani>
    with SingleTickerProviderStateMixin {
  late final AnimationController _animasyon = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2600),
  )..forward();
  String _durum = 'Masa kuruluyor';
  double _hazirlik = 0;

  @override
  void initState() {
    super.initState();
    SesEfektleri.cal(Ses.acilis, duzey: .7);
    unawaited(_hazirla());
  }

  Future<void> _adim(
    String durum,
    double oran,
    Future<void> Function() gorev,
  ) async {
    if (mounted) setState(() => _durum = durum);
    try {
      await gorev();
    } catch (_) {
      // Bir hazırlık adımı başarısız olsa da oyun açılır.
    }
    if (mounted) setState(() => _hazirlik = oran);
  }

  Future<void> _hazirla() async {
    final enAz = Future<void>.delayed(const Duration(milliseconds: 2900));
    await _adim('Türkiye haritası çiziliyor', .45, TurkiyeHaritasi.yukle);
    await _adim('Çevrimiçi salona bağlanılıyor', 1, () async {
      try {
        await OnlineMasaServisi.baslat().timeout(const Duration(seconds: 8));
        firebaseHazir = OnlineMasaServisi.oturumAcik;
      } catch (error) {
        firebaseBaslatmaSorunu = error.toString();
      }
    });
    await enAz;
    if (!mounted) return;
    unawaited(
      Navigator.of(context).pushReplacement(
        PageRouteBuilder<void>(
          transitionDuration: const Duration(milliseconds: 520),
          pageBuilder: (_, _, _) => const OkeyOyunuKabugu(),
          transitionsBuilder: (_, animasyon, _, cocuk) =>
              FadeTransition(opacity: animasyon, child: cocuk),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _animasyon.dispose();
    super.dispose();
  }

  double _aralik(double t, double bas, double son) =>
      ((t - bas) / (son - bas)).clamp(0.0, 1.0);

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: const Color(0xff2b0f63),
    body: AnimatedBuilder(
      animation: _animasyon,
      builder: (context, _) {
        final t = _animasyon.value;
        final baslik = Curves.easeOutCubic.transform(_aralik(t, .38, .66));
        final alt = Curves.easeOut.transform(_aralik(t, .55, .8));
        final parilti = _aralik(t, .6, 1);
        return YarismaZemini(
          child: LayoutBuilder(
            builder: (context, sinirlar) {
              final logo = min(sinirlar.maxHeight * .42, 190.0);
              return Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AtlasLogo(
                      boyut: logo,
                      arkaTas: _aralik(t, 0, .3),
                      onTas: _aralik(t, .08, .62),
                      pusulaAcisi: Curves.easeInOutCubic.transform(
                        _aralik(t, .25, .85),
                      ),
                    ),
                    SizedBox(height: logo * .08),
                    Opacity(
                      opacity: baslik,
                      child: Transform.translate(
                        offset: Offset(0, 18 * (1 - baslik)),
                        child: ShaderMask(
                          blendMode: BlendMode.srcIn,
                          shaderCallback: (alan) => LinearGradient(
                            begin: Alignment.centerLeft,
                            end: Alignment.centerRight,
                            colors: const [
                              Color(0xffe0a43a),
                              Color(0xfffff3cf),
                              Color(0xffe0a43a),
                            ],
                            stops: [
                              (parilti - .25).clamp(0.0, 1.0),
                              parilti,
                              (parilti + .25).clamp(0.0, 1.0),
                            ],
                          ).createShader(alan),
                          child: Text(
                            'ATLAS MASASI',
                            style: TextStyle(
                              fontSize: min(logo * .27, 44),
                              fontWeight: FontWeight.w900,
                              letterSpacing: 4,
                            ),
                          ),
                        ),
                      ),
                    ),
                    Opacity(
                      opacity: alt,
                      child: Text(
                        'KPSS Bilgi Okeyi',
                        style: TextStyle(
                          color: const Color(0xffeee8ff),
                          fontSize: min(logo * .1, 16),
                          letterSpacing: 2.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    SizedBox(height: logo * .14),
                    Opacity(
                      opacity: alt,
                      child: SizedBox(
                        width: 180,
                        child: Column(
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(3),
                              child: TweenAnimationBuilder<double>(
                                tween: Tween(end: max(_hazirlik, t * .6)),
                                duration: const Duration(milliseconds: 300),
                                builder: (context, deger, _) =>
                                    LinearProgressIndicator(
                                      value: deger,
                                      minHeight: 3,
                                      backgroundColor: const Color(0x33ffffff),
                                      color: const Color(0xffe0a43a),
                                    ),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              '$_durum…',
                              style: const TextStyle(
                                color: Color(0xffd5c9ff),
                                fontSize: 11,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        );
      },
    ),
  );
}

/// Uygulama simgesi üretimi için logoyu verilen tuvale tam hâliyle çizer.
void atlasLogoCiz(Canvas canvas, Size boyut) => const _AtlasLogoCizici(
  arkaTas: 1,
  onTas: 1,
  pusulaAcisi: 0,
).paint(canvas, boyut);

/// Masa ekranlarının teması. Keçe, ahşap ve taşlar bu açık temaya göre
/// tasarlandığı için uygulama koyu temadayken de masa bununla açılır.
final ThemeData masaTemasi = ThemeData(
  useMaterial3: true,
  colorScheme: ColorScheme.fromSeed(
    seedColor: const Color(0xff123d4c),
    primary: const Color(0xff123d4c),
    secondary: const Color(0xffffc857),
  ),
);

Widget masaTemasiyla(Widget ekran) => Theme(data: masaTemasi, child: ekran);

/// Oyuncunun Atlas Jetonu bakiyesi. Cihazda saklanır; masada diğer
/// oyuncular da bu bakiyeyi görür.
final ValueNotifier<int> atlasJetonu = ValueNotifier<int>(1250);

void _jetonuOku(SharedPreferences kayit) {
  atlasJetonu.value = kayit.getInt('atlas_jetonu') ?? 1250;
  atlasJetonu.addListener(() {
    unawaited(kayit.setInt('atlas_jetonu', atlasJetonu.value));
  });
}
