import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import 'account_state.dart';
import 'account_ui.dart';
import 'api.dart';
import 'design.dart';
import 'detail.dart';
import 'live_account.dart' show LiveFeedback;
import 'live_catalog.dart';
import 'localization.dart';

Future<void> showStoreDrawer(BuildContext context) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: const Color(0xff151b17),
      barrierColor: Colors.black.withValues(alpha: .6),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      clipBehavior: Clip.antiAlias,
      builder: (_) => FractionallySizedBox(
        heightFactor: .88,
        child: const LiveStorePage(drawer: true),
      ),
    );

class LiveStorePage extends StatefulWidget {
  const LiveStorePage({super.key, this.coins = false, this.drawer = false});
  final bool coins, drawer;
  @override
  State<LiveStorePage> createState() => _LiveStorePageState();
}

bool _premiumCoin(Json item) =>
    item['isMemberSpecial'] == true || integer(item['isMemberSpecial']) == 1;

// Member prices require an explicit unlock from the pricing API.
bool _lockedCoin(Json item) => switch (item['locked']) {
  false || 0 => false,
  true || 1 => true,
  _ => _premiumCoin(item),
};

class _LiveStorePageState extends State<LiveStorePage> {
  late int tab = !widget.drawer && widget.coins ? 1 : 0;
  bool fromPremium = false;
  int? selected;
  late Future<List<Json>> _prices;
  String? _identity;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _loadPrices();
  }

  void _loadPrices({bool retry = false}) {
    final api = AccountScope.of(context).api!;
    final path = tab == 0
        ? 'payment/subscription/price/list'
        : 'payment/coin/price/list';
    final identity = api.catalogIdentity(path);
    if (!retry && _identity == identity) return;
    _identity = identity;
    selected = null;
    _prices = loadStoreOffers(api, path);
    // A fast failure can arrive before FutureBuilder subscribes on the next frame.
    _prices.ignore();
  }

  void _switchTab(int value, {bool fromOffer = false}) {
    if (value == tab) return;
    setState(() {
      tab = value;
      fromPremium = fromOffer;
      _loadPrices();
    });
  }

  void _viewPlans() => _switchTab(0, fromOffer: true);

  Widget _offerTile(Json offer, int index, int? current) {
    final coins = tab == 1;
    final premium = coins && _premiumCoin(offer);
    final locked = coins && _lockedCoin(offer);
    final bonus = integer(offer['awardCoin']);
    return StoreOfferTile(
      key: ValueKey('store-$tab-$index'),
      title: coins
          ? '${_coinNumber(offer['coin'] ?? '—')} coins'
          : string(offer['name']).trim(),
      subtitle: coins
          ? (bonus > 0 ? '+${numberText(bonus)} bonus coins' : '')
          : string(offer['describe']).trim(),
      amount: price(offer),
      premium: premium,
      locked: locked,
      selected: current == index,
      onTap: locked
          ? (premium ? _viewPlans : null)
          : () => setState(() => selected = index),
    );
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<Json>>(
    future: _prices,
    builder: (context, snapshot) {
      final loading = snapshot.connectionState != ConnectionState.done;
      // FutureBuilder retains the previous tab's data while the new prices load.
      final offers = loading
          ? const <Json>[]
          : (snapshot.data ?? const <Json>[])
                .where((e) => e['status'] == null || integer(e['status']) == 1)
                .toList();
      final coins = tab == 1;
      // Keep the original indices so duplicate coin amounts use the right SKU.
      final regular = <int>[], premium = <int>[];
      for (final (index, item) in offers.indexed) {
        (coins && _premiumCoin(item) ? premium : regular).add(index);
      }
      bool available(int index) => !coins || !_lockedCoin(offers[index]);
      final groups = premium.any(available)
          ? [premium, regular]
          : [regular, premium];
      final current =
          selected ?? groups.expand((g) => g).where(available).firstOrNull;
      final offer = current == null ? null : offers[current];
      final content = SingleChildScrollView(
        key: ValueKey('store-scroll-$tab'),
        padding: EdgeInsets.fromLTRB(
          24,
          0,
          24,
          (coins ? 34 : 22) + MediaQuery.paddingOf(context).bottom,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            StoreHeader(coins: coins, fromPremium: fromPremium),
            if (!loading && offers.isEmpty)
              ApiProblem(
                snapshot.hasError
                    ? '${snapshot.error}'
                    : tr(context, 'No offers available.', '暂无可购买套餐。'),
                retry: () => setState(() => _loadPrices(retry: true)),
              )
            else
              AnimatedSwitcher(
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 200),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                layoutBuilder: (current, previous) => Stack(
                  alignment: Alignment.topLeft,
                  children: [
                    if (previous.isNotEmpty)
                      IgnorePointer(child: previous.last),
                    if (current != null) current,
                  ],
                ),
                child: loading
                    ? _OfferSkeleton(coins: coins)
                    : Column(
                        key: const ValueKey('store-offers'),
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (final group in groups)
                            if (group.isNotEmpty) ...[
                              if (coins)
                                CoinOfferHeading(
                                  premium: group == premium,
                                  onViewPlans:
                                      group == premium &&
                                          premium.any((i) => !available(i))
                                      ? _viewPlans
                                      : null,
                                ),
                              for (final i in group)
                                _offerTile(offers[i], i, current),
                            ],
                        ],
                      ),
              ),
          ],
        ),
      );
      return AccountFrame(
        key: widget.drawer ? const ValueKey('store-drawer') : null,
        title: widget.drawer
            ? 'Membership'
            : tr(context, 'Membership & coins', '会员与金币'),
        back: !widget.drawer,
        trailing: widget.drawer
            ? CircleControl(
                label: 'Close products',
                size: 36,
                onTap: () => Navigator.of(context).pop(),
                child: const Icon(Icons.close, size: 20),
              )
            : null,
        footer: !loading && offer == null
            ? null
            : AccountButton(
                animateLabel: true,
                busy: loading,
                text: offer == null
                    ? 'Loading offers'
                    : tr(
                        context,
                        'Continue · ${price(offer)}',
                        '继续 · ${price(offer)}',
                      ),
                onTap: offer == null
                    ? null
                    : () async {
                        if (!await requireAccount(context) ||
                            !context.mounted) {
                          return;
                        }
                        Navigator.of(context).push(
                          reelRoute(LiveCheckout(offer: offer, coins: coins)),
                        );
                      },
              ),
        bodyPadding: const EdgeInsets.only(top: 8),
        body: widget.drawer
            ? content
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 0, 24, 18),
                    child: AccountSegments(
                      slideIndicator: true,
                      labels: [
                        tr(context, 'Membership', '会员'),
                        tr(context, 'Coins', '金币'),
                      ],
                      selected: tab,
                      onChanged: _switchTab,
                    ),
                  ),
                  Expanded(child: _switchContent(context, content)),
                ],
              ),
        children: const [],
      );
    },
  );

  Widget _switchContent(BuildContext context, Widget content) {
    if (MediaQuery.disableAnimationsOf(context)) return content;
    return ClipRect(
      child: AnimatedSwitcher(
        duration: motion,
        reverseDuration: const Duration(milliseconds: 170),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        transitionBuilder: (child, animation) => FadeTransition(
          opacity: animation,
          child: SlideTransition(
            position: Tween(
              begin: Offset(
                child.key == const ValueKey('store-scroll-0') ? -.12 : .12,
                0,
              ),
              end: Offset.zero,
            ).animate(animation),
            child: child,
          ),
        ),
        layoutBuilder: (current, previous) => Stack(
          fit: StackFit.expand,
          children: [
            // Preserve the departing scroll position as the pane becomes inactive.
            for (final pane in [
              if (previous.isNotEmpty) previous.last,
              ?current,
            ])
              IgnorePointer(
                key: pane.key,
                ignoring: pane != current,
                child: ExcludeSemantics(
                  excluding: pane != current,
                  child: pane,
                ),
              ),
          ],
        ),
        child: content,
      ),
    );
  }
}

