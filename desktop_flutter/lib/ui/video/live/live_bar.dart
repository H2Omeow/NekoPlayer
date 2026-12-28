import 'dart:async';

import 'package:flutter/material.dart';

import '../../../i18n/tr.dart';
import '../../../video/bili_live.dart';
import '../../neko_theme.dart';
import '../video_hub.dart';
import '../video_widgets.dart';
import 'live_session.dart';

/// 离开直播间后接着放时的底部播放条，尺寸和音乐那条一样。
class LiveBar extends StatelessWidget {
  const LiveBar({super.key, required this.hub, required this.session, required this.onOpen});

  final VideoHub hub;
  final LiveSession session;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session,
    builder: (context, _) => LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= 760;
        final text = Theme.of(context).textTheme;
        final colors = Theme.of(context).colorScheme;
        final room = session.room;
        final volume = session.volume;
        final on = session.wanted && session.status != LiveStatus.offline;
        final row = Row(
          children: [
            Expanded(
              child: Tooltip(
                message: tr('回到直播间'),
                child: InkWell(
                  key: const ValueKey('live-bar-open'),
                  onTap: onOpen,
                  borderRadius: BorderRadius.circular(NekoRadius.control),
                  child: Padding(
                    padding: const EdgeInsets.all(NekoSpace.xs),
                    child: Row(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(NekoRadius.cover),
                          child: SizedBox(
                            width: (wide ? 48 : 40) * 16 / 9,
                            height: wide ? 48 : 40,
                            child: VideoCoverImage(url: room?.cover ?? '', width: 90),
                          ),
                        ),
                        const SizedBox(width: NekoSpace.md),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                room?.title ?? tr('直播'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: text.bodyLarge?.copyWith(fontWeight: FontWeight.w600),
                              ),
                              Text(
                                session.playError ??
                                    [tr('直播'), room?.uname ?? ''].where((part) => part.isNotEmpty).join(' · '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: text.bodySmall,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            IconButton.filled(
              tooltip: on ? tr('暂停') : tr('播放'),
              onPressed: session.status == LiveStatus.offline ? null : () => unawaited(session.toggle()),
              style: IconButton.styleFrom(backgroundColor: colors.onSurface, foregroundColor: colors.surface),
              icon: Icon(on ? Icons.pause_rounded : Icons.play_arrow_rounded),
            ),
            if (wide) ...[
              const SizedBox(width: NekoSpace.lg),
              IconButton(
                tooltip: volume == 0 ? tr('取消静音') : tr('静音'),
                onPressed: session.toggleMute,
                iconSize: 20,
                icon: Icon(volume == 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded),
              ),
              SizedBox(
                width: 104,
                child: Slider(
                  value: volume.clamp(0, 100),
                  max: 100,
                  semanticFormatterCallback: (value) => tr('音量 {percent}%', {'percent': value.round()}),
                  onChangeStart: (_) => session.holdVolume(),
                  onChanged: session.setVolume,
                  onChangeEnd: (_) => session.releaseVolume(),
                ),
              ),
              IconButton(
                tooltip: tr('回到直播间'),
                onPressed: onOpen,
                icon: const Icon(Icons.open_in_full_rounded, size: 20),
              ),
            ],
            IconButton(
              tooltip: tr('关闭直播'),
              onPressed: hub.closeVideo,
              iconSize: 20,
              icon: const Icon(Icons.close_rounded),
            ),
          ],
        );
        if (wide) {
          return SizedBox(
            height: 88,
            child: Padding(padding: const EdgeInsets.symmetric(horizontal: NekoSpace.lg), child: row),
          );
        }
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: NekoSpace.sm, vertical: NekoSpace.xs),
          child: Material(
            color: colors.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(NekoRadius.card),
            clipBehavior: Clip.antiAlias,
            child: Padding(padding: const EdgeInsets.all(NekoSpace.xs), child: row),
          ),
        );
      },
    ),
  );
}
