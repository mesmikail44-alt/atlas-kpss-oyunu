import 'package:flutter/widgets.dart';

void reklamlariBaslat() {}

Future<void> gecisReklamiGoster() async {}

bool get odulluReklamHazir => false;

Future<bool?> odulluReklamGoster() async => null;

Future<bool> gizlilikSecenekleriGerekli() async => false;

Future<void> gizlilikSecenekleriniGoster() async {}

class ReklamAfisi extends StatelessWidget {
  const ReklamAfisi({super.key, this.boyut});

  final Size? boyut;

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