class _OfferSkeleton extends StatelessWidget {
  const _OfferSkeleton({required this.coins})
    : super(key: const ValueKey('store-offer-skeleton'));
  final bool coins;

  @override
  Widget build(BuildContext context) {
    Widget bar(double width) => Container(
      width: width,
      height: 12,
      decoration: BoxDecoration(
        color: const Color(0x16ffffff),
        borderRadius: BorderRadius.circular(6),
      ),
    );
    return ExcludeSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (coins)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 20),
              child: bar(112),
            ),
          for (var i = 0; i < 3; i++)
            Container(
              height: 68,
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.symmetric(horizontal: 17),
              decoration: BoxDecoration(
                color: const Color(0x09ffffff),
                borderRadius: BorderRadius.circular(17),
                border: Border.all(color: const Color(0x15ffffff)),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.radio_button_unchecked,
                    size: 21,
                    color: Color(0x24ffffff),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: bar(86),
                    ),
                  ),
                  bar(60),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

Future<List<Json>> loadStoreOffers(SkitApi api, String path) async {
  final offers = objects(await api.get(path));
  if (api.platform != 'ios') return offers;

  String productId(Json offer) => string(offer['appleGoodsId']).trim();
  final ids = offers.map(productId).where((id) => id.isNotEmpty).toSet();
  if (ids.isEmpty) return offers;

  const store = MethodChannel('reelmax/storefront');
  try {
    final prices = await store
        .invokeMapMethod<String, String>('displayPrices', ids.toList())
        .timeout(const Duration(seconds: 5), onTimeout: () => null);
    for (final offer in offers) {
      final localized = prices?[productId(offer)];
      if (localized != null) offer['displayPrice'] = localized;
    }
  } on PlatformException {
    // Keep the catalog amounts if the App Store is unavailable.
  } on MissingPluginException {
    // The host does not provide StoreKit prices.
  }
  return offers;
}

