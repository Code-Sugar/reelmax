import 'package:flutter/material.dart';
import 'design.dart';
import 'localization.dart';
import 'account_state.dart';

const accountGold = Color(0xffe3c78d);
const accountMint = Color(0xffd5e0d9);
const accountMuted = Color(0xffa0a4a2);
const accountDanger = Color(0xffff9e98);

String numberText(int number) => number.toString().replaceAllMapped(
  RegExp(r'(\d)(?=(\d{3})+(?!\d))'),
  (m) => '${m[1]},',
);
String dateText(DateTime date) =>
    '${date.year}.${date.month.toString().padLeft(2, '0')}.${date.day.toString().padLeft(2, '0')}';

class AccountStatusContent extends StatelessWidget {
  const AccountStatusContent({
    super.key,
    required this.icon,
    required this.title,
    required this.hint,
    this.titleStyle,
    this.hintStyle,
    this.loading = false,
    this.retry,
  });

  final String icon, title, hint;
  final TextStyle? titleStyle, hintStyle;
  final bool loading;
  final VoidCallback? retry;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 104,
        height: 104,
        alignment: Alignment.center,
        decoration: const BoxDecoration(
          gradient: RadialGradient(
            colors: [Color(0x1a9dddc7), Color(0x009dddc7)],
          ),
        ),
        child: loading
            ? const SizedBox.square(
                dimension: 26,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: accountMint,
                ),
              )
            : retry != null
            ? const Icon(Icons.refresh_rounded, size: 44, color: accountMint)
            : ShaderMask(
                blendMode: BlendMode.srcIn,
                shaderCallback: (bounds) => const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(0xffeef7f4), Color(0xff8ba69e)],
                ).createShader(bounds),
                child: Glyph(icon, size: 62),
              ),
      ),
      const SizedBox(height: 4),
      Text(
        title,
        textAlign: TextAlign.center,
        style: titleStyle ?? type(18, weight: 650, height: 1.25, spacing: -.35),
      ),
      const SizedBox(height: 7),
      Text(
        hint,
        textAlign: TextAlign.center,
        style: hintStyle ?? type(13, color: accountMuted, height: 1.45),
      ),
      if (retry != null) ...[
        const SizedBox(height: 24),
        SizedBox(
          width: 160,
          child: AccountButton(
            text: tr(context, 'Try again', '重试'),
            onTap: retry,
            secondary: true,
          ),
        ),
      ],
    ],
  );
}

/// Account screens share the catalogue's charcoal/olive backdrop and glass.
class AccountFrame extends StatelessWidget {
  const AccountFrame({
    super.key,
    required this.title,
    required this.children,
    this.back = true,
    this.trailing,
    this.footer,
    this.tabPage = false,
    this.entrance,
    this.scrollKey,
    this.scrollController,
    this.body,
    this.bodyPadding,
  });
  final String title;
  final List<Widget> children;
  final bool back, tabPage;
  final Animation<double>? entrance;
  final Widget? trailing, footer;
  final Key? scrollKey;
  final ScrollController? scrollController;
  final Widget? body;
  final EdgeInsets? bodyPadding;

