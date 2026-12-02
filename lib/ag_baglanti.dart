// Çevrimiçi sunucu bağlantısı. Android/masaüstünde (dart:io) operatör DNS'i
// sunucu adresini çözemezse ya da yanlış adrese yönlendirirse, adres şifreli
// DNS (DoH) ile çözülüp doğrudan bağlanılır. Web'de tarayıcı bağlantısı kullanılır.
export 'ag_baglanti_web.dart' if (dart.library.io) 'ag_baglanti_io.dart';
