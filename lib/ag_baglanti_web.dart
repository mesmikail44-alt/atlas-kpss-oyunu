import 'package:http/http.dart' as http;
import 'package:web_socket_channel/web_socket_channel.dart';

final http.Client agIstemcisi = http.Client();

WebSocketChannel agSoketiAc(Uri adres) => WebSocketChannel.connect(adres);