  // Keep long histories on a bounded number of animated layers.
  List<Widget> _sections() {
    final sections = <Widget>[];
    var step = 1;
    for (var i = 0; i < children.length; i++) {
      final child = children[i];
      if (child is SizedBox && child.child == null) {
        sections.add(child);
      } else if (step < 3) {
        sections.add(
          Entrance(
            key: ValueKey((step, child.runtimeType)),
            step: step++,
            progress: entrance,
            child: child,
          ),
        );
      } else {
        sections.add(
          Entrance(
            key: ValueKey((step, child.runtimeType)),
            step: step,
            progress: entrance,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: children.sublist(i),
            ),
          ),
        );
        break;
      }
    }
    return sections;
  }

  @override
  Widget build(BuildContext context) => Material(
    color: canvasColor,
    child: DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color(0xff111612),
            Color(0xff1b211c),
            Color(0xff111312),
            Color(0xff0c0d0d),
          ],
          stops: [0, .28, .62, 1],
        ),
      ),
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(20, pageTop(context), 20, 16),
              child: SizedBox(
                height: 40,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 44),
                      child: Entrance(
                        step: 0,
                        progress: entrance,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth: MediaQuery.sizeOf(context).width,
                            ),
                            child: Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: title == 'Reel Max'
                                  ? type(
                                      24,
                                      weight: 800,
                                      slant: -8,
                                      spacing: -1.08,
                                    )
                                  : type(18, weight: 600, spacing: -.4),
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (back)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: CircleControl(
                          label: tr(context, 'Back', '返回'),
                          size: 38,
                          onTap: () => Navigator.of(context).maybePop(),
                          child: const Glyph('detail-back', size: 23),
                        ),
                      ),
                    if (trailing != null)
                      Align(alignment: Alignment.centerRight, child: trailing!),
                  ],
                ),
              ),
            ),
            Expanded(
              child: body != null
                  ? Padding(
                      padding:
                          bodyPadding ??
                          EdgeInsets.fromLTRB(
                            24,
                            8,
                            24,
                            tabPage
                                ? 112
                                : 28 + MediaQuery.paddingOf(context).bottom,
                          ),
                      child: Entrance(
                        step: 1,
                        progress: entrance,
                        child: body!,
                      ),
                    )
                  : SingleChildScrollView(
                      key: scrollKey,
                      controller: scrollController,
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      padding: EdgeInsets.fromLTRB(
                        24,
                        8,
                        24,
                        tabPage
                            ? 112
                            : 28 + MediaQuery.paddingOf(context).bottom,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: _sections(),
                      ),
                    ),
            ),
            if (footer != null)
              Container(
                decoration: const BoxDecoration(
                  color: Color(0xf20f1210),
                  border: Border(top: BorderSide(color: Color(0x14ffffff))),
                ),
                padding: EdgeInsets.fromLTRB(
                  24,
                  16,
                  24,
                  18 + MediaQuery.paddingOf(context).bottom,
                ),
                child: Entrance(step: 4, progress: entrance, child: footer!),
              ),
          ],
        ),
      ),
    ),
  );
}

/// Quiet data surfaces leave reflective glass to the controls.
class AccountCard extends StatelessWidget {
  const AccountCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(20),
    this.backgroundColor,
    this.gradient,
  });
  final Widget child;
  final EdgeInsets padding;
  final Color? backgroundColor;
  final Gradient? gradient;
  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: padding,
    decoration: BoxDecoration(
      color: backgroundColor,
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: const Color(0x20ffffff)),
      gradient:
          gradient ??
          (backgroundColor == null
              ? const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(0x12ffffff), Color(0x03ffffff)],
                )
              : null),
    ),
    child: child,
  );
}

Widget accountFormField(
  String label,
  TextEditingController controller, {
  Key? fieldKey,
  required bool readOnly,
  TextInputType keyboardType = TextInputType.text,
  TextInputAction textInputAction = TextInputAction.next,
  Iterable<String>? autofillHints,
  String? hint,
  bool? obscure,
  Widget? suffixIcon,
  FormFieldValidator<String>? validate,
  ValueChanged<String>? onChanged,
}) {
  final outline = OutlineInputBorder(
    borderRadius: BorderRadius.circular(12),
    borderSide: const BorderSide(color: Color(0x24ffffff)),
  );
  return Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: type(12, weight: 600, color: const Color(0xffb6c0bc)),
        ),
        const SizedBox(height: 8),
        Semantics(
          label: label,
          child: TextFormField(
            key: fieldKey,
            controller: controller,
            readOnly: readOnly,
            validator: validate,
            onChanged: onChanged,
            obscureText: obscure ?? false,
            autocorrect:
                obscure == null && keyboardType != TextInputType.emailAddress,
            enableSuggestions: obscure == null,
            keyboardType: keyboardType,
            textInputAction: textInputAction,
            autofillHints: autofillHints,
            // Use the insets to optically center Commissioner's lowercase letters.
            textAlignVertical: TextAlignVertical.top,
            style: type(15, height: 1.3),
            scrollPadding: const EdgeInsets.all(90),
            decoration: InputDecoration(
              filled: true,
              fillColor: const Color(0x08ffffff),
              hintText: hint,
              hintStyle: type(14, color: const Color(0xff828982)),
              contentPadding: const EdgeInsets.fromLTRB(17, 13, 17, 17),
              border: outline,
              enabledBorder: outline,
              focusedBorder: outline.copyWith(
                borderSide: const BorderSide(color: accountMint),
              ),
              errorMaxLines: 2,
              errorStyle: type(11, height: 1.3, color: const Color(0xffff9b9b)),
              suffixIcon: suffixIcon,
            ),
          ),
        ),
      ],
    ),
  );
}

