import 'package:flutter/material.dart';
import 'account_state.dart';
import 'account_ui.dart';
import 'api.dart';
import 'design.dart';
import 'detail.dart';
import 'live_catalog.dart';
import 'live_store.dart';
import 'localization.dart';

final _emailPattern = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');

enum _SettingsAction { checking, send, save, delete }

class LiveAccountSettings extends StatefulWidget {
  const LiveAccountSettings({super.key});
  @override
  State<LiveAccountSettings> createState() => _LiveAccountSettingsState();
}

class _LiveAccountSettingsState extends State<LiveAccountSettings> {
  final email = TextEditingController(), code = TextEditingController();
  _SettingsAction? action;
  bool get busy => action != null;
  bool sent = false;
  String? error;

  @override
  void initState() {
    super.initState();
    final store = context
        .getInheritedWidgetOfExactType<AccountScope>()
        ?.notifier;
    // Older cached profiles and some login responses omit the binding field.
    if (store != null &&
        store.live &&
        store.signedIn &&
        store.user?.data.containsKey('bindEmail') != true) {
      action = _SettingsAction.checking;
      store.reloadProfile().whenComplete(() {
        if (mounted) setState(() => action = null);
      });
    }
  }

  Future<void> submit(bool send) async {
    if (busy) return;
    if (!_emailPattern.hasMatch(email.text.trim())) {
      setState(
        () => error = tr(context, 'Enter a valid email address.', '请输入有效邮箱。'),
      );
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      action = send ? _SettingsAction.send : _SettingsAction.save;
      error = null;
    });
    try {
      final store = AccountScope.of(context);
      if (send) {
        await store.sendCode(email.text);
        if (mounted) setState(() => sent = true);
      } else {
        if (code.text.trim().isEmpty) {
          throw const ApiException('Please enter the verification code.');
        }
        await store.bindEmail(email.text, code.text);
        if (mounted) Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) setState(() => error = englishApiMessage('$e'));
    } finally {
      if (mounted) setState(() => action = null);
    }
  }

  Future<void> delete() async {
    final store = AccountScope.of(context);
    FocusScope.of(context).unfocus();
    final accepted = await showAccountConfirmation(
      context,
      keyPrefix: 'delete-account',
      title: tr(context, 'Delete account?', '删除账号？'),
      message: tr(
        context,
        'Deleting your account is permanent and can’t be undone.',
        '此操作会永久删除账号，无法撤销。',
      ),
      cancelText: tr(context, 'Keep account', '保留账号'),
      confirmText: tr(context, 'Delete account', '删除账号'),
    );
    if (accepted != true || !mounted) return;
    setState(() {
      action = _SettingsAction.delete;
      error = null;
    });
    try {
      await store.api!.post('user/deleteAccount');
      await store.signOut();
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) setState(() => error = englishApiMessage('$e'));
    } finally {
      if (mounted) setState(() => action = null);
    }
  }

  @override
  void dispose() {
    email.dispose();
    code.dispose();
    super.dispose();
  }

  Widget _settingsGlass({
    required Widget child,
    required EdgeInsets padding,
    double radius = 99,
  }) {
    final still = MediaQuery.disableAnimationsOf(context);
    return Glass(
      radius: radius,
      variant: GlassVariant.filter,
      borderOpacity: .24,
      child: TweenAnimationBuilder<double>(
        duration: const Duration(milliseconds: 1450),
        curve: Curves.easeInOut,
        tween: Tween(begin: still ? 1.0 : -1.85, end: 1.0),
        child: Padding(padding: padding, child: child),
        builder: (context, x, child) => DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment(x - .65, -1),
              end: Alignment(x + .65, 1),
              colors: const [
                Color(0x0012211b),
                Color(0x0d081510),
                Color(0x1692d8c2),
                Color(0x34e1fff5),
                Color(0x1087cdb7),
                Color(0x0087cdb7),
              ],
              stops: const [0, .18, .4, .54, .72, 1],
            ),
          ),
          child: child,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final boundEmail = AccountScope.maybeOf(context)?.user?.boundEmail ?? '';
    final deleteLabel = tr(context, 'Delete account', '删除账号');
    final deleteColor = busy ? accountMuted : accountMint;
    const progress = SizedBox.square(
      dimension: 16,
      child: CircularProgressIndicator(strokeWidth: 2, color: accountMint),
    );
    return AccountFrame(
      title: tr(context, 'Account settings', '账号设置'),
      children: [
        if (action == _SettingsAction.checking)
          const Center(child: progress)
        else if (boundEmail.isNotEmpty)
          _settingsGlass(
            radius: 20,
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(
                      Icons.check_circle_outline_rounded,
                      color: accountMint,
                      size: 18,
                      shadows: [
                        Shadow(color: Color(0x99acffe1), blurRadius: 12),
                      ],
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Email linked',
                        style: type(
                          14,
                          weight: 550,
                          color: accountMint,
                          height: 1.3,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(boundEmail, style: type(17, weight: 600, height: 1.35)),
              ],
            ),
          )
        else ...[
          const SizedBox(height: 12),
          Text(
            tr(context, 'Bind email', '绑定邮箱'),
            style: type(26, weight: 650, spacing: -.7, height: 1.15),
          ),
          const SizedBox(height: 14),
          Text(
            'Enter your email to receive a verification code.',
            style: type(12, color: accountMuted, height: 1.5),
          ),
          const SizedBox(height: 22),
          accountFormField(
            tr(context, 'Email address', '邮箱地址'),
            email,
            readOnly: busy,
            keyboardType: TextInputType.emailAddress,
            autofillHints: const [AutofillHints.email],
            hint: 'alex@example.com',
            onChanged: (_) {
              if (sent || error != null) {
                setState(() {
                  sent = false;
                  error = null;
                });
              }
            },
          ),
          accountCodeField(
            code,
            readOnly: busy,
            sending: action == _SettingsAction.send,
            onSend: () => submit(true),
            resend: sent,
            textInputAction: TextInputAction.done,
            hint: 'Enter code',
            onChanged: (_) {
              if (error != null) setState(() => error = null);
            },
          ),
        ],
        if (error != null || (sent && boundEmail.isEmpty))
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: Semantics(
              liveRegion: true,
              child: Text(
                error ?? 'Code sent. Check your inbox.',
                style: type(
                  12,
                  height: 1.4,
                  color: error == null ? accountMint : const Color(0xffff9b9b),
                ),
              ),
            ),
          ),
        if (boundEmail.isEmpty && action != _SettingsAction.checking) ...[
          const SizedBox(height: 6),
          AccountButton(
            text: tr(context, 'Save', '保存'),
            busy: action == _SettingsAction.save,
            onTap: busy ? null : () => submit(false),
          ),
        ],
        const SizedBox(height: 21),
        Center(
          child: Pressable(
            key: const ValueKey('settings-delete-account'),
            label: deleteLabel,
            onTap: busy ? null : delete,
            child: Padding(
              // Keep the 42 px pill inside a 48 px touch target.
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: _settingsGlass(
                padding: const EdgeInsets.symmetric(
                  horizontal: 21,
                  vertical: 11,
                ),
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Visibility(
                      visible: action != _SettingsAction.delete,
                      maintainSize: true,
                      maintainAnimation: true,
                      maintainState: true,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Glyph('profile-delete', size: 18, color: deleteColor),
                          const SizedBox(width: 9),
                          Flexible(
                            child: Text(
                              deleteLabel,
                              textAlign: TextAlign.center,
                              style: type(
                                13,
                                weight: 550,
                                color: deleteColor,
                                height: 1.3,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (action == _SettingsAction.delete) progress,
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class LiveSubscriptions extends StatefulWidget {
  const LiveSubscriptions({super.key});
  @override
  State<LiveSubscriptions> createState() => _LiveSubscriptionsState();
}

class _LiveSubscriptionsState extends State<LiveSubscriptions> {
  bool busy = false;
  String? error;
  Future<void> cancel(String planName, VoidCallback refresh) async {
    final accepted = await showAccountConfirmation(
      context,
      keyPrefix: 'cancel-renewal',
      title: tr(context, 'Cancel renewal?', '取消自动续订？'),
      message: planName,
      cancelText: tr(context, 'Cancel', '取消'),
      confirmText: tr(context, 'Confirm', '确认'),
    );
    if (accepted != true || !mounted) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await AccountScope.of(context).api!.post('payment/subscription/cancel');
      if (mounted) refresh();
    } catch (e) {
      if (mounted) setState(() => error = englishApiMessage('$e'));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> requestRefund(Json sub, VoidCallback refresh) async {
    await Navigator.of(context).push(
      reelRoute(LiveFeedback(kind: 'refund', orderId: string(sub['orderId']))),
    );
    if (mounted) refresh();
  }

  Widget subscriptionCard(
    Json sub,
    VoidCallback refresh, {
    required bool active,
  }) {
    final name = string(sub['name']).trim();
    final planName = name.isEmpty ? 'Membership' : name;
    final expiration = string(sub['expirationDate']).trim();
    final date = DateTime.tryParse(expiration)?.toLocal();
    final dateLabel = date == null
        ? expiration
        : MaterialLocalizations.of(context).formatShortDate(date);
    final canCancel = integer(sub['canCancel']) == 1;
    final canRefund = integer(sub['canRefund']) == 1;
    final statusColor = active ? const Color(0xffa2e5c2) : accountMint;

    Widget action(String label, Color color, VoidCallback onTap) => Expanded(
      child: TextButton(
        onPressed: busy ? null : onTap,
        style: TextButton.styleFrom(
          foregroundColor: color,
          textStyle: type(13, weight: 550, height: 1.3),
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
        ),
        child: Text(label, textAlign: TextAlign.center),
      ),
    );
    return AccountCard(
      padding: EdgeInsets.fromLTRB(18, 16, 18, canCancel || canRefund ? 4 : 18),
      gradient: RadialGradient(
        center: const Alignment(.72, -.35),
        radius: 1.25,
        colors: [
          accountGold.withValues(alpha: active ? .32 : .21),
          const Color(0x16d5c49c),
          const Color(0x0bffffff),
        ],
        stops: const [0, .55, 1],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 6,
            children: [
              Text(
                'REEL MAX PLUS',
                style: type(10, weight: 600, spacing: 1.6, color: accountGold),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: const Color(0x40000000),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.circle,
                      size: 6,
                      color: active ? statusColor : accountMuted,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      active ? 'Active' : 'Inactive',
                      style: type(12, weight: 550, color: statusColor),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: Text(
                  planName,
                  style: type(22, weight: 650, height: 1.14, spacing: -.5),
                ),
              ),
              if (MediaQuery.textScalerOf(context).scale(22) <= 24) ...[
                const SizedBox(width: 6),
                const SizedBox(
                  width: 92,
                  height: 80,
                  child: Glyph('plus-crown'),
                ),
              ],
            ],
          ),
          if (dateLabel.isNotEmpty) ...[
            const Divider(height: 30, color: Color(0x22ffffff)),
            Row(
              children: [
                ExcludeSemantics(
                  child: Text(
                    'Reel Max',
                    textScaler: TextScaler.noScaling,
                    style: type(
                      17,
                      weight: 800,
                      slant: -8,
                      spacing: -.76,
                      color: accountMint,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    dateLabel,
                    textAlign: TextAlign.end,
                    semanticsLabel: 'Expiration date: $dateLabel',
                    style: type(14, weight: 550),
                  ),
                ),
              ],
            ),
          ],
          if (canCancel || canRefund) ...[
            const SizedBox(height: 14),
            const Divider(height: 1, color: Color(0x22ffffff)),
            Row(
              children: [
                if (canCancel)
                  action(
                    'Cancel renewal',
                    accountDanger,
                    () => cancel(planName, refresh),
                  ),
                if (canCancel && canRefund)
                  const SizedBox(
                    height: 16,
                    child: VerticalDivider(width: 1, color: Color(0x22ffffff)),
                  ),
                if (canRefund)
                  action(
                    'Request refund',
                    accountMint,
                    () => requestRefund(sub, refresh),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ApiView(
    load: (api) => api.get('payment/subscription/list'),
    builder: (value, refresh) {
      final d = object(value);
      final active = objects(d['active']);
      final inactive = objects(d['inactive']);
      final title = tr(context, 'My subscriptions', '我的订阅');
      if (active.isEmpty && inactive.isEmpty && error == null) {
        return AccountFrame(
          title: title,
          body: Center(
            child: SingleChildScrollView(
              child: AccountStatusContent(
                icon: 'profile-subscriptions',
                title: tr(context, 'No subscriptions yet', '暂无订阅'),
                hint: tr(
                  context,
                  'Your subscriptions will appear here.',
                  '订阅后可在这里查看和管理。',
                ),
              ),
            ),
          ),
          children: const [],
        );
      }
      return AccountFrame(
        title: title,
        children: [
          if (error != null) ApiProblem(error!),
          for (final sub in active) ...[
            subscriptionCard(sub, refresh, active: true),
            const SizedBox(height: 16),
          ],
          for (final sub in inactive) ...[
            subscriptionCard(sub, refresh, active: false),
            const SizedBox(height: 16),
          ],
          const SizedBox(height: 6),
          AccountButton(
            text: 'View available plans',
            onTap: () =>
                Navigator.of(context).push(reelRoute(const LivePlanChanges())),
          ),
        ],
      );
    },
  );
}

class LivePlanChanges extends StatelessWidget {
  const LivePlanChanges({super.key});
  @override
  Widget build(BuildContext context) => ApiView(
    load: (api) =>
        loadStoreOffers(api, 'payment/subscription/plan/change/list'),
    builder: (value, _) {
      final plans = objects(value);
      return AccountFrame(
        title: tr(context, 'Available plans', '可更换的套餐'),
        body: plans.isEmpty
            ? Center(
                child: SingleChildScrollView(
                  child: AccountStatusContent(
                    icon: 'profile-subscriptions',
                    title: tr(context, 'No other plans available', '暂无可更换的套餐'),
                    hint: tr(
                      context,
                      'Check back later for more options.',
                      '请稍后再来看看。',
                    ),
                  ),
                ),
              )
            : null,
        children: [
          for (final plan in plans)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: AccountCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(string(plan['name']), style: type(20, weight: 600)),
                    const SizedBox(height: 12),
                    Text(price(plan), style: type(16)),
                    TextButton(
                      onPressed: () => Navigator.of(context).push(
                        reelRoute(LiveCheckout(offer: plan, coins: false)),
                      ),
                      child: Text(tr(context, 'Continue', '继续')),
                    ),
                  ],
                ),
              ),
            ),
        ],
      );
    },
  );
}

class LiveFeedback extends StatefulWidget {
  static const typeDrama = 1, typeGeneral = 2, typeOrder = 3;

  const LiveFeedback({
    super.key,
    this.kind = 'feedback',
    this.feedbackType = typeGeneral,
    this.skitId,
    this.dramaId,
    this.orderId,
  });
  final String kind;
  final int feedbackType;
  final int? skitId, dramaId;
  final String? orderId;
  @override
  State<LiveFeedback> createState() => _LiveFeedbackState();
}

class _LiveFeedbackState extends State<LiveFeedback> {
  static const maxLength = 1000;
  final content = TextEditingController(), contact = TextEditingController();
  bool busy = false, sent = false;
  bool contactEdited = false;
  String? error;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.kind != 'feedback' || contactEdited) return;
    final store = AccountScope.of(context);
    final email = store.user?.email.trim() ?? '';
    final value = store.signedIn && _emailPattern.hasMatch(email) ? email : '';
    if (contact.text != value) contact.text = value;
  }

  Future<void> submit() async {
    if (busy || sent) return;
    final message = content.text.trim();
    if (message.isEmpty) {
      setState(
        () => error = tr(context, 'Please describe the issue.', '请填写具体说明。'),
      );
      return;
    }
    if (!await requireAccount(context) || !mounted) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final api = AccountScope.of(context).api!;
      switch (widget.kind) {
        case 'refund':
          await api.post('payment/subscription/refund/apply', {
            'orderId': widget.orderId,
            'reason': message,
          });
        case 'report':
          await api.post('user/feedback/report/drama', {
            if (widget.skitId != null) 'skitId': widget.skitId,
            if (widget.dramaId != null) 'dramaId': widget.dramaId,
            'reason': message,
            'content': message,
            'contact': contact.text.trim(),
            'images': '',
          });
        default:
          await api.post('user/feedback/submit', {
            'feedbackType': widget.orderId != null
                ? LiveFeedback.typeOrder
                : widget.feedbackType,
            'skitId': widget.skitId,
            'dramaId': widget.dramaId,
            'orderId': widget.orderId,
            'content': message,
            'contact': contact.text.trim(),
          });
      }
      if (mounted) setState(() => sent = true);
    } catch (e) {
      if (mounted) setState(() => error = englishApiMessage('$e'));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  void dispose() {
    content.dispose();
    contact.dispose();
    super.dispose();
  }

  InputDecoration feedbackInput(String hint, {bool email = false}) {
    final outline = OutlineInputBorder(
      borderRadius: BorderRadius.circular(16),
      borderSide: const BorderSide(color: Color(0x30ffffff)),
    );
    return InputDecoration(
      hintText: hint,
      hintMaxLines: email ? 1 : 4,
      hintStyle: type(14, color: accountMuted, height: 1.5),
      prefixIcon: email
          ? const Icon(Icons.mail_outline_rounded, size: 20)
          : null,
      prefixIconColor: WidgetStateColor.resolveWith(
        (states) =>
            states.contains(WidgetState.focused) ||
                contact.text.trim().isNotEmpty
            ? accountMint
            : accountMuted,
      ),
      filled: true,
      fillColor: const Color(0x0dffffff),
      contentPadding: const EdgeInsets.all(16),
      counterText: '',
      enabledBorder: outline,
      focusedBorder: outline.copyWith(
        borderSide: const BorderSide(color: accountMint, width: 1.4),
      ),
    );
  }

  List<Widget> feedbackPage() {
    if (sent) {
      return [
        const SizedBox(height: 40),
        const Center(
          child: SizedBox(
            width: 112,
            height: 84,
            child: Glyph('feedback-sent'),
          ),
        ),
        const SizedBox(height: 16),
        Center(child: Text('Feedback sent', style: type(24, weight: 650))),
        const SizedBox(height: 10),
        Center(
          child: Text(
            'Thanks for helping us improve Reel Max.',
            style: type(14, color: accountMuted, height: 1.5),
            textAlign: TextAlign.center,
          ),
        ),
        const SizedBox(height: 32),
        AccountButton(text: 'Done', onTap: () => Navigator.of(context).pop()),
      ];
    }
    final label = type(14, weight: 600, height: 1.4);
    final input = type(15, weight: 450, height: 1.5);
    return [
      const SizedBox(height: 8),
      Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'How can we help?',
                  style: type(25, weight: 650, spacing: -.7, height: 1.2),
                ),
                const SizedBox(height: 8),
                Text(
                  widget.orderId == null
                      ? 'Report a problem or share an idea.'
                      : 'Order #${widget.orderId}',
                  style: type(14, color: accountMuted, height: 1.45),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          const SizedBox(width: 78, height: 72, child: Glyph('feedback')),
        ],
      ),
      const SizedBox(height: 30),
      Row(
        children: [
          Expanded(child: Text('Your feedback', style: label)),
          ValueListenableBuilder(
            valueListenable: content,
            builder: (_, value, _) => Text(
              '${value.text.characters.length} / $maxLength',
              style: type(12, weight: 500, color: accountMuted),
            ),
          ),
        ],
      ),
      const SizedBox(height: 10),
      Semantics(
        label: 'Your feedback',
        child: TextField(
          controller: content,
          readOnly: busy,
          minLines: 6,
          maxLines: 8,
          maxLength: maxLength,
          style: input,
          cursorColor: accountMint,
          textAlignVertical: TextAlignVertical.top,
          textCapitalization: TextCapitalization.sentences,
          onChanged: (_) {
            if (error != null) setState(() => error = null);
          },
          decoration: feedbackInput(
            widget.orderId == null
                ? 'For playback issues, include the show title and episode number.'
                : 'Tell us what happened with this order.',
          ),
        ),
      ),
      if (error != null) ...[
        const SizedBox(height: 8),
        Semantics(
          liveRegion: true,
          child: Text(
            error!,
            style: type(13, height: 1.4, color: const Color(0xffffaaa6)),
          ),
        ),
      ],
      const SizedBox(height: 24),
      Text.rich(
        TextSpan(
          text: 'Contact email ',
          style: label,
          children: [
            TextSpan(
              text: '(optional)',
              style: type(13, color: accountMuted),
            ),
          ],
        ),
      ),
      const SizedBox(height: 10),
      Semantics(
        label: 'Contact email (optional)',
        child: TextField(
          controller: contact,
          readOnly: busy,
          style: input,
          cursorColor: accountMint,
          keyboardType: TextInputType.emailAddress,
          autofillHints: const [AutofillHints.email],
          autocorrect: false,
          onChanged: (_) => contactEdited = true,
          decoration: feedbackInput('you@example.com', email: true),
        ),
      ),
      const SizedBox(height: 32),
      AccountButton(
        text: 'Send feedback',
        busy: busy,
        onTap: () {
          FocusScope.of(context).unfocus();
          submit();
        },
      ),
    ];
  }

  @override
  Widget build(BuildContext context) => AccountFrame(
    title: tr(
      context,
      widget.kind == 'refund'
          ? 'Request refund'
          : widget.kind == 'report'
          ? 'Report episode'
          : 'Help & feedback',
      widget.kind == 'refund'
          ? '申请退款'
          : widget.kind == 'report'
          ? '举报剧集'
          : '帮助与反馈',
    ),
    children: [
      if (widget.kind == 'feedback')
        ...feedbackPage()
      else if (sent) ...[
        const Icon(Icons.check_circle_outline, size: 44, color: accountMint),
        const SizedBox(height: 18),
        Text(
          tr(
            context,
            'Submitted. Your request will be reviewed.',
            '已提交，请等待处理。',
          ),
          textAlign: TextAlign.center,
          style: type(17),
        ),
      ] else ...[
        TextField(
          controller: content,
          readOnly: busy,
          minLines: 5,
          maxLines: 8,
          maxLength: maxLength,
          decoration: InputDecoration(
            labelText: tr(context, 'Details', '具体说明'),
          ),
        ),
        if (widget.kind != 'refund')
          TextField(
            controller: contact,
            readOnly: busy,
            keyboardType: TextInputType.emailAddress,
            decoration: InputDecoration(
              labelText: tr(context, 'Contact email (optional)', '联系邮箱（选填）'),
            ),
          ),
        if (error != null) ApiProblem(error!),
        const SizedBox(height: 24),
        AccountButton(
          text: tr(context, 'Submit', '提交'),
          onTap: busy ? null : submit,
          busy: busy,
        ),
      ],
    ],
  );
}
