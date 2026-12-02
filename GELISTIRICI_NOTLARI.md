# Atlas Masası — geliştirici notları

Flutter (Dart) ile yazılmış KPSS coğrafya/tarih okey oyunu. Paket adı:
`com.kpssoyun.kpss_tarih_cografya_oyunu`.

## Kurulum

1. Flutter SDK (3.44 veya üstü) ve Android Studio / Android SDK kur.
2. Bu klasörde: `flutter pub get`
3. Çalıştırma: `flutter run` (Android telefon/emülatör).

## Depoda OLMAYAN dosyalar (güvenlik için)

- `android/upload-keystore.jks` ve `android/key.properties` — Play Store
  imza anahtarı. **Bunlar olmadan Play'e güncelleme yüklenemez.** Ayrıca
  (USB bellek vb. ile) elden aktarılmalı ve `android/` klasörüne konmalı.
- `android/local.properties` — Flutter ilk derlemede kendisi oluşturur.
- `sunucu/.dev.vars` — sunucunun gizli anahtarı yalnızca Cloudflare'de durur.

## Klasörler

- `lib/main.dart` — oyunun neredeyse tamamı (masa, lobi, çevrimiçi istemci).
- `lib/ayarlar.dart` — ses, tema, profil, jeton kaydı.
- `lib/ders_sorulari.dart` — soru havuzları.
- `lib/ag_baglanti*.dart` — çevrimiçi bağlantı; operatör DNS sorunu olursa
  şifreli DNS (DoH) ve bilinen IP yedeğiyle bağlanır.
- `lib/reklam*.dart` — AdMob: geçiş (el/maç sonu, en az 40 sn arayla),
  ödüllü (+500 jeton) ve salon altı afiş. Gerçek reklam birimleri yalnızca
  release derlemesinde kullanılır; geliştirirken Google deneme reklamları çıkar.
- `assets/` — harita verisi, resimler, sesler.
- `sunucu/` — çevrimiçi oyun sunucusu (Cloudflare Workers + Durable Objects),
  canlı adres: https://atlas-masasi.mmese1106.workers.dev (ayrıntı: sunucu/README.md).

## Yayın

- Play Console: "Atlas Masası", kanal "Kapalı test - Alpha".
- Son yüklenen sürüm: 1.1.3 (sürüm kodu 52). Sıradaki: `pubspec.yaml` içinde
  `version: 1.1.4+53`.
- AAB üretmek: `flutter build appbundle --release`
- Reklam eklendiği için Play Console'da "Reklam içerir" ve Veri güvenliği
  (reklam kimliği) beyanları güncellenmeli.
