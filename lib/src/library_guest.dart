import 'package:flutter/material.dart';
import 'account_ui.dart';
import 'design.dart';
import 'localization.dart';

final _titleStyle = poppins(20, weight: FontWeight.w700, height: 1.25);
final _hintStyle = poppins(13, color: accountMuted, height: 1.5);

/// Fits the area between the library tabs and the floating navigation bar.
class LibraryStatus extends StatelessWidget {
  const LibraryStatus({
    super.key,
    this.loading = false,
    this.liked = false,
    this.history = false,
    this.error,
    this.retry,
  });
  final bool loading, liked, history;
  final String? error;
  final VoidCallback? retry;

  @override
  Widget build(BuildContext context) {
    final failed = !loading && error != null;
    final (icon, title, hint) = switch ((loading, failed, history, liked)) {
      (true, _, _, _) => (
        '',
        tr(context, 'Getting your stories…', '正在整理你的故事…'),
        tr(context, 'Your list will be ready in a moment.', '稍等片刻，马上就好。'),
      ),
      (_, true, _, _) => (
        '',
        tr(context, 'Couldn’t load your list', '暂时无法加载清单'),
        tr(context, 'Please try again in a moment.', '请稍后重试。'),
      ),
      (_, _, true, _) => (
        'list-history',
        tr(context, 'No watch history yet', '暂无观看记录'),
        tr(context, 'Stories you watch will appear here.', '看过的短剧会出现在这里。'),
      ),
      (_, _, _, true) => (
        'player-heart',
        tr(context, 'No liked stories yet', '暂无喜欢的短剧'),
        tr(context, 'Tap the heart to like a story.', '轻点爱心，标记喜欢的短剧。'),
      ),
      _ => (
        'player-bookmark',
        tr(context, 'No saved stories yet', '暂无收藏'),
        tr(context, 'Tap the bookmark to save a story.', '轻点书签，收藏想看的短剧。'),
      ),
    };
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: AccountStatusContent(
          key: const ValueKey('library-status-content'),
          titleStyle: _titleStyle,
          hintStyle: _hintStyle,
          icon: icon,
          title: title,
          hint: hint,
          loading: loading,
          retry: failed ? retry : null,
        ),
      ),
    );
  }
}

class LibraryGuest extends StatelessWidget {
  const LibraryGuest({super.key, required this.liked, required this.onSignIn});
  final bool liked;
  final VoidCallback onSignIn;

  @override
  Widget build(BuildContext context) {
    final accent = liked ? const Color(0xffeeaab8) : accountGold;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Center(
              child: SizedBox(
                width: 268,
                height: 212,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Container(
                      width: 248,
                      height: 200,
                      decoration: BoxDecoration(
                        gradient: RadialGradient(
                          colors: [
                            accent.withValues(alpha: .12),
                            Colors.transparent,
                          ],
                        ),
                      ),
                    ),
                    Transform.translate(
                      offset: const Offset(-57, 9),
                      child: Transform.rotate(
                        angle: -.19,
                        child: Glass(
                          width: 91,
                          height: 128,
                          radius: 18,
                          borderOpacity: .1,
                          child: const Center(
                            child: Icon(
                              Icons.play_arrow_rounded,
                              size: 28,
                              color: Color(0x36ffffff),
                            ),
                          ),
                        ),
                      ),
                    ),
                    Transform.translate(
                      offset: const Offset(57, 9),
                      child: Transform.rotate(
                        angle: .19,
                        child: Glass(
                          width: 91,
                          height: 128,
                          radius: 18,
                          borderOpacity: .1,
                          child: const Center(
                            child: Icon(
                              Icons.play_arrow_rounded,
                              size: 28,
                              color: Color(0x36ffffff),
                            ),
                          ),
                        ),
                      ),
                    ),
                    Glass(
                      width: 106,
                      height: 148,
                      radius: 22,
                      borderOpacity: .28,
                      child: Center(
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 240),
                          child: Glyph(
                            liked ? 'player-heart' : 'player-bookmark',
                            key: ValueKey(liked),
                            size: 42,
                            color: accent,
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      bottom: 8,
                      child: Container(
                        width: 32,
                        height: 2,
                        decoration: BoxDecoration(
                          color: accent.withValues(alpha: .45),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Center(
              child: Text(
                tr(
                  context,
                  liked
                      ? 'Keep your favorites close.'
                      : 'Your next favorite, saved.',
                  liked ? '喜欢的故事，随时重温' : '收藏好故事，留给下一次',
                ),
                textAlign: TextAlign.center,
                style: _titleStyle,
              ),
            ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Center(
                child: Text(
                  tr(
                    context,
                    liked
                        ? 'Sign in to find the stories you love,\nall in one place.'
                        : 'Sign in to save your favorite stories\nand come back whenever you like.',
                    liked
                        ? '登录后，把喜欢的短剧留在这里，\n随时回来重温。'
                        : '登录后收藏心动的短剧，\n想看的时候，随时回来。',
                  ),
                  textAlign: TextAlign.center,
                  style: _hintStyle,
                ),
              ),
            ),
            const SizedBox(height: 22),
            Center(
              child: SizedBox(
                width: 216,
                child: AccountButton(
                  text: tr(context, 'Sign in / Create account', '登录 / 注册'),
                  onTap: onSignIn,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
