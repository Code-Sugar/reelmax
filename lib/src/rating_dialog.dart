import 'package:flutter/material.dart';
import 'account_ui.dart';
import 'api.dart';
import 'auth.dart' show requireAccount;
import 'design.dart';

class RatingDialog extends StatefulWidget {
  const RatingDialog({super.key, required this.title, required this.onSubmit});

  final String title;
  final Future<void> Function(int stars)? onSubmit;

  @override
  State<RatingDialog> createState() => _RatingDialogState();
}

class _RatingDialogState extends State<RatingDialog> {
  int stars = 5;
  bool saving = false;
  String? error;

  Future<void> save() async {
    if (saving) return;
    setState(() {
      saving = true;
      error = null;
    });
    try {
      await widget.onSubmit?.call(stars);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      if (e is ApiException && e.code == 401) {
        setState(() => saving = false);
        final signedIn = await requireAccount(context);
        if (mounted && !signedIn) Navigator.pop(context);
        return;
      }
      setState(() {
        saving = false;
        error = e is ApiException
            ? e.toString()
            : 'Couldn’t submit your rating. Try again.';
      });
    }
  }

  Widget _star(BuildContext context, bool filled) {
    final size = filled ? 36.0 : 32.0;
    return AnimatedContainer(
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 200),
      curve: filled ? Curves.easeOutBack : Curves.easeOutCubic,
      width: size,
      height: size,
      decoration: ShapeDecoration(
        shape: StarBorder(
          innerRadiusRatio: .51,
          pointRounding: .32,
          valleyRounding: .20,
          side: filled
              ? const BorderSide(color: Color(0xcceefff8), width: .8)
              : const BorderSide(color: Color(0xff85968f), width: 1.6),
        ),
        gradient: LinearGradient(
          begin: const Alignment(-.65, -.8),
          end: const Alignment(.55, .95),
          colors: filled
              ? const [
                  Colors.white,
                  Color(0xffedf9f5),
                  accountMint,
                  Color(0xff9fb9b2),
                  Color(0xfff1fff9),
                ]
              : const [Color(0x20d5e0d9), Color(0x04d5e0d9)],
          stops: filled ? const [0, .29, .49, .76, .96] : null,
        ),
        shadows: filled
            ? const [BoxShadow(color: Color(0x33b9f5df), blurRadius: 10)]
            : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => PopScope<bool>(
    canPop: !saving,
    child: AlertDialog(
      backgroundColor: const Color(0xff191f1c),
      constraints: const BoxConstraints.tightFor(width: 312),
      insetPadding: const EdgeInsets.all(20),
      scrollable: true,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(28),
        side: const BorderSide(color: Color(0x24ffffff)),
      ),
      titlePadding: const EdgeInsets.fromLTRB(22, 26, 22, 0),
      title: Text(
        'Rate this series',
        textAlign: TextAlign.center,
        style: type(22, weight: 650, height: 1.2),
      ),
      contentPadding: const EdgeInsets.fromLTRB(20, 8, 20, 22),
      content: Column(
        children: [
          Text(
            widget.title,
            textAlign: TextAlign.center,
            style: type(14, color: accountMuted, height: 1.35),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              for (var i = 1; i <= 5; i++)
                Expanded(
                  child: Pressable(
                    key: ValueKey('rating-star-$i'),
                    label: i == 1 ? '1 star' : '$i stars',
                    selected: stars == i,
                    onTap: saving
                        ? null
                        : () => setState(() {
                            stars = i;
                            error = null;
                          }),
                    child: SizedBox(
                      height: 52,
                      child: Center(child: _star(context, i <= stars)),
                    ),
                  ),
                ),
            ],
          ),
          if (error != null) ...[
            const SizedBox(height: 10),
            Text(
              error!,
              textAlign: TextAlign.center,
              style: type(12, color: const Color(0xffff9e98), height: 1.4),
            ),
          ],
        ],
      ),
      actionsPadding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      actions: [
        Row(
          children: [
            Expanded(
              child: AccountButton(
                text: 'Cancel',
                secondary: true,
                onTap: saving ? null : () => Navigator.pop(context),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: AccountButton(text: 'Save', busy: saving, onTap: save),
            ),
          ],
        ),
      ],
    ),
  );
}