String price(Json offer) {
  final localized = string(offer['displayPrice']);
  if (localized.trim().isNotEmpty) return localized;
  final amount = num.tryParse('${offer['currentCost'] ?? offer['price']}');
  if (amount == null || !amount.isFinite) return '—';
  final currency = string(offer['currency']).trim();
  final prefix = switch (currency) {
    '' || 'USD' => r'$',
    _ when RegExp(r'^[A-Za-z]{3}$').hasMatch(currency) => '$currency ',
    _ => currency,
  };
  return '$prefix${amount.toStringAsFixed(2)}';
}

class StoreHeader extends StatelessWidget {
  const StoreHeader({super.key, required this.coins, this.fromPremium = false});
  final bool coins, fromPremium;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _storeHighlight(
        balance: coins ? AccountScope.of(context).user?.balance ?? 0 : null,
        fromPremium: fromPremium,
      ),
      if (!coins) ...[
        const SizedBox(height: 20),
        Text(
          'Choose your plan',
          style: type(16, weight: 600, spacing: -.25, height: 1.25),
        ),
        const SizedBox(height: 12),
      ],
    ],
  );
}

class CoinOfferHeading extends StatelessWidget {
  const CoinOfferHeading({super.key, this.premium = false, this.onViewPlans});
  final bool premium;
  final VoidCallback? onViewPlans;

  @override
  Widget build(BuildContext context) {
    final heading = Row(
      children: [
        if (premium) ...[
          const Glyph('profile-subscriptions', size: 19, color: accountGold),
          const SizedBox(width: 7),
        ],
        Expanded(
          child: Semantics(
            header: true,
            child: Text(
              premium ? 'Premium offers' : 'Regular offers',
              style: type(
                16,
                weight: 600,
                spacing: -.25,
                height: 1.25,
                color: premium ? accountGold : ink,
              ),
            ),
          ),
        ),
        if (onViewPlans != null) ...[
          const SizedBox(width: 8),
          Text('View plans', style: type(12, color: accountMint, weight: 500)),
          const Icon(Icons.chevron_right_rounded, size: 16, color: accountMint),
        ],
      ],
    );
    final content = Padding(
      padding: const EdgeInsets.only(top: 20, bottom: 12),
      child: heading,
    );
    return onViewPlans == null
        ? content
        : Pressable(onTap: onViewPlans, child: content);
  }
}

