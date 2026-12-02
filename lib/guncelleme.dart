// Play Store'da yeni sürüm varsa açılışta güncelleme ekranını gösterir.
// Web'de karşılığı yoktur.
export 'guncelleme_web.dart' if (dart.library.io) 'guncelleme_io.dart';
