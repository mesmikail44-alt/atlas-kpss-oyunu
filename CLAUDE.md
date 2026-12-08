# CLAUDE.md — Atlas Masası (KPSS coğrafya/tarih okey oyunu)

Bu dosya, projeyi devralan Claude oturumu için yazıldı. Önce bunu, sonra
`GELISTIRICI_NOTLARI.md` ve `sunucu/README.md` dosyalarını oku.

## Kullanıcıyla çalışma kuralları

- **Kullanıcıya her zaman Türkçe yaz.** Kullanıcılar İngilizce bilmiyor.
- **Play Console'a yükleme kullanıcının açık onayı olmadan yapılmaz.** APK/AAB
  üretilir, teslim edilir; yükleme ve sürüm kodu kararı kullanıcınındır.
- Şifre girilmez, hesap açılmaz; girişleri kullanıcı kendisi yapar.
- Gizli değerler (imza şifreleri, sunucunun `GIZLI` anahtarı) dosyalara,
  commit'lere ya da sohbete yazılmaz.
- Kod tanımlayıcıları Türkçedir (`oyuncular`, `masayaGir`, `gecisReklamiGoster`…);
  yeni kodda da bu düzeni koru.

## Proje özeti

- Flutter (Dart) Android oyunu, yatay ekran. Paket: `com.kpssoyun.kpss_tarih_cografya_oyunu`,
  uygulama adı "Atlas Masası".
- Okey mantığı: oyuncular soru cevaplayarak taş toplar; 10 doğru taşla
  **ELİNİ AÇ** yapılır. Bilgisayara karşı (yerel) ve çevrimiçi (4 kişilik oda) modları var.
- Dersler: Coğrafya, Tarih, Vatandaşlık, Güncel, Karma (`lib/ders_sorulari.dart`), YDS Kelime (`lib/yds_sorulari.dart`).
- Arayüz dili Türkçe/İngilizce (`lib/dil.dart`).

## Dosya haritası

