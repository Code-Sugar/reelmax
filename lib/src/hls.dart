import 'dart:convert';
import 'dart:math' show min;

/// Portrait video is labelled by its shorter edge. Some masters only name the playlist.
String? hlsQuality(Uri uri, int pixels) {
  if (uri.scheme != 'https' && uri.scheme != 'http') return null;
  if (pixels <= 0) {
    var filename = uri.path;
    final playlist = uri.queryParameters['playlist'];
    if (playlist != null) {
      try {
        filename = utf8.decode(base64Url.decode(base64Url.normalize(playlist)));
      } on FormatException {
        filename = playlist;
      }
    }
    final match = RegExp(
      r'(?:^|/)(\d{3,4})p\.m3u8$',
      caseSensitive: false,
    ).firstMatch(filename);
    if (match == null) return null;
    pixels = int.parse(match[1]!);
  }
  return switch (pixels) {
    2160 => '4K',
    1440 => '2K',
    _ => '${pixels}p',
  };
}

int qualityPixels(String name) => switch (name) {
  'Auto' => 0,
  '2K' => 1440,
  '4K' => 2160,
  _ => int.parse(name.substring(0, name.length - 1)),
};

/// Read only variant URLs declared by the HLS master, never invent resolutions.
Map<String, Uri> hlsVariants(String manifest, Uri master) {
  final result = <String, Uri>{'Auto': master};
  var pixels = 0;
  bool variant = false;
  for (final raw in manifest.split('\n')) {
    final line = raw.trim();
    if (line.startsWith('#EXT-X-STREAM-INF:')) {
      variant = true;
      final size = RegExp(r'RESOLUTION=(\d+)x(\d+)').firstMatch(line);
      pixels = size == null ? 0 : min(int.parse(size[1]!), int.parse(size[2]!));
    } else if (line.isNotEmpty && !line.startsWith('#') && variant) {
      final uri = master.resolve(line);
      final quality = hlsQuality(uri, pixels);
      if (quality != null) result[quality] = uri;
      variant = false;
    }
  }
  return result;
}