Widget accountCodeField(
  TextEditingController code, {
  Key? fieldKey,
  required bool readOnly,
  required bool sending,
  required VoidCallback? onSend,
  bool resend = true,
  String? hint,
  TextInputAction textInputAction = TextInputAction.next,
  FormFieldValidator<String>? validate,
  ValueChanged<String>? onChanged,
}) => LayoutBuilder(
  builder: (context, constraints) {
    final inline =
        constraints.maxWidth >=
        64 + MediaQuery.textScalerOf(context).scale(150);
    final sendCode = TextButton(
      onPressed: readOnly ? null : onSend,
      style: TextButton.styleFrom(
        foregroundColor: accountMint,
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 2),
        textStyle: type(13, weight: 600, height: 1.3),
      ),
      child: sending
          ? const SizedBox.square(
              dimension: 16,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: accountMint,
              ),
            )
          : Text(
              resend
                  ? tr(context, 'Resend', '重新发送')
                  : tr(context, 'Send code', '发送验证码'),
            ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        accountFormField(
          tr(context, 'Verification code', '验证码'),
          code,
          fieldKey: fieldKey,
          readOnly: readOnly,
          keyboardType: TextInputType.number,
          textInputAction: textInputAction,
          autofillHints: const [AutofillHints.oneTimeCode],
          hint: hint,
          validate: validate,
          onChanged: onChanged,
          suffixIcon: onSend != null && inline
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(
                      height: 20,
                      child: VerticalDivider(
                        width: 1,
                        color: Color(0x30ffffff),
                      ),
                    ),
                    sendCode,
                  ],
                )
              : null,
        ),
        if (onSend != null && !inline) sendCode,
      ],
    );
  },
);

class AccountButton extends StatelessWidget {
  const AccountButton({
    super.key,
    required this.text,
    required this.onTap,
    this.secondary = false,
    this.busy = false,
    this.animateLabel = false,
  });
  final String text;
  final VoidCallback? onTap;
  final bool secondary, busy, animateLabel;

  Widget _label(BuildContext context) {
    final label = Text(
      text,
      key: animateLabel ? ValueKey(text) : null,
      textAlign: TextAlign.center,
      style: type(14, weight: 650, color: secondary ? ink : canvasColor),
    );
    if (!animateLabel || MediaQuery.disableAnimationsOf(context)) return label;
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 220),
      switchInCurve: arrive,
      // Keep only the latest price visible, even during rapid selections.
      layoutBuilder: (current, _) => current!,
      transitionBuilder: (child, progress) => SlideTransition(
        position: Tween(
          begin: const Offset(0, .3),
          end: Offset.zero,
        ).animate(progress),
        child: FadeTransition(
          opacity: Tween(begin: .6, end: 1.0).animate(progress),
          child: child,
        ),
      ),
      child: label,
    );
  }

  @override
  Widget build(BuildContext context) => Pressable(
    label: text,
    onTap: busy ? null : onTap,
    child: AnimatedOpacity(
      opacity: onTap == null && !busy ? .4 : 1,
      duration: motion,
      child: Glass(
        height: 50,
        width: double.infinity,
        variant: secondary ? GlassVariant.control : GlassVariant.play,
        borderOpacity: .28,
        child: Center(
          child: busy
              ? SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: secondary ? ink : canvasColor,
                  ),
                )
              : _label(context),
        ),
      ),
    ),
  );
}