| Dosya | İçerik |
|---|---|
| `lib/main.dart` (~14 bin satır) | Neredeyse her şey: lobi (`OkeyLobiEkrani`), yerel masa (`_SohbetTarziMasa`, `OkeyMasasiEkrani`), çevrimiçi masa (`_OnlineMasaTahtasi`), çevrimiçi istemci (`OnlineMasaServisi`), sonuç ekranları, harita çizimi. `part` olarak `ayarlar.dart` ve `ders_sorulari.dart`'ı içerir. |
| `lib/ayarlar.dart` | Ses/titreşim/tema ayarları, `SesEfektleri`, `Renkler`, profil, `atlasJetonu` (jeton bakiyesi, shared_preferences'ta saklanır). |
| `lib/ders_sorulari.dart` | Soru havuzları. |
| `lib/ag_baglanti*.dart` | Çevrimiçi HTTP/WebSocket istemcisi (koşullu import: io / web). |
| `lib/reklam*.dart` | AdMob reklamları (koşullu import: io / web; web'de reklam yok). |
| `assets/` | `data/turkiye_iller.json` (81 il), `data/turkiye_fiziki.*` (fiziki harita), resimler, sesler. |
| `sunucu/` | Çevrimiçi sunucu: Cloudflare Workers + Durable Objects (`sunucu/README.md`). |

## Çevrimiçi sunucu

- Canlı adres: `https://atlas-masasi.mmese1106.workers.dev` (istemcide
  `OnlineMasaServisi._sunucu`; `--dart-define=ATLAS_SUNUCU=...` ile değişir).
- Cloudflare hesabı mmese1106@gmail.com'a ait. Yayınlamak için o hesapla
  `wrangler login` gerekir. `GIZLI` anahtarı yalnız Cloudflare'de durur.
- Misafir oturumu `/oturum`; oda/salon değişiklikleri WebSocket ile anlık gelir.
- Firebase'den Cloudflare'e taşındı; Firebase artık kullanılmıyor.

## Yapılan değişiklikler (sondan başa)

**2026-12-08 — 1.1.7 (sürüm kodu 56): İngilizce arayüz + YDS Kelime dersi** (telefonda henüz denenmedi)
- `lib/dil.dart`: kendi `Text` sınıfımız Flutter'ınkinin yerine geçer (`main.dart` material'ı
  `hide Text` ile alır, gerçeği `flutter_metin.Text`). Kodda metinler Türkçe yazılmaya devam eder;
  dil İngilizce ise çizilirken `ceviri()` ile `_ingilizce` sözlüğünden ya da `_kaliplar`
  listesinden ({} metin, {#} sayı) karşılığı bulunur. Bulunmazsa Türkçe kalır (KPSS soruları
  bilerek Türkçe). Aynı kelimenin farklı anlamı için `Text('Açık', en: 'Light')`.
  `TextField` ipuçları, `tooltip` ve `CustomPainter` yazıları `ceviri()` ile sarıldı.
  **Yeni arayüz metni eklerken İngilizcesini `dil.dart`'a eklemeyi unutma.**
- Dil ayarı: Ayarlar → "Dil / Language" (`ayar_dil`). İlk açılışta telefon dili Türkçe değilse İngilizce.
  `DilKapsami` (InheritedNotifier) dil değişince bütün yazıları yeniden çizer.
- `lib/yds_sorulari.dart`: `Ders.yds` ("YDS Kelime"), 500 kelime (fiil 130, sıfat 120, isim 120, bağlaç/zarf 60, phrasal 70), 5 konu (Fiiller, Sıfatlar,
  İsimler, Bağlaçlar ve Zarflar, Phrasal Verbs). Çift sıradaki kelime İngilizce→Türkçe, tek
  sıradaki Türkçe→İngilizce sorulur. Karma'ya katılmaz; haritada vurgu yapmaz.
  `kartIdIleBul` YDS havuzunda da arar. Eski sürümdeki oyuncu YDS odasına girerse kartları bulamaz.
- Bu oturumda Flutter SDK indirilemedi; `flutter analyze` çalıştırılamadı. İlk derlemede kontrol et.

**2026-12-02 — 1.1.6 (sürüm kodu 55): masa çerçevesine gerçek afiş, sık geçiş reklamı, AB onayı**
- Üst raydaki ayrı reklam kutusu (`_MasaReklamYuvasi`) kaldırıldı. Masanın üst rayı dışa
  (ekranın tepesine) doğru kalınlaştırıldı ve gerçek AdMob afişi rayın içine sabit oturuyor.
  Rayın ölçüsü tek yerde: `masaUstRayi(Size)` (main.dart, `MasaDuzeni`'nin üstünde). Bütün
  çerçeve/keçe çizicileri (`_OkeySalonCizici`, `_MasaIsikCizici`, `_MasaCerceveReklamCizici`,
  `_KeceKesici`) bu değeri kullanır, sabit `.035/.118` yazılmamalı.
- Afiş boyu ekrana göre: `MasaDuzeni.afisBoyutu` → <760 dp genişlikte yok, normalde 320×50,
  ≥1050 dp 468×60, ≥1200×600 dp 728×90. `ReklamAfisi(boyut: ...)`.
- Yan raylardaki kayan yazı artık "ATLAS MASASI • KPSS" (süs). **Gerçek reklam kaydırılamaz,
  döndürülemez (dikey yan şeride konamaz), üstüne efekt çizilemez — AdMob politikası.**
  Kullanıcı "kayan reklam" istedi; bu yüzden yapılmadı.
- Geçiş reklamı aralığı 40 sn → 30 sn; bilgisayarla masaya otururken de gösteriliyor
  (giriş/çıkış, el sonu, maç sonu = doğal duraklar). Oyun sırasında, soru arasında gösterme.
- Google UMP onayı (AB/İngiltere GDPR): `reklamlariBaslat()` önce onay bilgisini günceller,
  gerekirse formu gösterir, reklamları yalnız `canRequestAds()` ise başlatır. Ayarlar'da
  gerekiyorsa "Reklam gizlilik seçenekleri" düğmesi çıkar. Formun metni AdMob panelinde
  "Gizlilik ve mesajlaşma → GDPR" altında oluşturulmalı (yoksa AB'de reklam çıkmaz).
- Telefonda release denemesi: `--dart-define=DENEME_REKLAM=true` ile Google deneme
  birimleri kullanılır (kendi gerçek reklamımıza gösterim/tıklama düşmesin).
- AdMob hesabı (mesmikail44) panelde "Hesabınız onaylanmadı — program politikalarını
  kabul edin" diyor; bu kabul edilip onaylanmadan gerçek reklam gelmez.

**2026-12-02 — 1.1.5 (sürüm kodu 54): açılışta çökme düzeltmesi + otomatik güncelleme**
- 1.1.4 Play'den güncellenince açılır açılmaz kapanıyordu. Telefonun logcat'i:
  `Unable to get provider androidx.startup.InitializationProvider` →
  `Failed to create an instance of androidx.work.impl.WorkDatabase`. AdMob (play-services-ads 25.5)
  WorkManager 2.7 + Room 2.2.5 getiriyor; Room `WorkDatabase_Impl`'i yansımayla oluşturuyor,
  R8 (AGP 9, tam mod) bu sınıfın boş kurucusunu silmişti.
- Çözüm: `android/app/proguard-rules.pro` (Room/WorkManager/startup sınıflarını korur) ve
  `build.gradle.kts` release'de `proguardFiles(...)`. **Bu dosyayı silme / kuralları kaldırma.**
- Doğrulama: release APK `.deneme` paket adıyla telefona (Galaxy S24 Ultra) kuruldu; salon ve
  masa açıldı, çökme yok; sonra kaldırıldı. `mapping/usage.txt`'te WorkDatabase_Impl artık silinmiyor.
- Otomatik güncelleme: `lib/guncelleme*.dart` (`in_app_update` 5.0). `main()` içinde ilk kareden
  sonra `guncellemeyiDenetle()`; Play'de yeni sürüm varsa tam ekran (immediate) güncelleme açılır.
  Yalnız Play'den kurulmuş uygulamada çalışır. Bu özellik 1.1.5'ten SONRAKİ sürümlerde görülür.
- Ders: reklam/yerel kütüphane ekledikten sonra release derlemesini mutlaka gerçek telefonda aç.

**2026-12-02 — 1.1.4 (sürüm kodu 53) Play'de Üretim'e yüklendi ve incelemeye gönderildi**
- Sürüm adı "1.1.4 - Reklamlar ve masa yenilikleri", %100 kullanıma sunma, tüm ülkeler.
- Aynı gönderimde: Reklam beyanı, Reklam kimliği beyanı, Veri güvenliği güncellemesi ve
  (kullanıcı onayıyla) Açık test kanalının devam ettirilmesi.
- Eski etkin derlemelerdeki AD_ID izni uyarısı "bu sürümde yoksayıldı"; 53 numaralı derlemede
  `com.google.android.gms.permission.AD_ID` var.

**2026-12-02 — Masa çevresine reklam + Play Console reklam beyanları**
- Masa ekranında üst ray ortada kalınlaştırıldı (336×58 pano, `_MasaReklamYuvasi`) ve içine gerçek
  AdMob afişi (320×50, birim `Banner_Masa` …/6652109535) kondu; kayan "SPONSOR ALANI" yazısı
  iki yanında sürer. `_OrtakMasaSahnesi` içinde, hem yerel hem çevrimiçi masada.
  Reklam yüklenene kadar/yüklenemezse panoda "SPONSOR ALANI • REKLAM" yazısı görünür.
- Yer yalnız ekran genişliği ≥ 760 dp ise ayrılır (`MasaDuzeni.reklamVar`). O zaman soru
  şeridi aşağı iner (`soruUst` 34→62 compact), süre + üst rakip panonun soluna, üst rakibin
  ıstakası sağına geçer (FittedBox ile küçülür). Dar ekranda masa eski düzeninde kalır.
- Masa çerçevesindeki ince eğik "SPONSOR ALANI" şeritlerine (`_MasaCerceveReklamSeridi`)
  gerçek reklam konamaz (AdMob en az 320×50 düz dikdörtgen ister, küçültme/döndürme yasak);
  onlar süs olarak duruyor.
- Web önizlemede (900×420 ve 800×360) yerleşim kontrol edildi; telefonda gerçek reklamla denenmedi.
- Play Console (Uygulama içeriği) beyanları (1.1.4 ile birlikte incelemeye gönderildi):
  Reklamlar = "Evet, reklam içeriyor"; Reklam kimliği = Evet, amaç "Reklam veya pazarlama";
  Veri güvenliği'ne AdMob verileri eklendi (Yaklaşık konum, Uygulama işlemleri,
  Kilitlenme günlükleri, Teşhisler, Cihaz veya diğer kimlikler — toplanıyor ve paylaşılıyor,
  zorunlu, amaç: Analiz / Reklam veya pazarlama / Sahtekarlığı önleme).
- AdMob tarafında kalan: uygulama Play'de yayında olduğu için AdMob'da "Uygulama
  mağazasına bağla" yapılmalı; app-ads.txt için geliştirici web sitesi gerekir (yok).

**2026-12-02 — GitHub'a taşıma**
- Kod bu özel depoya yüklendi. İmza anahtarı (`android/upload-keystore.jks`,
  `android/key.properties`), `local.properties`, `sunucu/.dev.vars`,
  `google-services.json` bilerek depoda YOK (`.gitignore`'a eklendi).
- `android/app/build.gradle.kts`: `key.properties` yoksa release derlemesi
  debug anahtarıyla imzalanır (Play'e yüklenemez ama çalışır). `JAVA_HOME`
  tanımlı değilse javac fork ayarı atlanır.

**2026-11-20 — Reklamlar (AdMob, `google_mobile_ads` 9.2)**
- AdMob uygulama kimliği `AndroidManifest.xml` içinde.
- **Geçiş reklamı** (`gecisReklamiGoster`): yerel elde el bitince (~1,8 sn sonra),
  çevrimiçi maç bitince (~2,2 sn sonra), masadan salona dönünce. İki reklam arası
  en az 40 sn (`_enKisaAralik`); daha sık göstermek AdMob politikasına aykırı.
- **Ödüllü reklam** (`odulluReklamGoster`): salonda jeton kutusunun yanındaki yeşil
  "+500" düğmesi (`_ReklamIzleDugmesi`) ve jeton yetmeyince çıkan SnackBar'daki
  "REKLAM İZLE" eylemi. Ödül `reklamJetonOdulu = 500`.
- **Afiş reklamı** (`ReklamAfisi`): salon ekranının altında (`bottomNavigationBar`).
  Masa ekranına konmadı (oyun alanını kapatır, politika ihlali olur).
- Gerçek birim kimlikleri yalnız `kReleaseMode`'da kullanılır; debug/profile'da
  Google'ın deneme birimleri çıkar (kendi tıklamalarımız geçersiz trafik sayılmasın).
- Masa çerçevesindeki "SPONSOR ALANI • REKLAM" şeritleri (`_MasaCerceveReklamSeridi`)
  yalnız çizimdir; gerçek reklam konamaz.
- **Yapılmadı:** Play Console'da "Reklam içerir" beyanı ve Veri güvenliği formunda
  reklam kimliği beyanı. Bir sonraki yayından önce yapılmalı.

**2026-11-20 — Mobil veride çevrimiçi oyun açılmıyordu**
- Belirti: Wi-Fi'de çalışıyor, hücresel veride çevrimiçi bağlanmıyor; adres
  telefonun tarayıcısında açılıyor.
- Bulgu: DNS sunucuları workers.dev adresi için farklı Cloudflare IP'leri
  veriyor (188.114.96.x / 104.21.29.9, 172.67.171.59). 188.114.x bazı ağlarda reddediliyor.
- Çözüm (`lib/ag_baglanti_io.dart`): normal bağlantı başarısız olursa adres
  DoH ile (1.1.1.1, 8.8.8.8 …) çözülür, cevaplar + bilinen IP'ler birleştirilir,
  IP'ye doğrudan bağlanılır (TLS SNI ve sertifika asıl alan adıyla). Çalışan
  adres hatırlanır. Masaüstünde doğrulandı; **telefonda mobil veriyle henüz denenmedi.**
- Kalıcı çözüm önerisi: sunucuya kendi alan adını bağlamak (workers.dev yerine).

**2026-11-19 — Oyun içi düzenlemeler**
- "ELİNİ AÇ" düğmesi haritanın ortasında, büyük ve nabız gibi atan `_ElAcDugmesi`
  oldu (eski küçük düğme çevrimiçide başka katmanın altında kalıyordu).
- El açılınca 10 taş masaya serilir (`_MasayaAcilanEl`), sonra "Açık" kutusuna
  çekilir; çevrimiçi masaya da "Açık" kutusu eklendi.
- Çevrimiçi kazanma kartında tüm oyuncuların sırası, doğru sayısı ve puanı
  (`_PuanTablosu`). Yerel sonuç ekranı (`OkeySonucEkrani`) zaten gösteriyordu.
- Çevrimiçi kazanma kartı gerçek maçta henüz görsel olarak denenmedi.

**2026-11-04 — 1.1.3 (sürüm kodu 52) Play'e yüklendi**, Cloudflare sunucusuna geçiş,
yeni mor/altın tema.

**Daha önce:** gerçek 81 il haritası ve fiziki harita, ders/konu seçimi, profil,
ses efektleri, açık/koyu tema, kalıcı jeton bakiyesi.

## Derleme ve yayın

- `flutter pub get`, `flutter run`. Sürüm `pubspec.yaml`'da: şu an `1.1.7+56`;
  sıradaki yayın `1.1.8+57` olmalı (Play'de kullanılmış kodlar: 41, 44–46, 50–56).
- 2026-12-08: 1.1.7 (56) "1.1.7 - İngilizce ve YDS Kelime" Üretim'e yüklendi, %100, incelemeye
  gönderildi. Eski etkin derlemelerdeki AD_ID hatası yine "bu sürümde yoksayıldı" (56'da izin var).
  Derleme bu bilgisayarda: `outputs/atlas-kpss-oyunu-github` (anahtar `android/`'a kopyalandı),
  ANDROID_HOME=`f/work/build_android_sdk`, JAVA_HOME=`f/tools/jdk17`, Flutter `f/tools/flutter`.
- AAB: `flutter build appbundle --release` (gerçek imza anahtarı `android/`'da olmalı).
- Play Console: uygulama "Atlas Masası", yayın kanalı "Üretim" (1.1.4 ile).
- `flutter analyze lib` ~140 uyarı verir (eski, kullanılmayan kod); hata olmamalı.

## Açık işler

1. Mobil veri düzeltmesini telefonda hücresel veriyle dene.
2. Reklamları telefonda dene (debug'da deneme reklamları çıkmalı).
3. AdMob hesabının onayını tamamla (politikaları kabul + yeniden gönder) — kullanıcı onayı gerekir.
4. AdMob panelinde uygulamayı Play mağazasına bağla ("Uygulama mağazasına bağla").
5. AdMob "Gizlilik ve mesajlaşma"da GDPR mesajı oluştur.
6. Masa üst rayındaki afişi gerçek telefonda kontrol et (yerleşim, yanlış tıklama riski).
