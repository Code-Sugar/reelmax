import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show AssetBundle;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'api_response.dart';

typedef Json = Map<String, dynamic>;
Json object(dynamic value) =>
    value is Map ? Map<String, dynamic>.from(value) : {};
List<Json> objects(dynamic value) => value is List
    ? value.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
    : value is Map
    ? objects(value['records'] ?? value['list'])
    : [];
int integer(dynamic value) => num.tryParse('$value')?.toInt() ?? 0;
String string(dynamic value) => value == null ? '' : '$value';

Json _decodeCatalog((Uint8List, String, String) input) =>
    decodeApiResponse(input.$1, key: input.$2, iv: input.$3);

class ApiException implements Exception {
  const ApiException(this.message, {this.code});
  final String message;
  final int? code;
  @override
  String toString() => englishApiMessage(message);
}

String englishApiMessage(String message) {
  if (!RegExp(r'[\u3400-\u9fff]').hasMatch(message)) return message;
  if (message.contains('余额不足') || message.contains('金币不足')) {
    return 'Insufficient balance';
  }
  if (message.contains('密码')) {
    return 'Unable to sign in. Check your email and password.';
  }
  if (message.contains('验证码')) {
    return 'The verification code is invalid or expired. Please try again.';
  }
  if (message.contains('超时')) {
    return 'Connection timed out. Please check your connection and try again.';
  }
  if (message.contains('登录') && message.contains('过期')) {
    return 'Your session has expired. Please sign in again.';
  }
  return 'The request could not be completed. Please try again.';
}

abstract interface class SessionStorage {
  Future<String?> read(String key);
  Future<void> write(String key, String? value);
}

class SecureSessionStorage implements SessionStorage {
  final _storage = const FlutterSecureStorage();
  @override
  Future<String?> read(String key) => _storage.read(key: key);
  @override
  Future<void> write(String key, String? value) => value == null
      ? _storage.delete(key: key)
      : _storage.write(key: key, value: value);
}

class SkitApi {
  // The service requires this value on every platform, including Android.
  static const device = 'apple';
  static const _playPath = 'skit/media/play';
  static const _redirects = {301, 302, 303, 307, 308};

  SkitApi({
    http.Client? client,
    SessionStorage? storage,
    String? baseUrl,
    String? packageName,
    this.channelId = const String.fromEnvironment('API_CHANNEL_ID'),
    this.responseKey = const String.fromEnvironment('API_RESPONSE_KEY'),
    this.responseIv = const String.fromEnvironment('API_RESPONSE_IV'),
    this.debugAssets,
  }) : client = client ?? http.Client(),
       storage = storage ?? SecureSessionStorage(),
       base = Uri.parse(
         '${(baseUrl ?? const String.fromEnvironment('API_BASE_URL', defaultValue: 'https://api.cinerapro.com/skit-planet/')).replaceAll(RegExp(r'/+$'), '')}/',
       ),
       packageName =
           packageName ??
           const String.fromEnvironment(
             'API_PACKAGE_NAME',
             defaultValue: 'com.cinera',
           );
  final http.Client client;
  final SessionStorage storage;
  final Uri base;
  final String packageName;
  final String channelId;
  final String responseKey;
  final String responseIv;
  final AssetBundle? debugAssets;

  late final Future<Json>? _debugConfig =
      kDebugMode &&
          !kIsWeb &&
          debugAssets != null &&
          defaultTargetPlatform == TargetPlatform.android &&
          responseKey.isEmpty &&
          responseIv.isEmpty
      ? _readDebugConfig(debugAssets!)
      : null;

  Future<Json> _readDebugConfig(AssetBundle assets) async {
    try {
      return object(jsonDecode(await assets.loadString('reelmax-debug.json')));
    } on FlutterError {
      // Test bundles and unconfigured builds can still use plain JSON.
      return const {};
    }
  }

