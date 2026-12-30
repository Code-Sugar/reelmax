import 'package:flutter/widgets.dart';
import 'api.dart';
import 'google_profile.dart';
import 'watch_history.dart';

enum OfferKind { subscription, coins }

enum CoinKind { purchase, bonus, spent }

enum EmailAccountStatus { unregistered, registered, needsPassword }

class StoreOffer {
  const StoreOffer(
    this.id,
    this.title,
    this.chineseTitle,
    this.cents,
    this.kind, {
    this.coins = 0,
    this.bonus = 0,
    this.days = 0,
  });
  final String id, title, chineseTitle;
  final int cents, coins, bonus, days;
  final OfferKind kind;
  String get price => '\$${(cents / 100).toStringAsFixed(2)}';
}

const subscriptionOffers = [
  StoreOffer(
    'monthly',
    'Monthly',
    '月度会员',
    999,
    OfferKind.subscription,
    days: 30,
  ),
  StoreOffer(
    'yearly',
    'Yearly',
    '年度会员',
    5999,
    OfferKind.subscription,
    days: 365,
  ),
];
const coinOffers = [
  StoreOffer(
    'coins-300',
    '300 Coins',
    '300 金币',
    299,
    OfferKind.coins,
    coins: 300,
  ),
  StoreOffer(
    'coins-1000',
    '1,000 Coins',
    '1,000 金币',
    999,
    OfferKind.coins,
    coins: 1000,
    bonus: 100,
  ),
  StoreOffer(
    'coins-2500',
    '2,500 Coins',
    '2,500 金币',
    2499,
    OfferKind.coins,
    coins: 2500,
    bonus: 500,
  ),
  StoreOffer(
    'coins-6000',
    '6,000 Coins',
    '6,000 金币',
    4999,
    OfferKind.coins,
    coins: 6000,
    bonus: 1500,
  ),
];

class DemoOrder {
  const DemoOrder({
    required this.id,
    required this.offer,
    required this.date,
    required this.method,
  });
  final String id, method;
  final StoreOffer offer;
  final DateTime date;
}

class CoinEntry {
  const CoinEntry(
    this.title,
    this.chineseTitle,
    this.amount,
    this.balance,
    this.kind,
    this.date,
  );
  final String title, chineseTitle;
  final int amount, balance;
  final CoinKind kind;
  final DateTime date;
}

class DemoAccount {
  DemoAccount({
    required this.name,
    required this.email,
    required this.provider,
  });
  final String name, email, provider;
  int id = 0;
  Json data = {};
  String get boundEmail => string(data['bindEmail']).trim();

  String? get photoUrl {
    final photo = string(data['profile']).trim();
    final uri = Uri.tryParse(photo);
    return uri != null && uri.scheme == 'https' && uri.host.isNotEmpty
        ? photo
        : null;
  }

  int balance = 0;
  StoreOffer? subscription;
  DateTime? expires;
  final orders = <DemoOrder>[];
  final coins = <CoinEntry>[];
}

