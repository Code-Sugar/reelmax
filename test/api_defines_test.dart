import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import '../tool/api_defines.dart';

String encode(String value) => base64.encode(utf8.encode(value));

void main() {
  const key = 'example-key-1234';
  const iv = 'example-iv-12345';
  final pair = [encode('API_RESPONSE_KEY=$key'), encode('API_RESPONSE_IV=$iv')];
  String noFile() => fail('Explicit settings must not read the local file');

  test('mobile builds append only the two response fields', () {
    final existing = encode('OTHER=value==');
    final result = apiDefines(
      existing,
      () => jsonEncode({
        'API_RESPONSE_KEY': key,
        'API_RESPONSE_IV': iv,
        'UNRELATED': 'private',
      }),
    );
    expect(result.split(','), [existing, ...pair]);
  });

  test('explicit response settings and custom backends take priority', () {
    for (final existing in [
      pair.join(','),
      encode('API_BASE_URL=http://127.0.0.1'),
    ]) {
      expect(apiDefines(existing, noFile), existing);
    }
    expect(() => apiDefines(pair.first, noFile), throwsFormatException);
  });

  test('invalid or incomplete local settings fail before packaging', () {
    for (final config in [
      '{',
      '[]',
      '{}',
      '{"API_RESPONSE_KEY":"$key"}',
      '{"API_RESPONSE_KEY":"$key","API_RESPONSE_IV":"$iv!"}',
    ]) {
      expect(() => apiDefines('', () => config), throwsFormatException);
    }
  });
}
