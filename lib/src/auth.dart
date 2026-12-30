import 'package:flutter/material.dart';
import 'account_state.dart';
import 'api.dart';
import 'account_ui.dart';
import 'design.dart';
import 'google_profile.dart';
import 'localization.dart';

enum _AuthMode {
  email,
  login,
  register,
  recover,
  reset,
  resetDone,
  requestSetup,
  setPassword,
}

final _loginDrawers = <NavigatorState, Future<void>>{};

Future<bool> requireAccount(BuildContext context) async {
  final store = AccountScope.of(context);
  await store.initialize();
  if (!context.mounted) return false;
  if (!store.signedIn) {
    await showLoginDrawer(context);
  }
  return context.mounted && store.signedIn;
}

Future<void> showLoginDrawer(BuildContext context) {
  final navigator = Navigator.of(context);
  final existing = _loginDrawers[navigator];
  if (existing != null) return existing;
  FocusManager.instance.primaryFocus?.unfocus();
  final drawer =
      showReelSheet<void>(
        context,
        (_) => const AuthPage(drawer: true),
      ).whenComplete(() {
        _loginDrawers.remove(navigator);
      });
  _loginDrawers[navigator] = drawer;
  return drawer;
}

class AuthPage extends StatefulWidget {
  const AuthPage({super.key, this.drawer = false});
  final bool drawer;
  @override
  State<AuthPage> createState() => _AuthPageState();
}

class _AuthPageState extends State<AuthPage> {
  final form = GlobalKey<FormState>();
  final email = TextEditingController(), password = TextEditingController();
  final name = TextEditingController(),
      confirm = TextEditingController(),
      code = TextEditingController();
  _AuthMode mode = _AuthMode.email;
  String? _checkedEmail;
  bool obscure = true, busy = false, googleBusy = false;
  bool resending = false, codeResent = false;
  String? error;

  bool get requestingCode =>
      mode == _AuthMode.recover || mode == _AuthMode.requestSetup;
  bool get enteringCode =>
      mode == _AuthMode.reset || mode == _AuthMode.setPassword;

  @override
  void dispose() {
    for (final controller in [email, password, name, confirm, code]) {
      controller.dispose();
    }
    super.dispose();
  }