Future<bool?> showAccountConfirmation(
  BuildContext context, {
  required String keyPrefix,
  required String title,
  required String message,
  required String cancelText,
  required String confirmText,
}) => showReelDialog<bool>(
  context: context,
  builder: (context) => AlertDialog(
    backgroundColor: const Color(0xff191f1c),
    constraints: const BoxConstraints.tightFor(width: 352),
    insetPadding: const EdgeInsets.all(20),
    scrollable: true,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(28),
      side: const BorderSide(color: Color(0x24ffffff)),
    ),
    titlePadding: const EdgeInsets.fromLTRB(24, 28, 24, 0),
    title: Text(
      title,
      textAlign: TextAlign.center,
      style: type(22, weight: 650, height: 1.2),
    ),
    contentPadding: const EdgeInsets.fromLTRB(24, 10, 24, 24),
    content: Text(
      message,
      textAlign: TextAlign.center,
      style: type(14, color: accountMuted, height: 1.5),
    ),
    actionsPadding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
    actions: [
      SizedBox(
        height: (MediaQuery.textScalerOf(context).scale(14) * 2 + 20).clamp(
          50.0,
          double.infinity,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: AccountButton(
                key: ValueKey('$keyPrefix-cancel'),
                text: cancelText,
                secondary: true,
                onTap: () => Navigator.pop(context, false),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: AccountButton(
                key: ValueKey('$keyPrefix-confirm'),
                text: confirmText,
                onTap: () => Navigator.pop(context, true),
              ),
            ),
          ],
        ),
      ),
    ],
  ),
);

class AccountRow extends StatelessWidget {
  const AccountRow({
    super.key,
    required this.icon,
    required this.title,
    required this.onTap,
    this.subtitle,
    this.trailing,
    this.color,
    this.showChevron = true,
  });
  final String icon, title;
  final String? subtitle, trailing;
  final VoidCallback onTap;
  final Color? color;
  final bool showChevron;
  @override
  Widget build(BuildContext context) => Pressable(
    label: title,
    onTap: onTap,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 18),
      child: Row(
        children: [
          Glyph(icon, color: color ?? const Color(0xffd4d8d4), size: 22),
          const SizedBox(width: 15),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: type(
                    14,
                    weight: 500,
                    height: 1.3,
                    color: color ?? ink,
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 5),
                  Text(
                    subtitle!,
                    style: type(11, color: accountMuted, height: 1.3),
                  ),
                ],
              ],
            ),
          ),
          if (trailing != null)
            Text(trailing!, style: type(12, color: accountMuted)),
          if (showChevron) ...[
            const SizedBox(width: 9),
            const Icon(Icons.chevron_right, size: 18, color: accountMuted),
          ],
        ],
      ),
    ),
  );
}