  String? token;
  int _tokenVersion = 0;
  String deviceId = '';
  String language = 'en';
  VoidCallback? onUnauthorized;
  final _cache = <String, ({DateTime at, dynamic value})>{};
  final _pending = <String, Future<dynamic>>{};
  final _publicCache = <String, ({DateTime at, dynamic value})>{};
  final _publicPending = <String, Future<dynamic>>{};
  int _publicRevision = 0;
  final _catalogClock = Stopwatch()..start();
  void traceCatalog(String message) {
    if (kDebugMode) {
      debugPrint(
        '[ReelMax catalog +${_catalogClock.elapsedMilliseconds}ms] $message',
      );
    }
  }

  int catalogRevision = 0;
  bool _publicCatalog(String path) => const {
    'skit/show',
    'skit/init',
  }.contains(path.replaceFirst(RegExp(r'^/+'), ''));

  String catalogIdentity(String path, [Json query = const {}]) =>
      _cacheKey(path, query);

  String _cacheKey(String path, Json query) {
    final keys = query.keys.toList()..sort();
    if (_publicCatalog(path)) {
      // These endpoints use fixed content headers and contain no account data.
      return jsonEncode([
        'public',
        _publicRevision,
        path,
        {for (final key in keys) key: query[key]},
      ]);
    }
    return jsonEncode([
      token,
      language,
      catalogRevision,
      path,
      {for (final key in keys) key: query[key]},
    ]);
  }

  /// Returns preloaded catalog data without scheduling another frame.
  dynamic peekCachedGet(String path, [Json query = const {}]) {
    final cache = _publicCatalog(path) ? _publicCache : _cache;
    final hit = cache[_cacheKey(path, query)];
    if (hit == null ||
        DateTime.now().difference(hit.at) >= const Duration(minutes: 5)) {
      return null;
    }
    return hit.value;
  }

  /// Catalog data only. Payment, balances and playback authorization stay live.
  Future<dynamic> cachedGet(String path, [Json query = const {}]) {
    final cache = _publicCatalog(path) ? _publicCache : _cache;
    final pending = _publicCatalog(path) ? _publicPending : _pending;
    final key = _cacheKey(path, query);
    final cached = peekCachedGet(path, query);
    if (cached != null) {
      if (_publicCatalog(path)) traceCatalog('$path: memory cache hit');
      return Future.value(cached);
    }
    if (_publicCatalog(path) && pending.containsKey(key)) {
      traceCatalog('$path: joined request already in progress');
    }
    return pending.putIfAbsent(key, () async {
      try {
        if (_publicCatalog(path)) traceCatalog('$path: request started');
        final value = await get(path, query);
        if (cache.length >= 80) cache.remove(cache.keys.first);
        cache[key] = (at: DateTime.now(), value: value);
        if (_publicCatalog(path)) traceCatalog('$path: response cached');
        return value;
      } catch (error) {
        if (_publicCatalog(path)) {
          traceCatalog('$path: request failed ($error)');
        }
        rethrow;
      } finally {
        pending.remove(key);
      }
    });
  }

  void invalidateCatalog({bool includePublic = false}) {
    catalogRevision++;
    _cache.clear();
    _pending.clear();
    if (includePublic) {
      _publicRevision++;
      _publicCache.clear();
      _publicPending.clear();
    }
  }

  String get platform => kIsWeb
      ? 'web'
      : defaultTargetPlatform == TargetPlatform.iOS
      ? 'ios'
      : 'android';
  String get _sessionKey => 'session:${base.origin}:${base.path}:$packageName';
  String get _photoKey => '$_sessionKey:photo';
  String get _previewKey => '$_sessionKey:home-preview:$channelId';

  // Only a hint from the public feed. Never persist a playback URL or entitlement.
  Future<void> rememberPreview(int skit, int episode, String cover) {
    final uri = Uri.tryParse(cover);
    return storage.write(
      _previewKey,
      jsonEncode({
        'at': DateTime.now().millisecondsSinceEpoch,
        'skitId': skit,
        'dramaId': episode,
        if (uri != null &&
            uri.scheme == 'https' &&
            uri.host.isNotEmpty &&
            uri.userInfo.isEmpty &&
            !uri.hasQuery &&
            !uri.hasFragment)
          'cover': cover,
      }),
    );
  }

