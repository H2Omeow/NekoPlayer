import 'package:flutter/material.dart';

import '../../cloud/cloud_files_client.dart';
import '../../domain/social.dart';
import '../../i18n/tr.dart';
import '../../social_controller.dart';
import '../neko_theme.dart';
import '../social/social_widgets.dart';

const _red = Color(0xFFC4281E);
const _deep = Color(0xFFA31D15);
const _gold = Color(0xFFFFC24B);
const _cream = Color(0xFFFFE2B0);

/// 新年红包：先是一个没拆的红包，点开才看到礼物。礼物到没到手只看服务器怎么说。
class RedEnvelopeDialog extends StatefulWidget {
  const RedEnvelopeDialog({
    super.key,
    required this.year,
    required this.social,
    required this.loadCards,
    required this.onOpened,
    required this.onLogin,
    required this.onProfile,
    required this.onCloud,
  });

  final int year;
  final SocialController social;
  final Future<CloudState> Function() loadCards;
  final VoidCallback onOpened;
  final VoidCallback onLogin;
  final VoidCallback onProfile;
  final VoidCallback onCloud;

  @override
  State<RedEnvelopeDialog> createState() => _RedEnvelopeDialogState();
}

class _RedEnvelopeDialogState extends State<RedEnvelopeDialog> {
  bool opened = false;
  CloudState? cards;
  CloudException? trouble;

  bool get signedIn => widget.social.userId.isNotEmpty;

  void open() {
    setState(() => opened = true);
    // 没登录的还没领到，下次还能拆
    if (!signedIn) return;
    widget.onOpened();
    loadCards();
  }

  Future<void> loadCards() async {
    try {
      final result = await widget.loadCards();
      if (mounted) setState(() => cards = result);
    } on CloudException catch (error) {
      if (mounted) setState(() => trouble = error);
    } catch (_) {
      if (mounted) setState(() => trouble = const CloudException(0, ''));
    }
  }

  void leave(VoidCallback next) {
    Navigator.pop(context);
    next();
  }

  @override
  Widget build(BuildContext context) => opened ? gifts(context) : sealed(context);

