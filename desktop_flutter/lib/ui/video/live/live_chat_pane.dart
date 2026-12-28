import 'package:flutter/material.dart';

import '../../../i18n/tr.dart';
import '../../../video/bili_live.dart';
import '../../../video/bili_live_chat.dart';
import '../../neko_theme.dart';
import '../video_widgets.dart';
import 'live_chat_log.dart';
import 'live_prefs.dart';
import 'live_session.dart';
import 'live_widgets.dart';

/// 聊天：置顶的醒目留言和消息列表。输入框由页面放在下面。
class LiveChatPane extends StatefulWidget {
  const LiveChatPane({super.key, required this.session});

  final LiveSession session;

  @override
  State<LiveChatPane> createState() => _LiveChatPaneState();
}

class _LiveChatPaneState extends State<LiveChatPane> {
  LiveChatLog get log => widget.session.chat;
  final controller = ScrollController();

  /// 往上翻着的时候先停在这几条，新消息不把正在看的顶走。
  List<LiveChatLine>? _held;

  @override
  void initState() {
    super.initState();
    log.addListener(_follow);
    _follow();
  }

  @override
  void didUpdateWidget(LiveChatPane old) {
    super.didUpdateWidget(old);
    if (old.session == widget.session) return;
    old.session.chat.removeListener(_follow);
    log.addListener(_follow);
  }

  @override
  void dispose() {
    log.removeListener(_follow);
    controller.dispose();
    super.dispose();
  }

  /// 停在底部时跟着新消息走。列表是倒着排的，底部就是 0。
  void _follow() {
    if (!log.following) {
      _held ??= log.lines;
      return;
    }
    _held = null;
    if (controller.hasClients && controller.offset != 0) controller.jumpTo(0);
  }