  void switchMode(_AuthMode value) {
    if (busy) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      mode = value;
      error = null;
      _clearSecrets();
    });
  }

  void _clearSecrets() {
    password.clear();
    confirm.clear();
    code.clear();
    codeResent = false;
    obscure = true;
  }

  void _backStep() {
    switchMode(switch (mode) {
      _AuthMode.setPassword => _AuthMode.requestSetup,
      _AuthMode.reset => _AuthMode.recover,
      // An edited recovery address must go through the email check first.
      _AuthMode.recover when email.text.trim() == _checkedEmail =>
        _AuthMode.login,
      _ => _AuthMode.email,
    });
  }

  Future<void> _resendCode() async {
    if (busy || !enteringCode) return;
    FocusScope.of(context).unfocus();
    setState(() {
      busy = resending = true;
      codeResent = false;
      error = null;
    });
    try {
      await AccountScope.of(context).sendCode(email.text);
      if (!mounted) return;
      code.clear();
      setState(() => codeResent = true);
    } catch (e) {
      if (mounted) setState(() => error = englishApiMessage('$e'));
    } finally {
      if (mounted) setState(() => busy = resending = false);
    }
  }

  Future<void> submit() async {
    if (busy || !(form.currentState?.validate() ?? false)) return;
    final store = AccountScope.of(context);
    if (mode == _AuthMode.email) {
      FocusManager.instance.primaryFocus?.unfocus();
      setState(() {
        busy = true;
        error = null;
      });
      try {
        final address = email.text.trim();
        final status = await store.checkEmailStatus(address);
        if (!mounted) return;
        setState(() {
          _checkedEmail = address;
          mode = switch (status) {
            EmailAccountStatus.unregistered => _AuthMode.register,
            EmailAccountStatus.registered => _AuthMode.login,
            EmailAccountStatus.needsPassword => _AuthMode.requestSetup,
          };
          _clearSecrets();
        });
      } catch (e) {
        if (mounted) setState(() => error = englishApiMessage('$e'));
      } finally {
        if (mounted) setState(() => busy = false);
      }
      return;
    }
    if (store.live) {
      FocusManager.instance.primaryFocus?.unfocus();
      var passwordSet = false;
      setState(() {
        busy = true;
        error = null;
      });
      try {
        await store.initialize();
        if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
        if (requestingCode) {
          await store.sendCode(email.text);
          if (!mounted) return;
          setState(() {
            mode = mode == _AuthMode.requestSetup
                ? _AuthMode.setPassword
                : _AuthMode.reset;
          });
          return;
        }
        if (enteringCode) {
          await store.resetPassword(email.text, code.text, password.text);
          if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
          if (mode == _AuthMode.reset) {
            setState(() {
              mode = _AuthMode.resetDone;
              _clearSecrets();
            });
            return;
          }
          passwordSet = true;
        }
        await store.loginEmail(
          email.text,
          password.text,
          nickname: mode == _AuthMode.register
              ? (name.text.trim().isEmpty
                    ? email.text.trim().split('@').first
                    : name.text.trim())
              : null,
          code: mode == _AuthMode.register ? code.text : null,
        );
        if (mounted && ModalRoute.of(context)?.isCurrent == true) {
          Navigator.of(context).pop();
        }
      } catch (e) {
        if (!mounted) return;
        setState(() {
          final message = englishApiMessage('$e');
          if (passwordSet) {
            mode = _AuthMode.login;
            _clearSecrets();
            error =
                'Your password was set. Sign in with your new password. $message';
          } else {
            error = message;
          }
        });
      } finally {
        if (mounted) setState(() => busy = false);
      }
      return;
    }
    if (mode == _AuthMode.register && store.hasAccount(email.text)) {
      setState(
        () => error = tr(
          context,
          'This demo account already exists. Please sign in.',
          '这个演示账号已存在，请直接登录。',
        ),
      );
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      busy = true;
      error = null;
    });
    await Future<void>.delayed(const Duration(milliseconds: 450));
    if (!mounted) return;
    setState(() => busy = false);
    if (mode == _AuthMode.recover) {
      switchMode(_AuthMode.reset);
    } else if (mode == _AuthMode.reset) {
      switchMode(_AuthMode.resetDone);
    } else {
      store.signIn(
        email.text,
        name: mode == _AuthMode.register ? name.text : null,
        register: mode == _AuthMode.register,
      );
      Navigator.of(context).pop();
    }
  }

  Future<void> social(String provider) async {
    if (busy) return;
    final store = AccountScope.of(context);
    if (store.live && provider == 'Google' && supportsGoogleProfile) {
      FocusManager.instance.primaryFocus?.unfocus();
      setState(() {
        busy = googleBusy = true;
        error = null;
      });
      try {
        await store.initialize();
        if (!mounted) return;
        final profile = await requestGoogleProfile(store.api!.client);
        if (!mounted ||
            profile == null ||
            ModalRoute.of(context)?.isCurrent != true) {
          return;
        }
        await store.loginGoogle(profile);
        if (mounted && ModalRoute.of(context)?.isCurrent == true) {
          Navigator.of(context).pop();
        }
      } on ApiException catch (e) {
        if (mounted) setState(() => error = e.toString());
      } catch (_) {
        if (mounted) {
          setState(() => error = 'Google sign-in failed. Please try again.');
        }
      } finally {
        if (mounted) setState(() => busy = googleBusy = false);
      }
      return;
    }
    if (store.live) {
      setState(
        () => error = tr(
          context,
          '$provider sign-in is not configured yet. Please use email.',
          '$provider 登录暂未配置，请先使用邮箱登录。',
        ),
      );
      return;
    }
    final accepted = await showReelDialog<bool>(
      context: context,
      useRootNavigator: false,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xff1d2524),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26)),
        title: Text(
          tr(context, '$provider demo sign-in', '$provider 演示登录'),
          style: type(21, weight: 750, height: 1.2),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Alex Morgan', style: type(18, weight: 650)),
            const SizedBox(height: 7),
            Text(
              'alex.${provider.toLowerCase()}@example.com',
              style: type(12, color: accountMuted, height: 1.4),
            ),
            const SizedBox(height: 18),
            Text(
              tr(
                context,
                'Use this sample profile to preview social sign-in. No connection to $provider is made.',
                '使用示例资料体验社交登录，不会连接 $provider 账号。',
              ),
              style: type(13, color: accountMuted, height: 1.5),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr(context, 'Cancel', '取消')),
          ),
          TextButton(
            key: const ValueKey('social-demo-confirm'),
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr(context, 'Use demo account', '使用演示账号')),
          ),
        ],
      ),
    );
    if (!mounted || accepted != true) return;
    store.signIn(
      'alex.${provider.toLowerCase()}@example.com',
      name: 'Alex Morgan',
      provider: provider,
    );
    Navigator.of(context).pop();
  }

  Widget field(
    String id,
    String label,
    TextEditingController controller, {
    bool secret = false,
    bool emailField = false,
    String? hint,
    String? Function(String?)? validate,
  }) => accountFormField(
    label,
    controller,
    fieldKey: ValueKey('auth-$id'),
    readOnly: busy,
    validate: validate,
    hint: hint,
    obscure: secret ? obscure : null,
    keyboardType: emailField ? TextInputType.emailAddress : TextInputType.text,
    suffixIcon: secret
        ? IconButton(
            tooltip: tr(
              context,
              obscure ? 'Show password' : 'Hide password',
              obscure ? '显示密码' : '隐藏密码',
            ),
            onPressed: () => setState(() => obscure = !obscure),
            icon: Icon(
              obscure
                  ? Icons.visibility_off_outlined
                  : Icons.visibility_outlined,
              color: accountMuted,
              size: 19,
            ),
          )
        : null,
  );

  @override
  Widget build(BuildContext context) => PopScope<void>(
    canPop: mode == _AuthMode.email,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) _backStep();
    },
    child: _buildContent(context),
  );

  Widget _buildContent(BuildContext context) {
    final live = AccountScope.of(context).live;
    final registering = mode == _AuthMode.register;
    final emailMode = mode == _AuthMode.email;
    final title = switch (mode) {
      _AuthMode.email => 'Welcome to Reel Max.',
      _AuthMode.login => tr(context, 'Welcome back.', '欢迎回来。'),
      _AuthMode.register => tr(context, 'Create account', '创建账号'),
      _AuthMode.recover => tr(context, 'Forgot your password?', '忘记密码了？'),
      _AuthMode.requestSetup => tr(context, 'Set up a password', '设置登录密码'),
      _AuthMode.setPassword => tr(context, 'Choose a password', '设置密码'),
      _AuthMode.reset => tr(context, 'Set a new password.', '设置新密码。'),
      _AuthMode.resetDone => tr(context, 'All set.', '设置完成。'),
    };
    final subtitle = switch (mode) {
      _AuthMode.email => 'Enter your email to sign in or create an account.',
      _AuthMode.login => tr(
        context,
        'Sign in and pick up where you left off.',
        '登录账号，继续上次的精彩。',
      ),
      _AuthMode.register => tr(
        context,
        'One account. A world of stories.',
        '一个账号，尽享万千故事。',
      ),
      _AuthMode.requestSetup => tr(
        context,
        'This account doesn’t have a password yet. We’ll send a code to verify your email.',
        '此账号尚未设置密码。我们将发送验证码来验证你的邮箱。',
      ),
      _AuthMode.setPassword => tr(
        context,
        'Enter the code sent to ${email.text.trim()} and set a password to sign in.',
        '请输入发送到 ${email.text.trim()} 的验证码，设置密码后即可登录。',
      ),
      _AuthMode.recover => tr(
        context,
        live
            ? 'Enter your email to receive a reset code.'
            : 'Enter your email to preview password recovery.',
        live ? '输入邮箱，接收重置密码验证码。' : '输入邮箱，体验密码找回流程。',
      ),
      _AuthMode.reset => tr(
        context,
        live
            ? 'Enter the verification code sent to your email.'
            : 'Demo code: 123456. No email was sent.',
        live ? '请输入邮件中的验证码。' : '演示验证码：123456，不会发送真实邮件。',
      ),
      _AuthMode.resetDone => tr(
        context,
        live
            ? 'Your password has been reset. Sign in with your new password.'
            : 'Password reset preview complete. You can now try signing in with sample details.',
        live ? '密码已重置，请使用新密码登录。' : '密码重置演示已完成，现在可以使用示例资料体验登录。',
      ),
    };
    final submitText = switch (mode) {
      _AuthMode.email => 'Continue',
      _AuthMode.login => tr(context, 'Sign in', '登录'),
      _AuthMode.register => tr(context, 'Create account', '注册账号'),
      _AuthMode.requestSetup => tr(context, 'Send verification code', '发送验证码'),
      _AuthMode.setPassword => tr(
        context,
        'Set password and sign in',
        '设置密码并登录',
      ),
      _AuthMode.recover => tr(
        context,
        live ? 'Send reset code' : 'Preview reset code',
        live ? '发送验证码' : '获取演示验证码',
      ),
      _AuthMode.reset => tr(context, 'Reset password', '重置密码'),
      _AuthMode.resetDone => tr(context, 'Back to sign in', '返回登录'),
    };
    final children = <Widget>[
      if (mode == _AuthMode.email && !widget.drawer)
        CinemaBanner(
          title: title,
          label: tr(context, 'YOUR NEXT CHAPTER', '精彩待续'),
          height: 148,
          foregroundPoster: 'history-fashion.png',
          backgroundPoster: 'history-crowd.png',
        )
      else ...[
        const SizedBox(height: 12),
        Text(title, style: type(26, weight: 650, spacing: -.7, height: 1.15)),
      ],
      const SizedBox(height: 14),
      Text(subtitle, style: type(12, color: accountMuted, height: 1.5)),
      const SizedBox(height: 22),
      if (emailMode) ...[
        Row(
          children: [
            for (final provider in ['Google', 'Facebook']) ...[
              if (provider == 'Facebook') const SizedBox(width: 12),
              Expanded(
                child: Pressable(
                  key: ValueKey('auth-${provider.toLowerCase()}'),
                  label: 'Continue with $provider',
                  onTap: busy ? null : () => social(provider),
                  child: Glass(
                    height: 44,
                    variant: GlassVariant.filter,
                    borderOpacity: .27,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        if (provider == 'Google' && googleBusy)
                          const SizedBox.square(
                            dimension: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: ink,
                            ),
                          )
                        else
                          Glyph(provider.toLowerCase(), size: 18),
                        const SizedBox(width: 9),
                        Text(provider, style: type(13, weight: 500)),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 18),
          child: Row(
            children: [
              const Expanded(
                child: Divider(height: 1, color: Color(0x18ffffff)),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Text(
                  tr(context, 'or use email', '或使用邮箱'),
                  style: type(10, color: accountMuted),
                ),
              ),
              const Expanded(
                child: Divider(height: 1, color: Color(0x18ffffff)),
              ),
            ],
          ),
        ),
      ],
      if (mode != _AuthMode.resetDone)
        Form(
          key: form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (registering)
                field('name', 'Name (optional)', name, hint: 'Alex Morgan'),
              if (mode == _AuthMode.login ||
                  registering ||
                  mode == _AuthMode.requestSetup)
                Padding(
                  padding: const EdgeInsets.only(bottom: 18),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          email.text.trim(),
                          style: type(13, weight: 550),
                        ),
                      ),
                      TextButton(
                        key: const ValueKey('auth-change-email'),
                        onPressed: busy
                            ? null
                            : () => switchMode(_AuthMode.email),
                        child: const Text('Change'),
                      ),
                    ],
                  ),
                ),
              if (emailMode || mode == _AuthMode.recover)
                field(
                  'email',
                  tr(context, 'Email address', '邮箱地址'),
                  email,
                  emailField: true,
                  hint: 'alex@example.com',
                  validate: (v) =>
                      !RegExp(
                        r'^[^\s@]+@[^\s@]+\.[^\s@]+$',
                      ).hasMatch(v?.trim() ?? '')
                      ? tr(
                          context,
                          'Enter a valid email address.',
                          '请输入有效的邮箱地址。',
                        )
                      : null,
                ),
              if (enteringCode)
                accountCodeField(
                  code,
                  fieldKey: const ValueKey('auth-code'),
                  readOnly: busy,
                  sending: resending,
                  onSend: live ? _resendCode : null,
                  hint: live ? null : '123456',
                  onChanged: (_) {
                    if (codeResent) setState(() => codeResent = false);
                  },
                  validate: (v) => live
                      ? ((v?.trim().isEmpty ?? true)
                            ? tr(
                                context,
                                'Enter the verification code.',
                                '请输入验证码。',
                              )
                            : null)
                      : v != '123456'
                      ? tr(
                          context,
                          'Use the demo code 123456.',
                          '请输入演示验证码 123456。',
                        )
                      : null,
                ),
              if (codeResent)
                Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      tr(
                        context,
                        'Code sent. Check your inbox.',
                        '验证码已发送，请查收邮件。',
                      ),
                      style: type(12, color: accountMint, height: 1.4),
                    ),
                  ),
                ),
              if (!requestingCode && !emailMode)
                field(
                  'password',
                  tr(
                    context,
                    enteringCode ? 'New password' : 'Password',
                    enteringCode ? '新密码' : '密码',
                  ),
                  password,
                  secret: true,
                  hint: tr(context, '8 or more characters', '至少 8 个字符'),
                  validate: (v) => (v?.length ?? 0) < 8
                      ? tr(
                          context,
                          'Use at least 8 characters.',
                          '密码至少需要 8 个字符。',
                        )
                      : null,
                ),
              if (registering || enteringCode)
                field(
                  'confirm',
                  tr(context, 'Confirm password', '确认密码'),
                  confirm,
                  secret: true,
                  validate: (v) => v != password.text
                      ? tr(
                          context,
                          'The passwords do not match.',
                          '两次输入的密码不一致。',
                        )
                      : null,
                ),
              if (mode == _AuthMode.login)
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    key: const ValueKey('auth-forgot'),
                    onPressed: () => switchMode(_AuthMode.recover),
                    child: Text(
                      tr(context, 'Forgot password?', '忘记密码？'),
                      style: type(12, color: accountMint),
                    ),
                  ),
                ),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: Text(
                    error!,
                    style: type(
                      12,
                      color: const Color(0xffff9b9b),
                      height: 1.4,
                    ),
                  ),
                ),
              const SizedBox(height: 6),
              AccountButton(
                key: const ValueKey('auth-submit'),
                busy: busy && !googleBusy && !resending,
                onTap: googleBusy || resending ? null : submit,
                text: submitText,
              ),
            ],
          ),
        ),
      if (mode == _AuthMode.resetDone)
        AccountButton(
          key: const ValueKey('auth-reset-done'),
          text: submitText,
          onTap: () => switchMode(_AuthMode.email),
        ),
      if (mode == _AuthMode.login || registering)
        Center(
          child: TextButton(
            key: const ValueKey('auth-switch'),
            onPressed: busy ? null : () => switchMode(_AuthMode.email),
            child: Text(
              tr(context, 'Use a different email'),
              style: type(12, color: accountMint, height: 1.4),
            ),
          ),
        ),
      demoNote(context),
    ];
    if (!widget.drawer) {
      return AccountFrame(
        key: ValueKey(mode),
        title: 'Reel Max',
        scrollKey: const ValueKey('auth-scroll'),
        children: children,
      );
    }
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Container(
        key: const ValueKey('login-drawer'),
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .88,
        ),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          border: Border.all(color: const Color(0x26ffffff)),
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xff222b26), Color(0xff101513)],
          ),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                margin: const EdgeInsets.only(top: 10, bottom: 12),
                width: 34,
                height: 4,
                decoration: BoxDecoration(
                  color: const Color(0x66ffffff),
                  borderRadius: BorderRadius.circular(99),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Row(
                  children: [
                    if (mode != _AuthMode.email) ...[
                      CircleControl(
                        label: tr(context, 'Back', '返回'),
                        size: 34,
                        onTap: busy ? null : _backStep,
                        child: const Icon(Icons.chevron_left_rounded, size: 21),
                      ),
                      const SizedBox(width: 12),
                    ],
                    Expanded(
                      child: Text(
                        'Reel Max',
                        style: type(22, weight: 800, slant: -8, spacing: -.8),
                      ),
                    ),
                    CircleControl(
                      label: tr(context, 'Close', '关闭'),
                      size: 34,
                      onTap: () => Navigator.of(context).pop(),
                      child: const Icon(Icons.close_rounded, size: 19),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Flexible(
                child: AnimatedSize(
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : motion,
                  alignment: Alignment.topCenter,
                  curve: Curves.easeOutCubic,
                  child: SingleChildScrollView(
                    key: const ValueKey('auth-scroll'),
                    padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
                    child: TweenAnimationBuilder<double>(
                      key: ValueKey(mode),
                      tween: Tween(begin: 0, end: 1),
                      duration: MediaQuery.disableAnimationsOf(context)
                          ? Duration.zero
                          : motion,
                      curve: Curves.easeOutCubic,
                      builder: (_, t, child) => Transform.translate(
                        offset: Offset(0, 24 * (1 - t)),
                        child: Opacity(opacity: t, child: child),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: children,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
