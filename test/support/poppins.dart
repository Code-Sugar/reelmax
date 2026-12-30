import 'dart:io';

import 'package:flutter/services.dart';

Future<void> loadPoppins() async {
  final loader = FontLoader('Poppins');
  for (final style in ['Regular', 'Medium', 'Bold']) {
    loader.addFont(rootBundle.load('assets/fonts/Poppins-$style.ttf'));
  }
  await loader.load();

  // flutter_tester substitutes Ahem for Android's system Roboto.
  final fonts = File(Platform.resolvedExecutable).parent.parent.parent;
  final roboto = FontLoader('Roboto');
  for (final weight in ['medium', 'bold']) {
    final file = File('${fonts.path}/material_fonts/roboto-$weight.ttf');
    if (file.existsSync()) {
      roboto.addFont(Future.value(file.readAsBytesSync().buffer.asByteData()));
    }
  }
  await roboto.load();
}