/// Live accounts use SkitApi; the in-memory demo is explicitly selected by tests.
class AccountStore extends ChangeNotifier {
  bool _disposed = false;
  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    if (api != null) api!.onUnauthorized = null;
    super.dispose();
  }

  AccountStore({this.api}) {
    api?.onUnauthorized = () {
      user = null;
      notifyListeners();
    };
  }
  final SkitApi? api;
  late final WatchHistory watchHistory = WatchHistory(api!.storage);
  String? get historyScope => user != null && user!.id > 0
      ? 'user-${user!.id}'
      : signedIn
      ? null
      : 'guest';
  bool get live => api != null;
  bool restoring = false;
  Future<void>? _initializing;
  Future<void>? _preparingSession;

  /// Local credentials and display preferences are enough to load the catalog.
  /// A slow profile refresh must not hold up unrelated catalog requests.
  Future<void> prepareSession() => _preparingSession ??= _restoreSession();

  Future<void> _restoreSession() async {
    if (api == null) return;
    await api!.restore();
    chinese = false;
    api!.language = 'en';
    if (api!.token != null) {
      final saved = await api!.readProfile();
      if (saved != null && integer(saved['id']) > 0) user = _readUser(saved);
    }
    notifyListeners();
  }

  Future<void> initialize() => _initializing ??= _restore();
  Future<void> _restore() async {
    if (api == null) return;
    restoring = true;
    try {
      await prepareSession();
      await reloadProfile();
    } on Exception {
      // Local storage may be unavailable. Finish startup with the data we have.
    } finally {
      restoring = false;
      notifyListeners();
    }
  }

  DemoAccount _readUser(Json info) {
    final account = DemoAccount(
      name: string(info['nickname']),
      email: string(info['email'] ?? info['accountId']),
      provider: string(info['type']),
    );
    account.id = integer(info['id']);
    account.data = info;
    account.balance = integer(info['balance']);
    account.expires = DateTime.tryParse(string(info['memberDate']));
    return account;
  }

  Future<bool> checkEmailExists(String email) async =>
      await checkEmailStatus(email) != EmailAccountStatus.unregistered;

  Future<EmailAccountStatus> checkEmailStatus(String email) async {
    if (!live) {
      return hasAccount(email)
          ? EmailAccountStatus.registered
          : EmailAccountStatus.unregistered;
    }
    final check = object(
      await api!.get('user/checkEmailExists', {'email': email.trim()}),
    );
    final status = string(check['status']);
    if (status == '0') return EmailAccountStatus.unregistered;
    if (status != '1') {
      throw const ApiException('Unable to check this email. Please try again.');
    }
    if (string(check['isThirdParty']) == '1' &&
        string(check['isBindPassword']) == '0') {
      return EmailAccountStatus.needsPassword;
    }
    return EmailAccountStatus.registered;
  }

  Future<void> loginEmail(
    String email,
    String password, {
    String? nickname,
    String? code,
  }) => _login({
    'type': 'email',
    'accountId': email.trim(),
    'email': email.trim(),
    'password': password,
    if (nickname != null) 'nickname': nickname.trim(),
    if (code != null && code.isNotEmpty) 'code': code.trim(),
  });

  Future<void> loginGoogle(Json profile) =>
      _login({...profile, 'type': 'Google'});

  bool _isGoogle(Object? type) => string(type).trim().toLowerCase() == 'google';

  void _fillGoogleProfile(Json info, Json fallback) {
    if (!_isGoogle(fallback['type'])) return;
    for (final key in ['type', 'nickname', 'email', 'profile']) {
      if (string(info[key]).trim().isEmpty) info[key] = fallback[key];
    }
  }

  Future<void> _login(Json fields) async {
    final result = object(
      await api!.post('user/register', {
        ...fields,
        'device': SkitApi.device,
        'deviceInfo': '${api!.platform} / Reel Max',
      }),
    );
    final authorization = string(result['authorization']);
    final info = object(result['info']);
    if (authorization.isEmpty || integer(info['id']) == 0) {
      throw const ApiException(
        'The sign-in response is incomplete. Please try again.',
      );
    }
    _fillGoogleProfile(info, fields);
    await api!.setToken(authorization);
    user = _readUser(info);
    await api!.saveProfile(info, authorization);
    if (api!.token != authorization) return;
    notifyListeners();
  }

  Future<void> refreshProfile() async {
    if (api == null || api!.token == null) return;
    final token = api!.token;
    final value = object(await api!.get('user/info'));
    if (token != api!.token) return;
    final info = value.containsKey('info') ? object(value['info']) : value;
    if (integer(info['id']) == 0) {
      throw const ApiException(
        'Account details could not be loaded. Please try again.',
      );
    }
    final previous = user;
    if (previous != null && previous.id == integer(info['id'])) {
      _fillGoogleProfile(info, previous.data);
      if (previous.boundEmail.isNotEmpty && !info.containsKey('bindEmail')) {
        info['bindEmail'] = previous.boundEmail;
      }
    }
    user = _readUser(info);
    await api!.saveProfile(info, token!);
    if (api!.token != token) return;
    notifyListeners();
  }

  Future<void> reloadProfile() async {
    try {
      await refreshProfile();
    } on Exception {
      // Keep the cached profile offline. SkitApi clears an expired session.
    }
  }

  Future<void> sendCode(String email) =>
      api!.post('user/sendVerifyCode', {'email': email.trim()});

  Future<void> bindEmail(String email, String code) async {
    final token = api!.token;
    final id = user?.id;
    if (token == null) throw const ApiException('Please sign in again.');
    final address = email.trim();
    final result = await api!.post('user/bindEmail', {
      'email': address,
      'code': code.trim(),
    });
    if (result == false) throw const ApiException('Unable to link this email.');
    if (token != api!.token) return;
    await reloadProfile();
    final account = user;
    if (token != api!.token ||
        account == null ||
        (id != null && account.id != id)) {
      return;
    }
    // A successful bind can precede the updated profile, even on the next read.
    if (account.boundEmail.isEmpty) {
      account.data['bindEmail'] = address;
      notifyListeners();
      await api!.saveProfile(account.data, token);
    }
  }

  Future<void> resetPassword(String email, String code, String password) =>
      api!.post('user/resetEmailPassword', {
        'email': email.trim(),
        'code': code.trim(),
        'password': password,
      });
  bool chinese = false;
  DemoAccount? user;
  final _accounts = <String, DemoAccount>{};
  int _sequence = 1000;
  bool get signedIn => live ? api!.token != null : user != null;
  bool get plus => user?.expires?.isAfter(DateTime.now()) ?? false;
  bool hasAccount(String email) =>
      _accounts.containsKey(email.trim().toLowerCase());

  void signIn(
    String email, {
    String? name,
    String provider = 'Email',
    bool register = false,
  }) {
    final key = email.trim().toLowerCase();
    user = _accounts.putIfAbsent(key, () {
      final account = DemoAccount(
        name: name?.trim().isNotEmpty == true
            ? name!.trim()
            : key.split('@').first,
        email: key,
        provider: provider,
      );
      final now = DateTime.now();
      if (register) {
        account.balance = 100;
        account.coins.add(
          CoinEntry('Welcome gift', '新人奖励', 100, 100, CoinKind.bonus, now),
        );
      } else {
        account.balance = 120;
        account.orders.add(
          DemoOrder(
            id: 'RM-DEMO-1000',
            offer: coinOffers.first,
            date: now.subtract(const Duration(days: 2)),
            method: 'Demo card •••• 4242',
          ),
        );
        account.coins.addAll([
          CoinEntry(
            'Episode unlocks',
            '剧集解锁',
            -200,
            120,
            CoinKind.spent,
            now.subtract(const Duration(days: 1)),
          ),
          CoinEntry(
            'Welcome gift',
            '新人奖励',
            20,
            320,
            CoinKind.bonus,
            now.subtract(const Duration(days: 2)),
          ),
          CoinEntry(
            '300 Coins',
            '300 金币',
            300,
            300,
            CoinKind.purchase,
            now.subtract(const Duration(days: 2)),
          ),
        ]);
      }
      return account;
    });
    notifyListeners();
  }

  Future<void> signOut() async {
    final google = live && supportsGoogleProfile && _isGoogle(user?.provider);
    user = null;
    final clearing = api?.setToken(null);
    notifyListeners();
    await clearing;
    if (google) await signOutGoogle();
  }

  void setChinese(bool value) {
    chinese = false;
    if (api != null) {
      api!.language = 'en';
      api!.storage.write('reelmax-language', 'en');
    }
    notifyListeners();
  }

  DemoOrder purchase(StoreOffer offer, String method) {
    if (live) {
      throw StateError('Live purchases must be verified by the server.');
    }
    final account = user;
    if (account == null) throw StateError('Sign in before a demo purchase.');
    final now = DateTime.now();
    final order = DemoOrder(
      id: 'RM-${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}-${++_sequence}',
      offer: offer,
      date: now,
      method: method,
    );
    if (offer.kind == OfferKind.coins) {
      account.balance += offer.coins;
      account.coins.insert(
        0,
        CoinEntry(
          offer.title,
          offer.chineseTitle,
          offer.coins,
          account.balance,
          CoinKind.purchase,
          now,
        ),
      );
      if (offer.bonus > 0) {
        account.balance += offer.bonus;
        account.coins.insert(
          0,
          CoinEntry(
            'Bonus coins',
            '赠送金币',
            offer.bonus,
            account.balance,
            CoinKind.bonus,
            now,
          ),
        );
      }
    } else {
      account.subscription = offer;
      account.expires = now.add(Duration(days: offer.days));
    }
    account.orders.insert(0, order);
    notifyListeners();
    return order;
  }
}

class AccountScope extends InheritedNotifier<AccountStore> {
  const AccountScope({
    super.key,
    required AccountStore store,
    required super.child,
  }) : super(notifier: store);
  static AccountStore of(BuildContext context) => maybeOf(context)!;
  static AccountStore? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AccountScope>()?.notifier;
}