Widget _storeHighlight({
  required int? balance,
  bool history = false,
  bool fromPremium = false,
}) {
  final membership = balance == null;
  return AccountCard(
    padding: const EdgeInsets.fromLTRB(19, 10, 13, 10),
    gradient: const RadialGradient(
      center: Alignment(.66, -.3),
      radius: 1.75,
      colors: [Color(0x54eec578), Color(0x21e2c488), Color(0x0dffffff)],
      stops: [0, .53, 1],
    ),
    child: LayoutBuilder(
      builder: (context, constraints) {
        // Leave space for two lines of copy before sizing the decorative artwork.
        final textWidth = MediaQuery.textScalerOf(context).scale(22) * 5.6;
        final artWidth = (constraints.maxWidth - textWidth - 12).clamp(
          0.0,
          102.0,
        );
        return Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (membership) ...[
                    Text(
                      'REEL MAX PLUS',
                      style: type(
                        10,
                        weight: 600,
                        spacing: 1.6,
                        color: accountGold,
                      ),
                    ),
                    const SizedBox(height: 9),
                    Text(
                      fromPremium
                          ? 'Unlock coin\ndiscounts.'
                          : 'Stay for the\nwhole story.',
                      style: type(22, weight: 650, spacing: -.55, height: 1.12),
                    ),
                  ] else ...[
                    Text(
                      'Available balance',
                      style: type(
                        12,
                        weight: 450,
                        color: accountMint,
                        height: 1.3,
                      ),
                    ),
                    const SizedBox(height: 5),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        numberText(balance),
                        key: ValueKey(
                          history ? 'history-balance' : 'store-balance',
                        ),
                        style: type(
                          34,
                          weight: 620,
                          spacing: -.9,
                          height: 1.05,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (artWidth >= 48) ...[
              const SizedBox(width: 12),
              SizedBox(
                width: artWidth,
                height: history ? 70 : 88,
                child: Glyph(membership ? 'plus-crown' : 'coin-balance'),
              ),
            ],
          ],
        );
      },
    ),
  );
}

class StoreOfferTile extends StatelessWidget {
  const StoreOfferTile({
    super.key,
    required this.title,
    required this.subtitle,
    required this.amount,
    required this.selected,
    required this.onTap,
    this.premium = false,
    this.locked = false,
  });

  final String title, subtitle, amount;
  final bool selected, premium, locked;
  final VoidCallback? onTap;

