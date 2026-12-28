import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../i18n/tr.dart';
import '../../../video/bili_live.dart';
import '../../neko_theme.dart';
import '../../widgets/buffering.dart';
import '../video_feedback.dart';
import '../video_player_controls.dart';
import '../video_widgets.dart';
import 'live_danmaku_layer.dart';
import 'live_session.dart';

/// 直播画面、弹幕和控制条。没有进度条；暂停后再播会回到最新的画面。
class LiveStage extends StatefulWidget {
  const LiveStage({
    super.key,
    required this.session,
    required this.fullscreen,
    required this.onFocus,
    required this.onToggleFullscreen,
    required this.onDanmakuSettings,
    required this.danmakuInput,
    required this.inputFocus,
  });

  final LiveSession session;
  final bool fullscreen;

  /// 点了画面：把键盘焦点拿回来。
  final VoidCallback onFocus;
  final VoidCallback onToggleFullscreen;
  final VoidCallback onDanmakuSettings;

  /// 全屏时放进控制条的输入框。
  final WidgetBuilder danmakuInput;
  final FocusNode inputFocus;

  @override
  State<LiveStage> createState() => LiveStageState();
}

class LiveStageState extends State<LiveStage> {
  LiveSession get session => widget.session;
  bool showControls = true;
  bool _wasPlaying = false;
  int _popups = 0;
  Timer? _hide;
  String? _hint;
  Timer? _hintTimer;

  @override
  void initState() {
    super.initState();
    widget.session.addListener(_onSession);
    reveal();
  }