  bool _onScroll(ScrollUpdateNotification note) {
    // 往上翻就停住，翻回底部再跟着走
    if (note.depth == 0) log.following = note.metrics.pixels < 24;
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: Listenable.merge([log, LivePrefs.instance, widget.session]),
      builder: (context, _) {
        final activity = LivePrefs.instance.showActivity;
        final shown = _held ?? log.lines;
        final missed = shown.isEmpty || log.lines.isEmpty ? 0 : log.lines.last.id - shown.last.id;
        final lines = activity
            ? shown
            : shown.where((line) => line.event is! LiveGift && line.event is! LiveGuard).toList();
        final note = Theme.of(context).textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant);
        final session = widget.session;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (log.pinned.isNotEmpty)
              SizedBox(
                height: 66,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: NekoSpace.md, vertical: NekoSpace.sm),
                  itemCount: log.pinned.length,
                  separatorBuilder: (_, _) => const SizedBox(width: NekoSpace.sm),
                  itemBuilder: (_, index) => SizedBox(width: 220, child: _SuperChat(log.pinned[index], brief: true)),
                ),
              ),
            Expanded(
              child: Stack(
                children: [
                  if (lines.isEmpty)
                    Center(
                      child: Text(
                        session.status == LiveStatus.offline
                            ? tr('开播后可以在这里聊天')
                            : session.chatConnected
                            ? tr('还没有人说话')
                            : tr('正在进入聊天…'),
                        style: note,
                      ),
                    )
                  else
                    NotificationListener<ScrollUpdateNotification>(
                      onNotification: _onScroll,
                      child: SelectionArea(
                        child: ListView.builder(
                          controller: controller,
                          reverse: true,
                          padding: const EdgeInsets.symmetric(horizontal: NekoSpace.md, vertical: NekoSpace.sm),
                          itemCount: lines.length,
                          findChildIndexCallback: (key) {
                            final id = (key as ValueKey<int>).value;
                            final at = lines.indexWhere((line) => line.id == id);
                            return at < 0 ? null : lines.length - 1 - at;
                          },
                          itemBuilder: (_, index) {
                            final line = lines[lines.length - 1 - index];
                            return Padding(
                              key: ValueKey(line.id),
                              padding: const EdgeInsets.symmetric(vertical: 3),
                              child: _Line(line.event),
                            );
                          },
                        ),
                      ),
                    ),
                  if (!log.following)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: NekoSpace.sm,
                      child: Center(
                        child: FilledButton.tonalIcon(
                          onPressed: () => log.following = true,
                          icon: const Icon(Icons.keyboard_arrow_down, size: 18),
                          label: Text(missed > 0 ? tr('{count} 条新消息', {'count': missed}) : tr('看最新消息')),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (activity && log.entered.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: NekoSpace.md, vertical: 2),
                child: Text(
                  tr('{name} 进来了', {'name': log.entered}),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(color: colors.onSurfaceVariant),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _Line extends StatelessWidget {
  const _Line(this.event);

  final LiveEvent event;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final body = theme.textTheme.bodyMedium?.copyWith(fontSize: 13, height: 1.4);
    final small = theme.textTheme.bodySmall;
    switch (event) {
      case LiveDanmaku(:final name, :final text, :final emote, :final admin, :final guardLevel):
        return Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: [
                  if (admin) tr('房管'),
                  if (guardName(guardLevel) case final guard when guard.isNotEmpty) guard,
                  '$name：',
                ].join(' '),
                style: TextStyle(color: admin ? colors.primary : colors.onSurfaceVariant),
              ),
              if (emote.isEmpty)
                TextSpan(text: text)
              else
                WidgetSpan(
                  alignment: PlaceholderAlignment.middle,
                  child: SizedBox.square(dimension: 44, child: VideoCoverImage(url: emote, width: 44, fit: BoxFit.contain)),
                ),
            ],
          ),
          style: body,
        );
      case final LiveSuperChat chat:
        return _SuperChat(chat);
      case LiveGift(:final name, :final gift, :final count):
        return Text(
          tr('{name} 送出 {gift} × {count}', {'name': name, 'gift': gift, 'count': count}),
          style: small?.copyWith(color: colors.onSurfaceVariant),
        );
      case LiveGuard(:final name, :final gift):
        return Text(tr('{name} 开通了 {gift}', {'name': name, 'gift': gift}), style: small?.copyWith(color: colors.primary));
      case LiveNotice(:final text):
        return Text(text, style: small?.copyWith(color: colors.error));
      default:
        return const SizedBox.shrink();
    }
  }
}

class _SuperChat extends StatelessWidget {
  const _SuperChat(this.chat, {this.brief = false});

  final LiveSuperChat chat;
  final bool brief;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ink = theme.colorScheme.onPrimaryContainer;
    final label = theme.textTheme.labelMedium?.copyWith(color: ink);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: NekoSpace.md, vertical: 6),
      decoration: BoxDecoration(
        color: theme.colorScheme.primaryContainer,
        borderRadius: BorderRadius.circular(NekoRadius.control),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              VideoAvatar(url: chat.face, radius: 9),
              const SizedBox(width: 6),
              Expanded(child: Text(chat.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: label)),
              Text('¥${chat.price}', style: label?.copyWith(fontWeight: FontWeight.w700)),
            ],
          ),
          Text(
            chat.text,
            maxLines: brief ? 1 : 6,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(color: ink),
          ),
        ],
      ),
    );
  }
}

/// 聊天框下面的「显示进场和礼物」开关。
class LiveActivityToggle extends StatelessWidget {
  const LiveActivityToggle({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: LivePrefs.instance,
    builder: (context, _) {
      final shown = LivePrefs.instance.showActivity;
      return IconButton(
        onPressed: () => LivePrefs.instance.setActivity(!shown),
        iconSize: 20,
        visualDensity: VisualDensity.compact,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
        icon: Icon(shown ? Icons.visibility_outlined : Icons.visibility_off_outlined),
        tooltip: shown ? tr('隐藏进场和礼物') : tr('显示进场和礼物'),
      );
    },
  );
}
