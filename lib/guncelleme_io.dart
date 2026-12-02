import 'dart:io';

import 'package:in_app_update/in_app_update.dart';

bool _denetlendi = false;

/// Google Play'in uygulama içi güncelleme sistemiyle yeni sürümü denetler.
/// Varsa tam ekran (immediate) güncelleme açılır: oyuncu "Güncelle"ye basınca
/// indirilir, kurulur ve oyun yeniden açılır. Yalnız Play'den kurulmuş
/// uygulamada çalışır; elle kurulan APK'da ya da ağ yoksa sessizce geçilir.
Future<void> guncellemeyiDenetle() async {
  if (!Platform.isAndroid || _denetlendi) return;
  _denetlendi = true;
  try {
    final bilgi = await InAppUpdate.checkForUpdate();
    final varMi = bilgi.updateAvailability ==
            UpdateAvailability.updateAvailable ||
        bilgi.updateAvailability ==
            UpdateAvailability.developerTriggeredUpdateInProgress;
    if (!varMi) return;
    if (bilgi.immediateUpdateAllowed) {
      await InAppUpdate.performImmediateUpdate();
    } else if (bilgi.flexibleUpdateAllowed) {
      final sonuc = await InAppUpdate.startFlexibleUpdate();
      if (sonuc == AppUpdateResult.success) {
        await InAppUpdate.completeFlexibleUpdate();
      }
    }
  } catch (_) {
    // Play Store yok / uygulama Play'den kurulmamış / ağ hatası.
  }
}