  late final Future<Json?> startupPreview = recentPreview();

  Future<Json?> recentPreview() async {
    final value = await storage.read(_previewKey);
    if (value == null) return null;
    final hint = object(jsonDecode(value));
    final age = DateTime.now().millisecondsSinceEpoch - integer(hint['at']);
    if (age < 0 ||
        age > const Duration(minutes: 30).inMilliseconds ||
        integer(hint['skitId']) <= 0 ||
        integer(hint['dramaId']) <= 0) {
      return null;
    }
    return hint;
  }

  Future<Uint8List?> readPhoto(int id, String url) async {
    if (token == null) return null;
    final saved = await storage.read(_photoKey);
    if (saved == null) return null;
    final photo = object(jsonDecode(saved));
    if (photo['id'] != id || photo['url'] != url) return null;
    final png = photo['png'];
    return png is String && png.isNotEmpty ? base64Decode(png) : null;
  }

  Future<void> savePhoto(int id, String url, Uint8List png) => storage.write(
    _photoKey,
    jsonEncode({'id': id, 'url': url, 'png': base64Encode(png)}),
  );

  Future<Json?> readProfile() async {
    if (token == null) return null;
    final saved = await storage.read('$_sessionKey:profile');
    if (saved == null) return null;
    try {
      final value = object(jsonDecode(saved));
      return value['session'] == token ? object(value['info']) : null;
    } on FormatException {
      return null;
    }
  }

  Future<void> saveProfile(Json info, String expectedToken) async {
    if (token != expectedToken) return;
    // Store only display fields, never passwords or third-party credentials.
    final display = <String, dynamic>{
      for (final key in [
        'id',
        'nickname',
        'email',
        'bindEmail',
        'accountId',
        'type',
        'balance',
        'memberDate',
        'profile',
        'member',
      ])
        if (info.containsKey(key)) key: info[key],
    };
    await storage.write(
      '$_sessionKey:profile',
      jsonEncode({'session': expectedToken, 'info': display}),
    );
  }