  Widget sealed(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      child: SizedBox(
        width: 300,
        height: 400,
        child: Semantics(
          button: true,
          label: tr('拆开红包'),
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              onTap: open,
              child: CustomPaint(
                painter: const _EnvelopePainter(),
                child: Stack(
                  children: [
                    Align(
                      alignment: const Alignment(0, .02),
                      child: Container(
                        width: 84,
                        height: 84,
                        alignment: Alignment.center,
                        decoration: const BoxDecoration(color: _gold, shape: BoxShape.circle),
                        child: Text(
                          tr('拆'),
                          style: text.headlineMedium?.copyWith(color: _deep, fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                    Align(
                      alignment: const Alignment(0, .68),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: NekoSpace.lg),
                        child: Text(
                          tr('{year} 年新年红包', {'year': widget.year}),
                          textAlign: TextAlign.center,
                          style: text.titleLarge?.copyWith(color: _cream),
                        ),
                      ),
                    ),
                    Positioned(
                      top: NekoSpace.xs,
                      right: NekoSpace.xs,
                      child: IconButton(
                        tooltip: tr('关闭'),
                        color: _cream,
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget gifts(BuildContext context) {
    final frame = 'newyear${widget.year}';
    return AlertDialog(
      title: Text(tr('{year} 年新年红包', {'year': widget.year})),
      scrollable: true,
      contentPadding: const EdgeInsets.fromLTRB(NekoSpace.xl, NekoSpace.md, NekoSpace.xl, NekoSpace.sm),
      content: SizedBox(
        width: 440,
        child: ListenableBuilder(
          listenable: widget.social,
          builder: (context, _) {
            final owned = widget.social.frames.contains(frame);
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _Gift(
                  picture: SocialAvatar(profile: const SocialProfile(id: ''), size: 40, frame: frame),
                  title: tr('元旦头像框'),
                  about: tr('戴在头像外面，别人也看得到。想换想摘，都在「我的主页」。'),
                  state: !signedIn || owned ? null : tr('还没有送到，过一会儿再来看看'),
                  onOpen: signedIn && owned ? () => leave(widget.onProfile) : null,
                ),
                _Gift(
                  picture: const _Card(Icons.bolt_rounded),
                  title: tr('5 小时重置卡'),
                  about: tr('用掉以后，5 小时的下载额度马上回满。在云存储的「额度」里用。'),
                  state: cardState('five'),
                  busy: waiting,
                  onOpen: cardAction,
                ),
                _Gift(
                  picture: const _Card(Icons.calendar_month_rounded),
                  title: tr('每周重置卡'),
                  about: tr('用掉以后，一周的下载额度马上回满。在云存储的「额度」里用。'),
                  state: cardState('week'),
                  busy: waiting,
                  onOpen: cardAction,
                ),
              ],
            );
          },
        ),
      ),
      actions: signedIn
          ? [FilledButton(onPressed: () => Navigator.pop(context), child: Text(tr('收下了')))]
          : [
              Text(tr('登录后可以领')),
              FilledButton(onPressed: () => leave(widget.onLogin), child: Text(tr('登录'))),
            ],
      actionsAlignment: signedIn ? null : MainAxisAlignment.spaceBetween,
    );
  }

  bool get waiting => signedIn && cards == null && trouble == null;

  /// 没到手的要说清楚；到手了就不用多说。
  String? cardState(String kind) {
    if (!signedIn || waiting) return null;
    if (trouble case final trouble?) {
      return trouble.needSkland ? tr('开通云存储后就有') : tr('现在看不到有没有送到，过一会儿去云存储里看看');
    }
    if (cards!.gifts.contains(kind)) return null;
    return switch (cards!.received) {
      null => tr('已经用掉了，或者还没有送到'),
      final received when received.contains('newyear${widget.year}') => tr('已经用掉了'),
      _ => tr('还没有送到，过一会儿再来看看'),
    };
  }

  VoidCallback? get cardAction => signedIn && !waiting ? () => leave(widget.onCloud) : null;
}

class _Gift extends StatelessWidget {
  const _Gift({
    required this.picture,
    required this.title,
    required this.about,
    this.state,
    this.busy = false,
    this.onOpen,
  });
  final Widget picture;
  final String title;
  final String about;
  final String? state;
  final bool busy;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final narrow = MediaQuery.sizeOf(context).width < 480;
    final link = onOpen == null
        ? null
        : TextButton(
            style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: NekoSpace.md)),
            onPressed: onOpen,
            child: Text(tr('去看看')),
          );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: NekoSpace.md),
      child: Row(
        children: [
          SizedBox.square(dimension: 56, child: Center(child: picture)),
          const SizedBox(width: NekoSpace.lg),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: text.titleSmall),
                Text(about, style: text.bodySmall),
                if (state case final state?)
                  Text(state, style: text.bodySmall?.copyWith(color: Theme.of(context).colorScheme.primary)),
                // 窄窗口里放到文字下面，往左让出按钮自己的边距
                if (narrow && !busy && link != null)
                  Transform.translate(offset: const Offset(-NekoSpace.md, 0), child: link),
              ],
            ),
          ),
          if (busy) ...[
            const SizedBox(width: NekoSpace.sm),
            const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)),
          ] else if (!narrow && link != null) ...[
            const SizedBox(width: NekoSpace.sm),
            link,
          ],
        ],
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card(this.icon);
  final IconData icon;

  @override
  Widget build(BuildContext context) => Container(
    width: 52,
    height: 36,
    alignment: Alignment.center,
    decoration: BoxDecoration(color: _red, borderRadius: BorderRadius.circular(NekoRadius.cover)),
    child: Icon(icon, size: 20, color: _gold),
  );
}

class _EnvelopePainter extends CustomPainter {
  const _EnvelopePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final body = RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(20));
    canvas
      ..save()
      ..clipRRect(body)
      ..drawRRect(body, Paint()..color = _red);
    // 封口：一道向下的弧，正好从圆的中间穿过
    final flap = size.height * .5;
    canvas
      ..drawPath(
        Path()
          ..lineTo(0, flap * .72)
          ..quadraticBezierTo(size.width / 2, flap * 1.28, size.width, flap * .72)
          ..lineTo(size.width, 0)
          ..close(),
        Paint()..color = _deep,
      )
      ..restore()
      ..drawRRect(
        body.deflate(7),
        Paint()
          ..color = _gold.withValues(alpha: .55)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2,
      );
  }

  @override
  bool shouldRepaint(_EnvelopePainter old) => false;
}