  Widget _indicator(Duration duration) => AnimatedContainer(
    duration: duration,
    curve: Curves.easeOutCubic,
    margin: const EdgeInsets.all(1.5),
    width: 18,
    height: 18,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      border: Border.all(
        color: selected ? accountGold : accountMuted,
        width: 1.5,
      ),
    ),
    child: AnimatedScale(
      duration: duration,
      curve: selected ? Curves.easeOutBack : Curves.easeOutCubic,
      scale: selected ? 1 : 0,
      child: const DecoratedBox(
        key: ValueKey('store-offer-dot'),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: accountGold,
          boxShadow: [BoxShadow(color: Color(0x55e3c78d), blurRadius: 7)],
        ),
        child: SizedBox.square(dimension: 10),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final name = title.replaceFirst(
      RegExp(r' Subscription Plan$', caseSensitive: false),
      '',
    );
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : selected
        ? motion
        : const Duration(milliseconds: 150);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Pressable(
        label: locked
            ? (premium ? 'Locked. View membership plans' : 'Unavailable')
            : null,
        selected: locked ? null : selected,
        onTap: onTap,
        child: AnimatedContainer(
          duration: duration,
          curve: Curves.easeOutCubic,
          constraints: const BoxConstraints(minHeight: 68),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(17),
            border: Border.all(
              color: selected ? accountGold : const Color(0x25ffffff),
            ),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: selected
                  ? const [Color(0x30e3c78d), Color(0x0de3c78d)]
                  : const [Color(0x10ffffff), Color(0x05ffffff)],
            ),
          ),
          child: Row(
            children: [
              if (locked)
                Icon(
                  Icons.lock_outline_rounded,
                  size: 21,
                  color: premium ? accountGold : accountMuted,
                )
              else
                _indicator(duration),
              const SizedBox(width: 12),
              Expanded(
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 12,
                  runSpacing: 6,
                  children: [
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name,
                          semanticsLabel: title,
                          style: type(
                            16,
                            weight: 620,
                            height: 1.2,
                            spacing: -.2,
                          ),
                        ),
                        if (subtitle.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          AnimatedDefaultTextStyle(
                            duration: duration,
                            curve: Curves.easeOutCubic,
                            style: type(
                              12,
                              color: selected ? accountGold : accountMuted,
                              height: 1.3,
                            ),
                            child: Text(subtitle),
                          ),
                        ],
                      ],
                    ),
                    Text(
                      amount,
                      style: type(
                        18,
                        weight: 650,
                        height: 1.2,
                        spacing: -.35,
                        color: premium ? accountGold : ink,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class LiveCheckout extends StatefulWidget {
  const LiveCheckout({super.key, required this.offer, required this.coins});
  final Json offer;
  final bool coins;
  @override
  State<LiveCheckout> createState() => _LiveCheckoutState();
}

class _LiveCheckoutState extends State<LiveCheckout> {
  String? method, error;
  bool busy = false, submitted = false;
  String? checkoutUrl;
  Future<void> pay() async {
    if (busy || method == null) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final api = AccountScope.of(context).api!;
      final result = await api
          .post(widget.coins ? 'payment/coin' : 'payment/member', {
            'payName': method,
            widget.coins ? 'coinId' : 'memberId': widget.offer['id'],
            'device': SkitApi.device,
            'targetUrl': const String.fromEnvironment(
              'PAYMENT_SUCCESS_URL',
              defaultValue: 'reelmax://payment/success',
            ),
            'cancelUrl': const String.fromEnvironment(
              'PAYMENT_CANCEL_URL',
              defaultValue: 'reelmax://payment/cancel',
            ),
          });
      final data = object(result);
      final url = result is String
          ? result
          : string(data['url'] ?? data['payUrl'] ?? data['checkoutUrl']);
      final uri = Uri.tryParse(url);
      if (uri == null ||
          !['http', 'https'].contains(uri.scheme) ||
          uri.host.isEmpty) {
        throw const ApiException(
          'The checkout URL is unavailable. Please try again.',
        );
      }
      if (!mounted) return;
      setState(() {
        checkoutUrl = url;
        submitted = true;
      });
      if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
        throw const ApiException('Unable to open checkout. Please try again.');
      }
    } catch (e) {
      if (mounted) setState(() => error = englishApiMessage('$e'));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ApiView(
    load: (api) => api.get('payment/payWay/list', {'device': SkitApi.device}),
    builder: (data, refresh) {
      final ways = data is List ? data : object(data)['list'] ?? [];
      final names = <String>[];
      if (ways is List) {
        for (final way in ways) {
          final name = way is String
              ? way
              : string(object(way)['payName'] ?? object(way)['name']);
          if (name.isNotEmpty) names.add(name);
        }
      }
      return AccountFrame(
        title: tr(context, 'Checkout', '确认订单'),
        children: [
          AccountCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.coins
                      ? '${widget.offer['coin']} ${tr(context, 'Coins', '金币')}'
                      : string(widget.offer['name']),
                  style: type(24, weight: 650),
                ),
                const SizedBox(height: 18),
                Text(price(widget.offer), style: type(32, weight: 700)),
              ],
            ),
          ),
          const SizedBox(height: 24),
          Text(
            tr(context, 'Payment method', '支付方式'),
            style: type(18, weight: 650),
          ),
          for (final name in names)
            ListTile(
              leading: Icon(
                method == name
                    ? Icons.radio_button_checked
                    : Icons.radio_button_off,
              ),
              title: Text(name),
              enabled: !busy && !submitted,
              onTap: () => setState(() => method = name),
            ),
          if (names.isEmpty)
            ApiProblem(
              tr(
                context,
                'No payment methods are configured for this device.',
                '当前设备暂无可用支付方式。',
              ),
              retry: refresh,
            ),
          if (error != null) ApiProblem(error!),
          const SizedBox(height: 24),
          if (!submitted)
            AccountButton(
              text: tr(context, 'Open secure checkout', '前往收银台'),
              busy: busy,
              onTap: method == null || busy ? null : pay,
            ),
          if (submitted) ...[
            Text(
              tr(
                context,
                'Complete payment in the checkout page. Your balance and membership are confirmed by the server.',
                '请在收银台完成支付，金币与会员权益以服务器确认结果为准。',
              ),
              style: type(13, height: 1.5, color: accountMuted),
            ),
            TextButton(
              onPressed: () => launchUrl(
                Uri.parse(checkoutUrl!),
                mode: LaunchMode.externalApplication,
              ),
              child: Text(tr(context, 'Reopen checkout', '重新打开收银台')),
            ),
            AccountButton(
              text: tr(context, 'Check order status', '查看订单状态'),
              onTap: () async {
                await Navigator.of(
                  context,
                ).push(reelRoute(const LiveRecordsPage()));
                if (!context.mounted) return;
                try {
                  await AccountScope.of(context).refreshProfile();
                } catch (e) {
                  if (mounted) setState(() => error = englishApiMessage('$e'));
                }
              },
            ),
          ],
        ],
      );
    },
  );
}

class LiveRecordsPage extends StatefulWidget {
  const LiveRecordsPage({super.key, this.coins = false});
  final bool coins;
  @override
  State<LiveRecordsPage> createState() => _LiveRecordsPageState();
}

class _LiveRecordsPageState extends State<LiveRecordsPage> {
  final rows = <Json>[];
  final _scroll = ScrollController();
  int page = 0;
  bool busy = false, more = true, started = false;
  String? error;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!started) {
      started = true;
      _scroll.addListener(_loadMore);
      load();
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _loadMore() {
    if (!mounted || busy || !more || error != null || !_scroll.hasClients) {
      return;
    }
    if (_scroll.position.extentAfter == 0) load();
  }

  Future<void> load() async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final result = await AccountScope.of(context).api!.get(
        widget.coins ? 'user/coinRecord/list' : 'payment/orderRecord/list',
        {'page': page + 1, 'pageSize': 20},
      );
      if (!mounted) return;
      final next = objects(result);
      setState(() {
        rows.addAll(next);
        page++;
        final pages = object(result)['pages'];
        more =
            next.isNotEmpty &&
            (pages == null ? next.length >= 20 : page < integer(pages));
      });
      // A short page may leave no room to scroll.
      if (more) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _loadMore());
      }
    } catch (e) {
      if (mounted) setState(() => error = englishApiMessage('$e'));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AccountFrame(
    scrollController: _scroll,
    title: tr(
      context,
      widget.coins ? 'Coin history' : 'Orders',
      widget.coins ? '金币记录' : '订单记录',
    ),
    children: [
      if (widget.coins)
        ..._coinHistory(context)
      else
        for (final row in rows)
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: _OrderCard(row),
          ),
      if (error != null) ApiProblem(error!, retry: load),
      if (busy)
        SizedBox(
          height: rows.isEmpty ? 96 : 52,
          child: const Center(
            child: SizedBox.square(
              dimension: 19,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: accountMint,
              ),
            ),
          ),
        ),
      if (!busy && error == null && rows.isEmpty) ...[
        const SizedBox(height: 72),
        Center(
          child: Glyph(
            widget.coins ? 'profile-coin-history' : 'profile-orders',
            size: 44,
            color: accountMint,
          ),
        ),
        const SizedBox(height: 18),
        Center(
          child: Text(
            widget.coins ? 'No coin activity yet' : 'No orders yet',
            style: type(19, weight: 650),
          ),
        ),
        const SizedBox(height: 10),
        Center(
          child: Text(
            widget.coins
                ? 'Coins added and spent will appear here.'
                : 'Your purchases will appear here.',
            textAlign: TextAlign.center,
            style: type(13, color: accountMuted, height: 1.4),
          ),
        ),
      ],
    ],
  );

  Iterable<Widget> _coinHistory(BuildContext context) sync* {
    final balance = AccountScope.of(context).user?.balance;
    if (balance != null) {
      yield _storeHighlight(balance: balance, history: true);
    }
    final format = MaterialLocalizations.of(context);
    String? previousDay;
    for (final row in rows) {
      final (day, time) = _recordDate(format, row);
      if (day != previousDay && day.isNotEmpty) {
        yield Padding(
          padding: EdgeInsets.only(
            top: previousDay == null ? (balance == null ? 0 : 22) : 14,
            bottom: 2,
          ),
          child: Semantics(
            header: true,
            child: Row(
              children: [
                const Icon(
                  Icons.calendar_today_outlined,
                  size: 14,
                  color: accountMuted,
                ),
                const SizedBox(width: 7),
                Text(
                  day,
                  style: type(12, weight: 500, color: accountMint, height: 1.4),
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Divider(
                    height: 1,
                    thickness: .7,
                    color: Color(0x22ffffff),
                  ),
                ),
              ],
            ),
          ),
        );
      } else if (day == previousDay) {
        yield const Divider(height: 1, thickness: .7, color: Color(0x1affffff));
      }
      yield _coinRecord(row, time);
      previousDay = day;
    }
  }

  Widget _coinRecord(Json row, String time) {
    final coins = string(row['coin']).trim();
    final otherAmount = string(row['amount']).trim();
    final raw = coins.isEmpty ? otherAmount : coins;
    final delta = num.tryParse(raw);
    final (sign, accent) = switch (delta ?? 0) {
      > 0 => ('+', const Color(0xff9cdebc)),
      < 0 => ('−', accountGold),
      _ => ('', accountMint),
    };
    final amount = delta == null ? raw : '$sign${_coinNumber(delta.abs())}';
    final name = [
      for (final key in [
        'name',
        'title',
        'description',
        'recordInfo',
        'describe',
        'source',
        'dramaName',
        'skitName',
        'orderId',
      ])
        string(row[key]).trim(),
    ].firstWhere((value) => value.isNotEmpty, orElse: () => 'Coin activity');
    final parts = name.split(' · ');
    final detail = [
      ...parts.skip(1),
      if (otherAmount.isNotEmpty && otherAmount != raw) 'Amount $otherAmount',
      if (string(row['type']).trim().isNotEmpty) 'Type ${row['type']}',
    ].join(' · ');
    final balance = string(row['balance']).trim();
    const digits = [FontFeature.tabularFigures()];
    final caption = type(
      11.5,
      color: accountMuted,
      height: 1.35,
    ).copyWith(fontFeatures: digits);
    return Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 15),
      child: MergeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Expanded(
                  child: Text(
                    parts.first,
                    style: type(15, weight: 570, height: 1.3, spacing: -.18),
                  ),
                ),
                if (amount.isNotEmpty) ...[
                  const SizedBox(width: 10),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 108),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        amount,
                        semanticsLabel: '$amount coins',
                        style: type(
                          17,
                          weight: 620,
                          color: accent,
                          height: 1.15,
                        ).copyWith(fontFeatures: digits),
                      ),
                    ),
                  ),
                ],
              ],
            ),
            if (detail.isNotEmpty) ...[
              const SizedBox(height: 5),
              Text(
                detail,
                style: type(12.5, height: 1.46, color: const Color(0xffb4bbb7)),
              ),
            ],
            if (time.isNotEmpty || balance.isNotEmpty) ...[
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(child: Text(time, style: caption)),
                  if (balance.isNotEmpty)
                    Flexible(
                      child: Text.rich(
                        TextSpan(
                          text: 'Balance ',
                          children: [
                            TextSpan(
                              text: _coinNumber(balance),
                              style: const TextStyle(color: accountMint),
                            ),
                          ],
                        ),
                        style: caption,
                        textAlign: TextAlign.end,
                      ),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

String _coinNumber(Object value) {
  final n = num.tryParse('$value');
  return n != null && n.isFinite && n == n.toInt()
      ? numberText(n.toInt())
      : '$value';
}

(String, String) _recordDate(MaterialLocalizations format, Json row) {
  final raw = string(row['createdAt'] ?? row['date']).trim();
  final date = DateTime.tryParse(raw)?.toLocal();
  if (date == null) return ('', raw);
  final day = format.formatShortDate(date);
  if (!raw.contains(':')) return (day, '');
  return (
    day,
    format.formatTimeOfDay(
      TimeOfDay.fromDateTime(date),
      alwaysUse24HourFormat: true,
    ),
  );
}

class _OrderCard extends StatelessWidget {
  const _OrderCard(this.order);
  final Json order;

  Future<void> _copyId(BuildContext context, String id) async {
    var message = 'Order ID copied';
    try {
      await Clipboard.setData(ClipboardData(text: id));
    } on PlatformException {
      message = 'Could not copy order ID';
    }
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 2),
        ),
      );
  }

  Widget _orderInfo(BuildContext context, String id, String date) {
    const idColor = Color(0xffb2b8b4);
    final shortId = id.length > 18
        ? '${id.substring(0, 11)}…${id.substring(id.length - 6)}'
        : id;
    return Tooltip(
      message: id,
      child: Pressable(
        label: 'Copy order ID',
        onTap: () => _copyId(context, id),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (date.isNotEmpty) ...[
                Text(date, style: type(13, color: accountMint)),
                const SizedBox(height: 6),
              ],
              Row(
                children: [
                  Flexible(
                    child: Text(
                      '#$shortId',
                      style: type(12, color: idColor, height: 1.35),
                    ),
                  ),
                  const SizedBox(width: 6),
                  const Glyph('order-copy', size: 15, color: idColor),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final id = string(order['orderId']).trim();
    final method = string(order['payName']).trim();
    final (day, time) = _recordDate(MaterialLocalizations.of(context), order);
    final date = [day, time].where((part) => part.isNotEmpty).join(' · ');
    final coins = integer(order['coin']);
    final (icon, title, accent) = switch (integer(order['type'])) {
      1 => (
        'profile-coin-history',
        coins > 0
            ? '${numberText(coins)} ${coins == 1 ? 'coin' : 'coins'}'
            : 'Coin top-up',
        accountGold,
      ),
      2 => ('profile-subscriptions', 'Membership', accountGold),
      _ => ('profile-orders', 'Order', accountMint),
    };
    final name =
        [
          for (final key in ['name', 'title', 'description', 'describe'])
            string(order[key]).trim(),
        ].firstWhere(
          (value) => value.isNotEmpty && value != id,
          orElse: () => title,
        );
    final status = string(order['status']).trim();
    final (label, tint) = switch (status) {
      '1' || '11' => ('Paid', const Color(0x3857d69c)),
      '0' => ('Pending', const Color(0x38f4b653)),
      '-1' => ('Failed', const Color(0x38ff736e)),
      '2' => ('Refunded', const Color(0x3875acff)),
      _ => (int.tryParse(status) == null ? status : 'Status $status', null),
    };
    final amount = string(
      order['money'] ?? order['price'] ?? order['amount'],
    ).trim();
    final currency = string(order['currency']).trim();
    final total = [
      if (currency.isNotEmpty) currency,
      num.tryParse(amount)?.toStringAsFixed(2) ?? amount,
    ].join(' ');
    final caption = type(12, color: accountMuted, height: 1.35);

    return AccountCard(
      padding: EdgeInsets.fromLTRB(16, 16, 16, id.isEmpty ? 16 : 10),
      gradient: tint == null
          ? null
          : LinearGradient(
              begin: const Alignment(.1, -.8),
              end: const Alignment(-.1, 1.1),
              stops: const [0, .48, 1],
              colors: [const Color(0x0fffffff), const Color(0x06ffffff), tint],
            ),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: .10),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Center(child: Glyph(icon, size: 22, color: accent)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Text(
                            name,
                            semanticsLabel: label.isEmpty
                                ? null
                                : '$name, $label',
                            style: type(16, weight: 650, height: 1.25),
                          ),
                        ),
                        if (amount.isNotEmpty) ...[
                          const SizedBox(width: 8),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 110),
                            child: Text(
                              total,
                              semanticsLabel: 'Total: $total',
                              textAlign: TextAlign.end,
                              style: type(17, weight: 650, height: 1.2),
                            ),
                          ),
                        ],
                      ],
                    ),
                    if (method.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        method,
                        style: caption,
                        semanticsLabel: 'Payment method: $method',
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          if (id.isNotEmpty) ...[
            const SizedBox(height: 14),
            const Divider(height: 1, color: Color(0x14ffffff)),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(child: _orderInfo(context, id, date)),
                IconButton(
                  tooltip: 'Order feedback',
                  alignment: Alignment.centerRight,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 48,
                    minHeight: 48,
                  ),
                  icon: const CircleAvatar(
                    radius: 17,
                    backgroundColor: Color(0x0fffffff),
                    child: Glyph(
                      'profile-feedback',
                      size: 20,
                      color: accountMint,
                    ),
                  ),
                  onPressed: () => Navigator.of(
                    context,
                  ).push(reelRoute(LiveFeedback(orderId: id))),
                ),
              ],
            ),
          ] else if (date.isNotEmpty) ...[
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(date, style: caption),
            ),
          ],
        ],
      ),
    );
  }
}