  @override
  void didUpdateWidget(LiveStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session == widget.session) return;
    oldWidget.session.removeListener(_onSession);
    widget.session.addListener(_onSession);
  }

  @override
  void dispose() {
    widget.session.removeListener(_onSession);
    _hide?.cancel();
    _hintTimer?.cancel();
    super.dispose();
  }

  void _onSession() {
    if (session.playing == _wasPlaying) return;
    _wasPlaying = session.playing;
    reveal();
  }

  /// 显示控制条；播放中 3 秒没有鼠标操作就自动收起。
  void reveal() {
    if (!mounted) return;
    _hide?.cancel();
    if (!showControls) setState(() => showControls = true);
    if (!session.playing) return;
    _hide = Timer(const Duration(seconds: 3), () {
      final busy = _popups > 0 || (widget.fullscreen && widget.inputFocus.hasFocus);
      if (mounted && session.playing && !busy) setState(() => showControls = false);
    });
  }

  void _onPopup(bool open) {
    _popups = math.max(0, _popups + (open ? 1 : -1));
    reveal();
  }

  void showVolumeHint() {
    setState(() => _hint = tr('音量 {percent}%', {'percent': session.volume.round()}));
    _hintTimer?.cancel();
    _hintTimer = Timer(const Duration(milliseconds: 900), () {
      if (mounted) setState(() => _hint = null);
    });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session,
    builder: (context, _) {
      final offline = session.status == LiveStatus.offline;
      final cover = session.room?.cover ?? '';
      final danmaku = session.settings.danmaku;
      return ColoredBox(
        color: Colors.black,
        child: MouseRegion(
          cursor: showControls ? MouseCursor.defer : SystemMouseCursors.none,
          onHover: (_) => reveal(),
          child: Stack(
            fit: StackFit.expand,
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  widget.onFocus();
                  if (!offline) unawaited(session.toggle());
                  reveal();
                },
                onDoubleTap: widget.onToggleFullscreen,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ?session.surface?.view,
                    if (offline && cover.isNotEmpty) ...[
                      VideoCoverImage(url: cover, width: 960, fit: BoxFit.contain),
                      const ColoredBox(color: Color(0x99000000)),
                    ],
                    if (!offline && danmaku.enabled) LiveDanmakuLayer(queue: session.danmaku, settings: danmaku),
                  ],
                ),
              ),
              Center(child: _buildMiddle(context, offline)),
              if (_hint case final hint?) Center(child: IgnorePointer(child: _Chip(hint))),
              if (!offline) _buildControls(context),
              if (widget.fullscreen) _buildTitle(context),
            ],
          ),
        ),
      );
    },
  );

  Widget _buildMiddle(BuildContext context, bool offline) {
    if (session.playError case final reason?) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(reason, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white)),
          const SizedBox(height: NekoSpace.md),
          FilledButton.tonalIcon(
            onPressed: () => unawaited(session.refresh()),
            icon: const Icon(Icons.refresh, size: 18),
            label: Text(tr('重试')),
          ),
        ],
      );
    }
    if (offline) return IgnorePointer(child: _Chip(tr('主播还没开播')));
    if (session.reconnecting) return IgnorePointer(child: _Waiting(tr('正在重新连接…')));
    return StallBuilder(
      stalled: session.stalled,
      builder: (context, stage) => stage == StallStage.none
          ? const SizedBox.shrink()
          : IgnorePointer(
              child: switch (session.bufferSpeed) {
                final speed? when session.surface != null => ValueListenableBuilder<int?>(
                  valueListenable: speed,
                  builder: (context, value, _) => _Waiting(bufferingLabel(value)),
                ),
                _ => const _Waiting(null),
              },
            ),
    );
  }

  Widget _reveal({required Widget child}) => IgnorePointer(
    ignoring: !showControls,
    child: AnimatedOpacity(opacity: showControls ? 1 : 0, duration: const Duration(milliseconds: 180), child: child),
  );

  Widget _buildTitle(BuildContext context) => Positioned(
    left: 0,
    right: 0,
    top: 0,
    child: _reveal(
      child: Container(
        padding: const EdgeInsets.fromLTRB(NekoSpace.sm, NekoSpace.sm, NekoSpace.lg, NekoSpace.xl),
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0x99000000), Color(0x00000000)],
          ),
        ),
        child: Row(
          children: [
            IconButton(
              onPressed: widget.onToggleFullscreen,
              icon: const Icon(Icons.arrow_back, color: Colors.white),
              tooltip: tr('退出全屏'),
            ),
            const SizedBox(width: NekoSpace.xs),
            Expanded(
              child: Text(
                session.room?.title ?? '',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(color: Colors.white),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _label(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 8),
    child: Text(
      text,
      maxLines: 1,
      style: Theme.of(context).textTheme.labelLarge?.copyWith(fontSize: 13, color: Colors.white),
    ),
  );

  Widget _buildControls(BuildContext context) {
    final danmaku = session.settings.danmaku;
    final volume = session.volume;
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: _reveal(
        child: Container(
          padding: const EdgeInsets.fromLTRB(NekoSpace.md, NekoSpace.xxl, NekoSpace.md, 6),
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0x00000000), Color(0xCC000000)],
            ),
          ),
          child: LayoutBuilder(
            builder: (context, box) => Row(
              children: [
                PlayerIconButton(
                  icon: session.wanted ? Icons.pause : Icons.play_arrow,
                  size: 28,
                  tooltip: session.wanted ? tr('暂停') : tr('播放'),
                  onPressed: () => unawaited(session.toggle()),
                ),
                PlayerIconButton(
                  icon: Icons.refresh,
                  tooltip: tr('刷新'),
                  onPressed: () => unawaited(session.refresh()),
                ),
                PlayerIconButton(
                  icon: danmaku.enabled ? Icons.subtitles : Icons.subtitles_off_outlined,
                  tooltip: danmaku.enabled ? tr('弹幕开') : tr('弹幕关'),
                  onPressed: () => session.updateDanmaku(danmaku.copyWith(enabled: !danmaku.enabled)),
                ),
                PlayerIconButton(icon: Icons.tune, size: 20, tooltip: tr('弹幕设置'), onPressed: widget.onDanmakuSettings),
                Expanded(
                  child: widget.fullscreen && box.maxWidth >= 860
                      ? Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 560),
                            child: widget.danmakuInput(context),
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
                if (box.maxWidth >= 420) _buildLines(context),
                _buildQuality(context),
                PlayerPopup(
                  tooltip: volume == 0 ? tr('取消静音') : tr('静音'),
                  onOpenChanged: _onPopup,
                  onPressed: session.toggleMute,
                  button: Icon(
                    volume == 0
                        ? Icons.volume_off
                        : volume < 50
                        ? Icons.volume_down
                        : Icons.volume_up,
                    size: 22,
                    color: Colors.white,
                  ),
                  popup: (context, _) =>
                      ListenableBuilder(listenable: session, builder: (_, _) => PlayerVolumePanel(session: session)),
                ),
                PlayerIconButton(
                  icon: widget.fullscreen ? Icons.fullscreen_exit : Icons.fullscreen,
                  size: 26,
                  tooltip: widget.fullscreen ? tr('退出全屏') : tr('全屏'),
                  onPressed: widget.onToggleFullscreen,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 轮播放的是普通视频，没有线路可换。
  Widget _buildLines(BuildContext context) {
    final lines = session.play?.lines.length ?? 0;
    if (lines < 2) return const SizedBox.shrink();
    return PlayerPopup(
      tooltip: tr('换线路'),
      onOpenChanged: _onPopup,
      button: _label(context, tr('线路 {number}', {'number': session.line + 1})),
      popup: (context, close) => PlayerMenuList(
        items: [
          for (var index = 0; index < lines; index++)
            PlayerMenuItem(
              label: tr('线路 {number}', {'number': index + 1}),
              selected: index == session.line,
              onTap: () {
                close();
                session.selectLine(index);
              },
            ),
        ],
      ),
    );
  }

  Widget _buildQuality(BuildContext context) {
    final play = session.play;
    final round = session.roundSource;
    final options =
        play?.qualities ?? [for (final qn in round?.acceptQuality ?? const <int>[]) (qn: qn, name: round!.labelFor(qn))];
    if (options.isEmpty) return const SizedBox.shrink();
    final current = play?.quality ?? round?.quality ?? 0;
    final login = session.client.session.account.isLogin;
    return PlayerPopup(
      tooltip: tr('清晰度'),
      onOpenChanged: _onPopup,
      button: _label(context, play?.label ?? round!.labelFor(current)),
      popup: (context, close) => PlayerMenuList(
        width: 150,
        items: [
          for (final item in options)
            PlayerMenuItem(
              label: item.name,
              selected: item.qn == current,
              onTap: () {
                close();
                void say(String text) {
                  if (mounted) showVideoToast(this.context, text);
                }

                unawaited(
                  session.selectQuality(
                    item.qn,
                    onLimited: () => say(login ? tr('这个清晰度你的账号看不了') : tr('登录后才能看更清晰的画面')),
                    onFailure: () => say(tr('切换清晰度失败')),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: NekoSpace.md, vertical: 6),
    decoration: BoxDecoration(color: const Color(0xB3000000), borderRadius: BorderRadius.circular(20)),
    child: Text(text, style: Theme.of(context).textTheme.labelLarge?.copyWith(color: Colors.white)),
  );
}

class _Waiting extends StatelessWidget {
  const _Waiting(this.text);

  final String? text;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      const CircularProgressIndicator(color: Colors.white70),
      if (text case final text?) ...[const SizedBox(height: NekoSpace.sm), _Chip(text)],
    ],
  );
}
