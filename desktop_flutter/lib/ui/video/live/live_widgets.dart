import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../i18n/tr.dart';
import '../../../video/bili_client.dart';
import '../../../video/bili_live.dart';
import '../../neko_theme.dart';
import '../video_dynamic_card.dart';
import '../video_feedback.dart';
import '../video_hub.dart';
import '../video_music_actions.dart' show musicMenuItem;
import '../video_widgets.dart';

/// 「2.7万人看过」，没有时用人气。
String audienceText(String watched, int online) => watched.isNotEmpty
    ? watched
    : online > 0
    ? tr('{count} 人气', {'count': formatCount(online)})
    : '';

Future<void> copyLink(BuildContext context, String link) async {
  await Clipboard.setData(ClipboardData(text: link));
  if (context.mounted) showVideoToast(context, tr('链接已复制'));
}

Future<void> openWeb(BuildContext context, String link) async {
  final opened = await openBiliWeb(Uri.parse(link)).catchError((_) => false);
  if (!opened && context.mounted) showVideoToast(context, tr('没能打开浏览器'));
}

class LiveBadge extends StatelessWidget {
  const LiveBadge({super.key, this.live = true});

  final bool live;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: live ? colors.primary : const Color(0xB3000000),
        borderRadius: BorderRadius.circular(NekoRadius.cover),
      ),
      child: Text(
        live ? tr('直播中') : tr('未开播'),
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: live ? colors.onPrimary : Colors.white,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

/// 直播卡片，和视频卡片一样大。右键或长按有更多操作；给了 [onHide] 才有「不感兴趣」。
class LiveGridCard extends StatefulWidget {
  const LiveGridCard({super.key, required this.room, required this.hub, this.onHide});

  final LiveCard room;
  final VideoHub hub;
  final VoidCallback? onHide;

  @override
  State<LiveGridCard> createState() => _LiveGridCardState();
}

class _LiveGridCardState extends State<LiveGridCard> {
  bool hovered = false;

  Future<void> _menu(Offset at) async {
    final room = widget.room;
    final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
    final chosen = await showMenu<VoidCallback>(
      context: context,
      position: RelativeRect.fromRect(at & Size.zero, Offset.zero & overlay.size),
      items: [
        if (room.uid > 0)
          musicMenuItem(
            context,
            Icons.person_outline,
            tr('打开主页'),
            () => widget.hub.openSpace(context, room.uid, name: room.uname, face: room.face),
          ),
        musicMenuItem(
          context,
          Icons.link,
          tr('复制链接'),
          () => unawaited(copyLink(context, liveLink(room.roomId))),
        ),
        if (widget.onHide case final hide?)
          musicMenuItem(context, Icons.visibility_off_outlined, tr('不感兴趣'), hide),
      ],
    );
    if (mounted) chosen?.call();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final room = widget.room;
    final small = theme.textTheme.labelSmall?.copyWith(color: colors.onSurfaceVariant);
    final audience = audienceText(room.watched, room.online);
    return Semantics(
      button: true,
      label: room.title,
      child: GestureDetector(
        onSecondaryTapUp: (details) => unawaited(_menu(details.globalPosition)),
        onLongPressStart: (details) => unawaited(_menu(details.globalPosition)),
        child: InkWell(
          borderRadius: BorderRadius.circular(NekoRadius.card),
          hoverColor: Colors.transparent,
          onHover: (value) => setState(() => hovered = value),
          onFocusChange: (value) => setState(() => hovered = value),
          onTap: () => widget.hub.openRoom(context, room.roomId),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AspectRatio(
                aspectRatio: 16 / 9,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(NekoRadius.card),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      AnimatedScale(
                        scale: hovered ? 1.04 : 1,
                        duration: const Duration(milliseconds: 180),
                        curve: Curves.easeOut,
                        child: VideoCoverImage(url: room.cover, width: 480),
                      ),
                      Positioned(left: 8, top: 8, child: LiveBadge(live: room.live)),
                      if (audience.isNotEmpty)
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          child: Container(
                            padding: const EdgeInsets.fromLTRB(10, 18, 10, 7),
                            decoration: const BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [Color(0x00000000), Color(0xB3000000)],
                              ),
                            ),
                            child: Text(
                              audience,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelMedium?.copyWith(color: Colors.white),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                room.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(
                  height: 1.35,
                  fontWeight: FontWeight.w500,
                  color: hovered ? colors.primary : null,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                [room.uname, room.area].where((part) => part.isNotEmpty).join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: small,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// UP 主主页上的「正在直播」，点了进直播间。
class LiveNowRow extends StatelessWidget {
  const LiveNowRow({super.key, required this.room, required this.hub});

  final LiveCard room;
  final VideoHub hub;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(NekoRadius.card),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => hub.openRoom(context, room.roomId),
        child: Padding(
          padding: const EdgeInsets.all(NekoSpace.md),
          child: Row(
            children: [
              const LiveBadge(),
              const SizedBox(width: NekoSpace.md),
              Expanded(child: Text(room.title, maxLines: 1, overflow: TextOverflow.ellipsis)),
              Text(tr('进入直播间'), style: TextStyle(color: colors.primary)),
              Icon(Icons.chevron_right, size: 20, color: colors.primary),
            ],
          ),
        ),
      ),
    );
  }
}

String guardName(int level) => switch (level) {
  1 => tr('总督'),
  2 => tr('提督'),
  3 => tr('舰长'),
  _ => '',
};
