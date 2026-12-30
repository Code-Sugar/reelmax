import 'dart:convert';
import 'dart:io';

const _fields = ['API_RESPONSE_KEY', 'API_RESPONSE_IV'];

// Flutter passes each NAME=value as a separate Base64 string.
String apiDefines(String existing, String Function() readConfig) {
  final explicit = <String, String>{};
  for (final entry in existing.split(',')) {
    if (entry.isEmpty) continue;
    final pair = utf8.decode(base64.decode(entry));
    final split = pair.indexOf('=');
    if (split > 0) {
      explicit[pair.substring(0, split)] = pair.substring(split + 1);
    }
  }

  final supplied = _fields.any(explicit.containsKey);
  if (!supplied && explicit.containsKey('API_BASE_URL')) return existing;
  final config = supplied ? explicit : jsonDecode(readConfig());
  if (config is! Map) throw const FormatException();
  final defines = [if (existing.isNotEmpty) existing];
  for (final field in _fields) {
    final value = config[field];
    if (value is! String || utf8.encode(value).length != 16) {
      throw const FormatException();
    }
    if (!supplied) defines.add(base64.encode(utf8.encode('$field=$value')));
  }
  return defines.join(',');
}

void main() {
  try {
    stdout.write(
      apiDefines(
        Platform.environment['DART_DEFINES'] ?? '',
        () => File.fromUri(
          Platform.script.resolve('../.env.reelmax.json'),
        ).readAsStringSync(),
      ),
    );
  } on FileSystemException {
    stderr.writeln(
      'Cannot read .env.reelmax.json. Provide the file or both API response defines.',
    );
    exitCode = 1;
  } on FormatException {
    stderr.writeln(
      'Invalid .env.reelmax.json or Dart defines. API_RESPONSE_KEY and API_RESPONSE_IV must both be 16 UTF-8 bytes.',
    );
    exitCode = 1;
  }
}
