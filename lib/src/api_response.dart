import 'dart:convert';
import 'dart:typed_data';

import 'package:pointycastle/api.dart';
import 'package:pointycastle/block/aes.dart';
import 'package:pointycastle/stream/sic.dart';

/// Decodes the API envelope before status handling or catalog caching.
/// Plain JSON remains supported for local services and unencrypted endpoints.
Map<String, dynamic> decodeApiResponse(
  Uint8List bytes, {
  required String key,
  required String iv,
}) {
  final text = utf8.decode(bytes).trim();
  dynamic decoded;
  try {
    decoded = jsonDecode(text);
  } on FormatException {
    decoded = text;
  }
  if (decoded is String) {
    decoded = decryptApiJson(decoded, key, iv);
  }
  if (decoded is! Map<String, dynamic>) {
    throw const FormatException('Expected an API response envelope');
  }
  return decoded;
}

dynamic decryptApiJson(String ciphertext, String key, String iv) {
  final keyBytes = utf8.encode(key);
  final ivBytes = utf8.encode(iv);
  if (keyBytes.length != 16 || ivBytes.length != 16) {
    throw const FormatException(
      'Missing or invalid API response configuration',
    );
  }
  // Start a fresh counter for every response; CTR processes arbitrary lengths
  // directly, without applying or removing block padding.
  final cipher = SICStreamCipher(AESEngine())
    ..init(false, ParametersWithIV(KeyParameter(keyBytes), ivBytes));
  final encrypted = base64.decode(ciphertext.replaceAll(RegExp(r'\s'), ''));
  return jsonDecode(utf8.decode(cipher.process(encrypted)));
}
