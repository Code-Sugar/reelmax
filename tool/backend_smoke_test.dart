import 'package:flutter_test/flutter_test.dart';
import 'package:reelmax/src/account_state.dart';
import 'package:reelmax/src/api.dart';

import '../test/api_test.dart' show MemorySessionStorage;

void main() {
  test('local Java backend works with SkitApi and AccountStore', () async {
    const port = int.fromEnvironment('BACKEND_PORT', defaultValue: 8080);
    final api = SkitApi(
      baseUrl: 'http://127.0.0.1:$port/skit-planet/',
      storage: MemorySessionStorage(),
    );
    final store = AccountStore(api: api);
    addTearDown(() {
      store.dispose();
      api.dispose();
    });
    await store.initialize();
    final home = object(await api.cachedGet('skit/show'));
    final first = objects(objects(home['tabs']).first['dramas']).first;
    final skitId = integer(first['skitId']);
    for (final field in ['cover', 'dramaSerie']) {
      final uri = Uri.parse(string(first[field]));
      expect(uri.origin, api.base.origin);
      final media = await api.client.get(uri, headers: {'Range': 'bytes=0-31'});
      expect(media.statusCode, 206);
      expect(
        media.headers['content-type'],
        field == 'cover' ? 'image/png' : 'video/mp4',
      );
    }
    final email = 'smoke-${api.deviceId}@example.test';
    expect(await store.checkEmailExists(email), isFalse);
    await store.loginEmail(email, api.deviceId, nickname: 'Smoke test');
    try {
      final episodes = objects(await api.get('skit/dramaList', {'id': skitId}));
      final locked = episodes.firstWhere((e) => integer(e['needPay']) == 1);
      final target = {'skitId': skitId, 'dramaId': locked['id']};
      final before = store.user!.balance;
      await api.post('skit/buyDrama', target);
      await store.refreshProfile();
      expect(store.user!.balance, before - integer(locked['coin']));
      final video = await api.client.get(
        await api.playbackUri(skitId, integer(locked['id'])),
        headers: {'Range': 'bytes=0-31'},
      );
      expect(video.statusCode, 206);
      expect(video.bodyBytes, hasLength(32));
      final share = object(await api.post('share/generate', target));
      final link = Uri.parse(string(share['url']));
      expect(link.origin, api.base.origin);
      expect((await api.client.get(link)).statusCode, 200);
    } finally {
      await api.post('user/deleteAccount');
    }
    expect(await store.checkEmailExists(email), isFalse);
  });
}