  Future<void> restore() async {
    final version = _tokenVersion;
    final saved = await Future.wait([
      storage.read(_sessionKey),
      storage.read('reelmax-install-id'),
    ]);
    if (version == _tokenVersion) token = saved.first;
    deviceId = saved.last ?? '';
    if (deviceId.isEmpty) {
      final random = Random.secure();
      deviceId = List.generate(
        16,
        (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
      ).join();
      await storage.write('reelmax-install-id', deviceId);
    }
  }

  Future<void> setToken(String? value) async {
    _tokenVersion++;
    final changed = token != value;
    if (changed) invalidateCatalog();
    token = value;
    await storage.write(_sessionKey, value);
    if (value == null) await storage.write('$_sessionKey:profile', null);
    if (changed || value == null) await storage.write(_photoKey, null);
  }

  static String _playbackSessionId() {
    final random = Random.secure();
    final bytes = List.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }

  // Share only concurrent lookups. Purchases and account changes need a live list.
  final _episodeRequests = <String, Future<List<Json>>>{};

  Future<List<Json>> episodeList(int skitId, int userId) {
    const path = 'skit/dramaList';
    final query = {'id': skitId, 'userId': userId};
    final key = catalogIdentity(path, query);
    return _episodeRequests.putIfAbsent(key, () async {
      try {
        return objects(await get(path, query));
      } finally {
        _episodeRequests.remove(key);
      }
    });
  }

  Future<Uri> playbackUri(
    int skitId,
    int dramaId, {
    Future<void>? cancelled,
  }) async {
    final result = await request(
      'GET',
      _playPath,
      query: {'skitId': skitId, 'dramaId': dramaId},
      cancelled: cancelled,
    );
    final data = object(result);
    final url = result is String
        ? result
        : string(data['url'] ?? data['playUrl'] ?? data['playUrlPath']);
    final parsed = Uri.tryParse(url.trim());
    if (parsed != null && url.trim().isNotEmpty) {
      final uri = base.resolveUri(parsed);
      if (uri.host.isNotEmpty &&
          uri.userInfo.isEmpty &&
          (uri.scheme == 'https' ||
              (uri.scheme == 'http' && base.scheme == 'http'))) {
        return uri;
      }
    }
    throw const ApiException('The video URL is invalid. Please try again.');
  }

  Future<void> removeLibraryItem(
    int skitId,
    int userId, {
    required bool liked,
  }) async {
    if (token == null || token!.trim().isEmpty) {
      throw const ApiException('Please sign in again.', code: 401);
    }
    if (skitId <= 0) throw const ApiException('Invalid series.');
    final session = _tokenVersion;
    // A single library row can represent both series and episode reactions.
    final detail = object(
      await get('skit/detail', {
        'id': skitId,
        'userId': userId,
        if (channelId.isNotEmpty) 'channelId': channelId,
      }),
    );
    const failure = ApiException('Couldn’t remove this series. Try again.');
    if (detail['id'] != null && integer(detail['id']) != skitId) throw failure;
    final flag = liked ? 'isLiked' : 'isCollected';
    bool active(Json row) => row[flag] == true || integer(row[flag]) == 1;
    final episodes = <int>{
      for (final row in objects(detail['dramas']))
        if (active(row) &&
            integer(row['skitId']) == skitId &&
            integer(row['id']) > 0)
          integer(row['id']),
    };
    Future<void> cancel(String path, Json body) async {
      if (session != _tokenVersion) {
        throw const ApiException('Account changed. Please try again.');
      }
      if (await post(path, body) == false) throw failure;
    }

    if (active(detail) || episodes.isEmpty) {
      await cancel('skit/batchCancelCollectLike', {
        'targetType': 1,
        'actionType': liked ? 2 : 1,
        'ids': [skitId],
      });
    }
    for (final id in episodes) {
      await cancel(liked ? 'skit/likeDrama' : 'skit/collectDrama', {
        'dramaId': id,
        'status': 0,
      });
    }
  }

  Future<void> submitRating(int skitId, int stars) async {
    if (token == null || token!.trim().isEmpty) {
      throw const ApiException(
        'Please sign in to rate this series.',
        code: 401,
      );
    }
    if (skitId <= 0 || stars < 1 || stars > 5) {
      throw const ApiException('Invalid series or star rating.');
    }
    final result = await post('skit/v2/score', {
      'itemType': 2, // Ordinary short drama from skit/detail.
      'itemKey': '$skitId',
      'score': stars,
      'language': language,
      if (channelId.trim().isNotEmpty) 'channelId': channelId.trim(),
    });
    if (result == false) {
      throw const ApiException('Couldn’t submit your rating. Try again.');
    }
    invalidateCatalog();
  }

  Future<dynamic> get(String path, [Json query = const {}]) =>
      request('GET', path, query: query);
  Future<dynamic> post(String path, [Json body = const {}]) async {
    final result = await request('POST', path, body: body);
    if (const {
      'skit/like',
      'skit/collect',
      'skit/likeDrama',
      'skit/collectDrama',
      'skit/buyDrama',
      'skit/batchCancelCollectLike',
    }.contains(path.replaceFirst(RegExp(r'^/+'), ''))) {
      invalidateCatalog();
    }
    return result;
  }

  Future<dynamic> request(
    String method,
    String path, {
    Json query = const {},
    Json? body,
    Future<void>? cancelled,
  }) async {
    final endpoint = path.replaceFirst(RegExp(r'^/+'), '');
    final uri = base
        .resolve(endpoint)
        .replace(
          queryParameters: query.isEmpty
              ? null
              : query.map((k, v) => MapEntry(k, '$v')),
        );
    final requestToken = _publicCatalog(path) ? null : token;
    final playback = endpoint == _playPath;
    final detail = endpoint == 'skit/detail' || endpoint == 'skit/v2/guessLike';
    final request = http.AbortableRequest(method, uri, abortTrigger: cancelled)
      ..followRedirects = !playback
      ..headers.addAll({
        'X-Package-Name': packageName,
        'language': detail ? language : 'en',
        'device': device,
        if (playback || detail) ...{
          if (channelId.isNotEmpty) 'channelId': channelId,
          if (deviceId.isNotEmpty) 'deviceUuid': deviceId,
        },
        if (playback)
          'X-Playback-Session-Id': _playbackSessionId()
        else ...{
          'Accept': 'application/json',
          'Content-Type': 'application/json',
          'timeZone': const String.fromEnvironment(
            'API_TIME_ZONE',
            defaultValue: 'Asia/Shanghai',
          ),
        },
        if (requestToken != null) 'Authorization': requestToken,
      });
    if (body != null) request.body = jsonEncode(body);
    try {
      final response = await client
          .send(request)
          .then<http.Response>((streamed) {
            if (playback && _redirects.contains(streamed.statusCode)) {
              // Location is complete at headers. Drain independently for connection reuse.
              streamed.stream.drain<void>().ignore();
              return http.Response(
                '',
                streamed.statusCode,
                headers: streamed.headers,
              );
            }
            return http.Response.fromStream(streamed);
          })
          // Init currently takes about 35 seconds on the live service.
          // Keep other requests responsive without cancelling this catalog early.
          .timeout(switch (endpoint) {
            'skit/init' => const Duration(seconds: 60),
            _playPath => const Duration(seconds: 10),
            _ => const Duration(seconds: 25),
          });
      // Only the API gets session headers. Media3 fetches the CDN URL itself.
      if (playback && _redirects.contains(response.statusCode)) {
        final location = response.headers['location']?.trim();
        if (location == null || location.isEmpty) {
          throw const ApiException(
            'The video is currently unavailable. Please try again.',
          );
        }
        return uri.resolve(location).toString();
      }
      Json result;
      try {
        final bytes = response.bodyBytes;
        final local = _debugConfig == null ? null : await _debugConfig;
        // Avoid isolate JIT warm-up during a debug launch.
        result =
            !kIsWeb &&
                !kDebugMode &&
                _publicCatalog(path) &&
                bytes.length >= 16384
            ? await compute(_decodeCatalog, (bytes, responseKey, responseIv))
            : decodeApiResponse(
                bytes,
                key: local?['API_RESPONSE_KEY'] ?? responseKey,
                iv: local?['API_RESPONSE_IV'] ?? responseIv,
              );
      } catch (_) {
        if (response.statusCode != 401 &&
            !(playback && response.statusCode == 403)) {
          throw const ApiException(
            'Unable to decode the server response. Please try again.',
          );
        }
        // An access denial can arrive without an API response body.
        result = const {};
      }
      final code = result['code'] == null
          ? response.statusCode
          : integer(result['code']);
      if ((response.statusCode == 401 || code == 401 || code == -401) &&
          path != 'user/register' &&
          path != 'user/resetEmailPassword') {
        if (token == requestToken && requestToken != null) {
          final clearing = setToken(null);
          onUnauthorized?.call();
          await clearing;
        }
        throw const ApiException(
          'Your session has expired. Please sign in again.',
          code: 401,
        );
      }
      if (playback && (response.statusCode == 403 || code == 403)) {
        throw const ApiException('Playback access denied.', code: 403);
      }
      if (response.statusCode < 200 ||
          response.statusCode >= 300 ||
          (code != 0 && code != 200)) {
        throw ApiException(
          string(result['message'] ?? result['msg']).isEmpty
              ? 'The request could not be completed. Please try again.'
              : englishApiMessage(string(result['message'] ?? result['msg'])),
          code: code,
        );
      }
      return result['data'];
    } on TimeoutException {
      if (playback) rethrow;
      throw const ApiException(
        'Connection timed out. Please check your connection and try again.',
      );
    } on http.ClientException {
      throw const ApiException(
        'Unable to connect to the server. Please check your connection.',
      );
    }
  }

  void dispose() => client.close();
}