class AccountSegments extends StatelessWidget {
  const AccountSegments({
    super.key,
    required this.labels,
    required this.selected,
    required this.onChanged,
    this.slideIndicator = false,
  });
  final List<String> labels;
  final int selected;
  final bool slideIndicator;
  final ValueChanged<int> onChanged;
  @override
  Widget build(BuildContext context) {
    final style = type(18, weight: 650, spacing: -.5);
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : motion;
    const gap = 24.0;
    final row = Row(
      children: [
        for (var i = 0; i < labels.length; i++) ...[
          if (i > 0) const SizedBox(width: gap),
          Pressable(
            label: labels[i],
            selected: selected == i,
            onTap: () => onChanged(i),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedDefaultTextStyle(
                  duration: slideIndicator ? duration : Duration.zero,
                  curve: Curves.easeOutCubic,
                  style: style.copyWith(
                    color: selected == i ? ink : const Color(0xff777d78),
                  ),
                  child: Text(labels[i], maxLines: 1, softWrap: false),
                ),
                SizedBox(height: slideIndicator ? 12 : 10),
                if (!slideIndicator)
                  AnimatedContainer(
                    duration: duration,
                    width: 18,
                    height: 2,
                    decoration: BoxDecoration(
                      color: selected == i ? ink : Colors.transparent,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
    if (!slideIndicator || selected < 0 || selected >= labels.length) {
      return SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: row,
      );
    }
    final painter = TextPainter(
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    );
    double center = selected * gap;
    for (var i = 0; i <= selected; i++) {
      painter.text = TextSpan(text: labels[i], style: style);
      painter.layout();
      center += painter.width * (i == selected ? .5 : 1);
    }
    painter.dispose();
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Stack(
        children: [
          row,
          AnimatedPositionedDirectional(
            start: center - 9,
            bottom: 0,
            duration: duration,
            curve: Curves.easeOutCubic,
            child: IgnorePointer(
              child: Container(
                key: const ValueKey('account-segment-indicator'),
                width: 18,
                height: 2,
                decoration: BoxDecoration(
                  color: ink,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class CoinMark extends StatelessWidget {
  const CoinMark({super.key, this.size = 40});
  final double size;
  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      gradient: const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xffe1d2ad), Color(0xff9d8554)],
      ),
      border: Border.all(color: const Color(0xffeadcb9)),
    ),
    child: Icon(
      Icons.play_arrow_rounded,
      size: size * .55,
      color: const Color(0xff625235),
    ),
  );
}

/// Reuse catalogue artwork throughout the account journey.
class CinemaBanner extends StatelessWidget {
  const CinemaBanner({
    super.key,
    required this.title,
    this.subtitle,
    this.action,
    this.label = 'REEL MAX PLUS',
    this.height = 182,
    this.foregroundPoster = 'poster-steve.png',
    this.backgroundPoster = 'poster-love-scout.png',
  });
  final String title, label, foregroundPoster, backgroundPoster;
  final String? subtitle;
  final Widget? action;
  final double height;
  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(22),
    child: SizedBox(
      height: height,
      width: double.infinity,
      child: Stack(
        fit: StackFit.expand,
        children: [
          const ColoredBox(color: Color(0xff101711)),
          LayoutBuilder(
            builder: (context, box) => Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned(
                  right: -28,
                  top: -15,
                  width: box.maxWidth * .36,
                  height: height + 42,
                  child: Transform.rotate(
                    angle: .14,
                    child: Art(backgroundPoster, radius: 10),
                  ),
                ),
                Positioned(
                  right: box.maxWidth * .24,
                  top: 16,
                  width: box.maxWidth * .31,
                  height: height + 25,
                  child: Transform.rotate(
                    angle: .14,
                    child: Art(foregroundPoster, radius: 10),
                  ),
                ),
              ],
            ),
          ),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  Color(0xff151d17),
                  Color(0xef151d17),
                  Color(0x73151d17),
                  Color(0x10151d17),
                ],
                stops: [0, .32, .64, 1],
              ),
            ),
          ),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0x00ffffff), Color(0x99070b08)],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  label,
                  style: type(
                    9,
                    weight: 600,
                    spacing: 1.6,
                    color: const Color(0xffc9d0c5),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  title,
                  style: type(26, weight: 650, height: 1.08, spacing: -.8),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    subtitle!,
                    style: type(
                      11,
                      color: const Color(0xffc3c8bf),
                      height: 1.4,
                    ),
                  ),
                ],
                if (action != null) ...[const SizedBox(height: 16), action!],
              ],
            ),
          ),
          IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: const Color(0x24ffffff)),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

Widget accountLabel(String text) => Padding(
  padding: const EdgeInsets.only(top: 25, bottom: 14),
  child: Text(
    text,
    style: type(11, weight: 500, color: accountMuted, spacing: .6),
  ),
);

Widget demoNote(BuildContext context) => AccountScope.of(context).live
    ? const SizedBox.shrink()
    : Padding(
        padding: const EdgeInsets.only(top: 18),
        child: Center(
          child: Text(
            tr(
              context,
              'Demo preview · No real account or payment is created.',
              '演示预览 · 不创建真实账号，不产生真实扣款。',
            ),
            style: type(10, color: accountMuted, height: 1.5),
            textAlign: TextAlign.center,
          ),
        ),
      );
