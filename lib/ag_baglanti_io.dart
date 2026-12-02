import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// Şifreli DNS ile bulunmuş adresler; bir kez gerekirse sonraki bağlantılar
/// doğrudan bunları dener.
final Map<String, List<String>> _dohAdresleri = {};

final HttpClient _anaIstemci = HttpClient()
  ..connectionTimeout = const Duration(seconds: 10)
  ..connectionFactory = _baglantiAc;

final http.Client agIstemcisi = IOClient(_anaIstemci);

WebSocketChannel agSoketiAc(Uri adres) => IOWebSocketChannel.connect(
  adres,
  customClient: _anaIstemci,
  connectTimeout: const Duration(seconds: 15),
);

Future<ConnectionTask<Socket>> _baglantiAc(
  Uri uri,
  String? proxyHost,
  int? proxyPort,
) async {
  final guvenli = uri.scheme == 'https' || uri.scheme == 'wss';
  final port = uri.hasPort ? uri.port : (guvenli ? 443 : 80);
  return ConnectionTask.fromSocket(_soketAc(uri.host, port, guvenli), () {});
}

Future<Socket> _soketAc(String host, int port, bool guvenli) async {
  final onceki = _dohAdresleri[host];
  if (onceki != null && onceki.isNotEmpty) {
    try {
      return await _ipIleAc(onceki, host, port, guvenli);
    } catch (_) {
      _dohAdresleri.remove(host);
    }
  }
  try {
    return guvenli
        ? await SecureSocket.connect(
            host,
            port,
            timeout: const Duration(seconds: 8),
          )
        : await Socket.connect(host, port, timeout: const Duration(seconds: 8));
  } catch (_) {
    // Operatör DNS'i adı çözemedi ya da engel sayfasına yönlendirdi.
    final adresler = await _dohIleCoz(host);
    if (adresler.isEmpty) rethrow;
    final soket = await _ipIleAc(adresler, host, port, guvenli);
    _dohAdresleri[host] = adresler;
    return soket;
  }
}

/// IP'ye doğrudan bağlanır; TLS el sıkışmasında sunucu adı (SNI) ve sertifika
/// doğrulaması asıl alan adıyla yapılır.
Future<Socket> _ipIleAc(
  List<String> adresler,
  String host,
  int port,
  bool guvenli,
) async {
  Object? sonHata;
  for (final ip in adresler) {
    try {
      final ham = await Socket.connect(
        InternetAddress(ip),
        port,
        timeout: const Duration(seconds: 6),
      );
      if (!guvenli) return ham;
      return await SecureSocket.secure(
        ham,
        host: host,
      ).timeout(const Duration(seconds: 8));
    } catch (hata) {
      sonHata = hata;
    }
  }
  throw sonHata ?? SocketException('Sunucuya bağlanılamadı: $host');
}

const List<String> _dohSunuculari = [
  'https://1.1.1.1/dns-query',
  'https://8.8.8.8/resolve',
  'https://1.0.0.1/dns-query',
  'https://8.8.4.4/resolve',
];

/// DNS sunucuları konuma göre farklı Cloudflare adresi verebiliyor; bazı
/// ağlar bu adreslerin bir kısmını reddediyor. Bu yüzden bütün cevaplar
/// birleştirilir, sona da bu sunucunun bilinen çalışan adresleri eklenir.
const Map<String, List<String>> _bilinenAdresler = {
  'atlas-masasi.mmese1106.workers.dev': ['104.21.29.9', '172.67.171.59'],
};

Future<List<String>> _dohIleCoz(String host) async {
  final istemci = HttpClient()..connectionTimeout = const Duration(seconds: 5);
  try {
    final cevaplar = await Future.wait([
      for (final sunucu in _dohSunuculari) _tekDohSorgusu(istemci, sunucu, host),
    ]);
    final adresler = <String>{
      for (final liste in cevaplar) ...liste,
      ...?_bilinenAdresler[host],
    };
    return adresler.toList();
  } finally {
    istemci.close();
  }
}

Future<List<String>> _tekDohSorgusu(
  HttpClient istemci,
  String sunucu,
  String host,
) async {
  try {
    final istek = await istemci
        .getUrl(Uri.parse('$sunucu?name=$host&type=A'))
        .timeout(const Duration(seconds: 5));
    istek.headers.set(HttpHeaders.acceptHeader, 'application/dns-json');
    final cevap = await istek.close().timeout(const Duration(seconds: 5));
    if (cevap.statusCode != 200) {
      await cevap.drain<void>();
      return const [];
    }
    final govde = await cevap
        .transform(utf8.decoder)
        .join()
        .timeout(const Duration(seconds: 5));
    final veri = jsonDecode(govde);
    final yanitlar = veri is Map ? veri['Answer'] : null;
    if (yanitlar is! List) return const [];
    return [
      for (final y in yanitlar)
        if (y is Map && y['type'] == 1 && y['data'] is String)
          y['data'] as String,
    ];
  } catch (_) {
    return const [];
  }
}
