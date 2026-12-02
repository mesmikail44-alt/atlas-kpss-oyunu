// Geçiş (tam ekran) reklamları. Android'de AdMob kullanılır; web'de reklam yok.
export 'reklam_web.dart' if (dart.library.io) 'reklam_io.dart';
