import 'dart:async';

import 'package:flutter/material.dart';

import '../../i18n/tr.dart';
import '../../video/bili_client.dart';
import '../neko_theme.dart';
import '../widgets/paced.dart';
import '../widgets/progress_thumb.dart';
import 'video_hub.dart';
import 'video_music_actions.dart';
import 'video_session.dart';
import 'video_widgets.dart';

/// 底部播放条的视频版：尺寸和音乐那条一样，换着显示时版面不跳。
class VideoBar extends StatelessWidget {
  const VideoBar({super.key, required this.hub, required this.onOpen, required this.onOpenPlayer});

  final VideoHub hub;

  /// 回到播放页；视频不会重新加载。
  final VoidCallback onOpen;

  /// 点封面和标题：和点歌曲一样打开音乐播放器。互动视频没法当音乐放，仍回到播放页。
  final VoidCallback onOpenPlayer;

  @override
  Widget build(BuildContext context) {
    final session = hub.session!;
    return ListenableBuilder(
      listenable: session,
      builder: (context, _) => !session.active
          ? const SizedBox.shrink()
          : LayoutBuilder(
              builder: (context, box) =>
                  box.maxWidth >= 760 ? _buildWide(context, session) : _buildCompact(context, session),
            ),
    );
  }

  Widget _buildInfo(BuildContext context, VideoSession session, {required double height}) {
    final text = Theme.of(context).textTheme;
    final video = session.video!;
    final part = session.part;
    final many = !session.interactive && session.parts.length > 1 && part != null;
    final asMusic = hub.canContinueAsMusic;
    return Tooltip(
      message: asMusic ? tr('打开播放器') : tr('回到视频'),
      child: InkWell(
        key: const ValueKey('video-bar-open'),
        onTap: asMusic ? onOpenPlayer : onOpen,
        borderRadius: BorderRadius.circular(NekoRadius.control),
        child: Padding(
          padding: const EdgeInsets.all(NekoSpace.xs),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: SizedBox(
                  width: height * 16 / 9,
                  height: height,
                  child: VideoCoverImage(url: video.cover, width: height * 16 / 9),
                ),
              ),
              const SizedBox(width: NekoSpace.md),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      video.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodyLarge?.copyWith(fontWeight: FontWeight.w600),
                    ),
                    Text(
                      [
                        if (many) 'P${part.page} ${part.title}'.trim(),
                        video.upName,
                      ].where((part) => part.isNotEmpty).join(' · '),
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
    );
  }

  Widget _buildPlay(BuildContext context, VideoSession session, double size) {
    final colors = Theme.of(context).colorScheme;
    if (session.loading) {
      return SizedBox.square(
        dimension: size + 8,
        child: const Padding(padding: EdgeInsets.all(10), child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }
    return SizedBox.square(
      dimension: size + 8,
      child: Center(
        child: IconButton.filled(
          tooltip: session.playing ? tr('暂停') : tr('播放'),
          onPressed: () => unawaited(session.toggle()),
          style: IconButton.styleFrom(
            backgroundColor: colors.onSurface,
            foregroundColor: colors.surface,
            fixedSize: Size.square(size),
            minimumSize: Size.square(size),
          ),
          iconSize: size * 0.6,
          icon: Icon(session.playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
        ),
      ),
    );
  }

  Widget _closeButton() =>
      IconButton(tooltip: tr('关闭视频'), onPressed: hub.closeVideo, iconSize: 20, icon: const Icon(Icons.close_rounded));

  Widget _buildWide(BuildContext context, VideoSession session) {
    final colors = Theme.of(context).colorScheme;
    return SizedBox(
      height: 88,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: NekoSpace.lg),
        child: Row(
          children: [
            Expanded(
              flex: 3,
              child: Align(alignment: Alignment.centerLeft, child: _buildInfo(context, session, height: 48)),
            ),
            Expanded(
              flex: 4,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: tr('上一个'),
                        onPressed: session.partIndex > 0 && !session.interactive
                            ? () => unawaited(session.playPrevious())
                            : null,
                        color: colors.onSurface,
                        icon: const Icon(Icons.skip_previous_rounded),
                      ),
                      const SizedBox(width: NekoSpace.xs),
                      _buildPlay(context, session, 36),
                      const SizedBox(width: NekoSpace.xs),
                      IconButton(
                        tooltip: tr('下一个'),
                        onPressed: session.hasNext ? () => unawaited(session.playNext()) : null,
                        color: colors.onSurface,
                        icon: const Icon(Icons.skip_next_rounded),
                      ),
                    ],
                  ),
                  _VideoSeekBar(session: session),
                ],
              ),
            ),
            Expanded(
              flex: 3,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  Flexible(child: _VideoVolume(session: session)),
                  IconButton(
                    tooltip: tr('回到视频'),
                    onPressed: onOpen,
                    icon: const Icon(Icons.open_in_full_rounded, size: 20),
                  ),
                  _closeButton(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCompact(BuildContext context, VideoSession session) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: NekoSpace.sm, vertical: NekoSpace.xs),
      child: Material(
        color: colors.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(NekoRadius.card),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.all(NekoSpace.xs),
              child: Row(
                children: [
                  Expanded(
                    child: Align(alignment: Alignment.centerLeft, child: _buildInfo(context, session, height: 40)),
                  ),
                  _buildPlay(context, session, 40),
                  _closeButton(),
                ],
              ),
            ),
            PacedBuilder(
              position: session.positionTick,
              builder: (context, position) => LinearProgressIndicator(
                value: session.duration > Duration.zero
                    ? (position.inMilliseconds / session.duration.inMilliseconds).clamp(0.0, 1.0)
                    : 0,
                minHeight: 2,
                color: colors.onSurface,
                backgroundColor: Colors.transparent,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _VideoSeekBar extends StatefulWidget {
  const _VideoSeekBar({required this.session});

  final VideoSession session;

  @override
  State<_VideoSeekBar> createState() => _VideoSeekBarState();
}

class _VideoSeekBarState extends State<_VideoSeekBar> {
  double? dragging;

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final ready = session.duration > Duration.zero;
    final maximum = ready ? session.duration.inMilliseconds.toDouble() : 1.0;
    final style = Theme.of(context).textTheme.labelSmall?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
    return PacedBuilder(
      position: session.positionTick,
      builder: (context, position) {
        final value = (dragging ?? position.inMilliseconds.toDouble()).clamp(0.0, maximum);
        return Row(
          children: [
            SizedBox(
              width: 52,
              child: Text(
                ready ? formatDuration(value ~/ 1000) : '--:--',
                maxLines: 1,
                style: style,
                textAlign: TextAlign.right,
              ),
            ),
            Expanded(
              child: SliderTheme(
                data: SliderTheme.of(
                  context,
                ).copyWith(
                  trackHeight: 3,
                  secondaryActiveTrackColor: Theme.of(context).colorScheme.onSurface.withValues(alpha: .32),
                  thumbShape: progressThumb(context, 5),
                ),
                child: Slider(
                  value: value,
                  max: maximum,
                  secondaryTrackValue: session.bufferTick.value.inMilliseconds.toDouble().clamp(value, maximum),
                  semanticFormatterCallback: (value) => formatDuration(value ~/ 1000),
                  onChanged: ready ? (value) => setState(() => dragging = value) : null,
                  onChangeEnd: (value) {
                    unawaited(session.seek(Duration(milliseconds: value.round())));
                    setState(() => dragging = null);
                  },
                ),
              ),
            ),
            SizedBox(
              width: 52,
              child: Text(ready ? formatDuration(session.duration.inSeconds) : '--:--', maxLines: 1, style: style),
            ),
          ],
        );
      },
    );
  }
}

class _VideoVolume extends StatelessWidget {
  const _VideoVolume({required this.session});

  final VideoSession session;

  @override
  Widget build(BuildContext context) {
    final volume = session.volume;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: volume == 0 ? tr('取消静音') : tr('静音'),
          onPressed: session.toggleMute,
          iconSize: 20,
          icon: Icon(
            volume == 0
                ? Icons.volume_off_rounded
                : volume < 50
                ? Icons.volume_down_rounded
                : Icons.volume_up_rounded,
          ),
        ),
        Flexible(
          child: SizedBox(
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
        ),
      ],
    );
  }
}
