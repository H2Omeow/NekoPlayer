import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../asr/lyric_maker.dart';
import '../../domain/lyric_source.dart' show LyricOrigin;
import '../../i18n/tr.dart';
import '../../video/bili_client.dart';
import '../../video/video_settings.dart';
import '../lyric_request.dart';
import '../neko_theme.dart';
import '../widgets/buffering.dart';
import '../widgets/paced.dart';
import 'danmaku_overlay.dart';
import 'video_download_dialog.dart';
import 'video_player_controls.dart';
import 'video_session.dart';
import 'video_story_overlay.dart';
import 'video_widgets.dart';

/// 播放器这一块：画面、弹幕、控制条，以及续播提示和互动视频的选项。
///
/// 在页面里、右下角小窗、全屏之间换位置时靠 GlobalKey 保持同一个实例，画面不中断。
class VideoStage extends StatefulWidget {
  const VideoStage({
    super.key,
    required this.session,
    required this.title,
    this.cover = '',
    required this.mini,
    required this.fullscreen,
    required this.danmakuFocus,
    required this.danmakuInput,
    required this.onFocus,
    required this.onToggleFullscreen,
    required this.onDanmakuSettings,
    required this.onBackToPlayer,
    required this.onCloseMini,
    this.overlay,
  });

  /// 盖在画面最上面的东西（高级弹幕的预览）；小窗里不显示。
  final Widget? overlay;

  final VideoSession session;
  final String title;
  final String cover;
  final bool mini;
  final bool fullscreen;
  final FocusNode danmakuFocus;

  /// 全屏时放进控制条的弹幕输入框。
  final WidgetBuilder danmakuInput;

  /// 点了画面：把键盘焦点拿回来。
  final VoidCallback onFocus;
  final VoidCallback onToggleFullscreen;
  final VoidCallback onDanmakuSettings;
  final VoidCallback onBackToPlayer;
  final VoidCallback onCloseMini;

  @override
  State<VideoStage> createState() => VideoStageState();
}

class VideoStageState extends State<VideoStage> {
  VideoSession get session => widget.session;
  VideoSettings get settings => session.settings;
  bool get mini => widget.mini;
  bool get fullscreen => widget.fullscreen;
  bool get playing => session.playing;

  bool showControls = true;
  bool _wasPlaying = false;
  Timer? hideTimer;

  /// 拖动进度条时的预览位置；松手才真正 seek，避免拖动过程中连续触发几十次跳转。
  final dragPreview = ValueNotifier<double?>(null);

  /// 控制条上显示的进度；控制条收起来时不走。
  late final shownPosition = PacedPosition(session.positionTick);
  int _openPopups = 0;

  /// 用键盘调音量时在画面中间闪一下当前数值。
  final volumeHint = ValueNotifier<String?>(null);
  Timer? _volumeHintTimer;

  @override
  void initState() {
    super.initState();
    widget.danmakuFocus.addListener(reveal);
    session.addListener(_onSession);
    _onSession();
  }

  @override
  void dispose() {
    session.removeListener(_onSession);
    widget.danmakuFocus.removeListener(reveal);
    hideTimer?.cancel();
    _volumeHintTimer?.cancel();
    dragPreview.dispose();
    shownPosition.dispose();
    volumeHint.dispose();
    super.dispose();
  }

  void _onSession() {
    if (session.playing == _wasPlaying) return;
    _wasPlaying = session.playing;
    reveal();
  }

  /// 显示控制栏；播放中 3 秒没有鼠标操作就自动隐藏（暂停时一直显示）。
  void reveal() {
    if (!mounted) return;
    hideTimer?.cancel();
    if (!showControls) _setControls(true);
    if (!playing) return;
    hideTimer = Timer(const Duration(seconds: 3), () {
      // 正在拖进度、开着清晰度之类的面板、全屏里正在打字时都不收
      final busy = dragPreview.value != null || _openPopups > 0 || (fullscreen && widget.danmakuFocus.hasFocus);
      if (mounted && playing && !busy) _setControls(false);
    });
  }

  void _setControls(bool visible) {
    setState(() => showControls = visible);
    shownPosition.active = visible;
  }

  bool _bufferPopup = false;

  /// 外面的弹幕样式面板开着时，控制条也不能收。
  void holdControls(bool open) => _onPopup(open);

  void _onPopup(bool open) {
    _openPopups = math.max(0, _openPopups + (open ? 1 : -1));
    if (mounted) reveal();
  }

  void showVolumeHint() {
    volumeHint.value = tr('音量 {percent}%', {'percent': session.volume.round()});
    _volumeHintTimer?.cancel();
    _volumeHintTimer = Timer(const Duration(milliseconds: 900), () => volumeHint.value = null);
  }

  void _toggleDanmaku() {
    session.store.updateSettings(
      settings.copyWith(danmaku: settings.danmaku.copyWith(enabled: !settings.danmaku.enabled)),
    );
    setState(() {});
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Colors.black,
    child: MouseRegion(
      cursor: showControls || mini ? MouseCursor.defer : SystemMouseCursors.none,
      onHover: (_) => reveal(),
      child: Stack(
        fit: StackFit.expand,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            // 单击暂停/播放、双击全屏，和主流播放器一致。控制条在它外面，点按钮不用等双击判定
            onTap: () {
              widget.onFocus();
              unawaited(session.toggle());
              reveal();
            },
            onDoubleTap: widget.onToggleFullscreen,
            // 触屏上按住画面、和按住右方向键一样临时快放
            onLongPressStart: (_) => session.boost(true),
            onLongPressEnd: (_) => session.boost(false),
            onLongPressCancel: () => session.boost(false),
            child: Stack(
              fit: StackFit.expand,
              children: [
                ?session.surface?.view,
                if (!session.pictureShown && session.story == null && widget.cover.isNotEmpty) _buildPoster(),
                if (!mini && settings.danmaku.enabled && session.danmaku.isNotEmpty)
                  RepaintBoundary(
                    child: ValueListenableBuilder<Duration>(
                      valueListenable: session.positionTick,
                      builder: (context, value, _) => DanmakuOverlay(
                        items: session.danmaku,
                        settings: settings.danmaku,
                        position: value,
                        duration: session.duration,
                      ),
                    ),
                  ),
                if (!mini) _buildSubtitle(),
                if (session.loading)
                  const Center(child: CircularProgressIndicator(color: Colors.white70))
                else if (mini && session.stalled)
                  const Center(child: CircularProgressIndicator(color: Colors.white70)),
                if (session.error case final reason?) _buildError(reason),
              ],
            ),
          ),
          if (mini)
            _buildMiniControls()
          else ...[
            if (session.story != null) StoryOverlay(session: session),
            _buildHint(),
            Center(child: _buildBuffering(context)),
            _buildControls(context),
            Positioned(left: NekoSpace.md, right: NekoSpace.md, bottom: 72, child: _buildResume()),
            // 窗口里标题在播放器上方；全屏看不到那一行，所以叠在画面顶部
            if (fullscreen) _buildFullscreenTitle(),
            ?widget.overlay,
          ],
        ],
      ),
    ),
  );

  /// 第一帧出来之前垫着封面；压暗一点，看得出还在加载。
  Widget _buildPoster() => Image(
    image: biliImage(context, widget.cover, 640),
    fit: BoxFit.contain,
    color: const Color(0x73000000),
    colorBlendMode: BlendMode.srcATop,
    errorBuilder: (_, _, _) => const SizedBox.shrink(),
  );

  Widget _buildError(String reason) {
    void retry() {
      widget.onFocus();
      unawaited(session.retry());
    }

    if (mini) {
      return Center(
        child: PlayerIconButton(icon: Icons.refresh, size: 28, tooltip: tr('播放失败，点击重试'), onPressed: retry),
      );
    }
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(NekoSpace.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                tr('播放失败：') + reason,
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white70),
                textAlign: TextAlign.center,
              ),
            ),
            const SizedBox(height: NekoSpace.md),
            FilledButton.tonalIcon(
              onPressed: retry,
              icon: const Icon(Icons.refresh, size: 18),
              label: Text(tr('重试')),
            ),
          ],
        ),
      ),
    );
  }

  /// 字幕在画面底部，控制条出来时让开。
  Widget _buildSubtitle() => IgnorePointer(
    child: ValueListenableBuilder<String>(
      valueListenable: session.subtitleText,
      builder: (context, text, _) => text.isEmpty
          ? const SizedBox.shrink()
          : LayoutBuilder(
              builder: (context, box) => AnimatedPadding(
                duration: const Duration(milliseconds: 180),
                padding: EdgeInsets.fromLTRB(
                  NekoSpace.xl,
                  0,
                  NekoSpace.xl,
                  showControls ? 76 : box.maxHeight * .05,
                ),
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: DecoratedBox(
                    key: const ValueKey('video-subtitle'),
                    decoration: BoxDecoration(color: const Color(0x99000000), borderRadius: BorderRadius.circular(4)),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                      child: Text(
                        text,
                        textAlign: TextAlign.center,
                        textScaler: TextScaler.noScaling,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: (box.maxHeight * .042).clamp(14, 44).toDouble(),
                          height: 1.4,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
    ),
  );

  /// 「已跳到上次看到的 12:34　从头播放」。
  Widget _buildResume() => ValueListenableBuilder<ResumeNotice?>(
    valueListenable: session.resume,
    builder: (context, notice, _) {
      if (notice == null) return const SizedBox.shrink();
      final time = formatDuration(notice.position.inSeconds);
      final style = Theme.of(context).textTheme.labelLarge?.copyWith(fontSize: 13, color: Colors.white);
      return Align(
        alignment: Alignment.centerLeft,
        child: Material(
          color: const Color(0xCC1A191B),
          borderRadius: BorderRadius.circular(NekoRadius.control),
          child: Padding(
            padding: const EdgeInsets.only(left: NekoSpace.md),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    notice.page == null
                        ? tr('已跳到上次看到的 {time}', {'time': time})
                        : tr('已跳到上次看到的 P{page} {time}', {'page': notice.page!, 'time': time}),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: style,
                  ),
                ),
                TextButton(
                  onPressed: () => unawaited(session.playFromStart()),
                  child: Text(tr('从头播放'), style: style?.copyWith(color: Theme.of(context).colorScheme.primary)),
                ),
                IconButton(
                  onPressed: session.dismissResume,
                  tooltip: tr('关闭'),
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.close, size: 16, color: Colors.white70),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );

  Widget _buildMiniControls() => Positioned(
    top: 0,
    right: 0,
    child: Material(
      type: MaterialType.transparency,
      child: Container(
        decoration: const BoxDecoration(
          color: Color(0x80000000),
          borderRadius: BorderRadius.only(bottomLeft: Radius.circular(NekoRadius.control)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            PlayerIconButton(
              icon: Icons.open_in_full,
              size: 16,
              tooltip: tr('回到播放器'),
              onPressed: widget.onBackToPlayer,
            ),
            PlayerIconButton(icon: Icons.close, size: 18, tooltip: tr('关闭'), onPressed: widget.onCloseMini),
          ],
        ),
      ),
    ),
  );

  /// 画面中间的提示：正在快放，或者刚用键盘调到的音量。
  Widget _buildHint() => Center(
    child: IgnorePointer(
      child: ValueListenableBuilder<String?>(
        valueListenable: volumeHint,
        builder: (context, volume, _) =>
            switch (session.boosting ? tr('{speed}× 倍速播放中', {'speed': VideoSession.boostRate}) : volume) {
          null => const SizedBox.shrink(),
          final text => Container(
            padding: const EdgeInsets.symmetric(horizontal: NekoSpace.lg, vertical: 10),
            decoration: BoxDecoration(
              color: const Color(0xB3000000),
              borderRadius: BorderRadius.circular(NekoRadius.control),
            ),
            child: Text(text, style: Theme.of(context).textTheme.titleMedium?.copyWith(color: Colors.white)),
          ),
        },
      ),
    ),
  );

  Widget _buildFullscreenTitle() => Positioned(
    left: 0,
    right: 0,
    top: 0,
    child: _Reveal(
      visible: showControls,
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
              // 全屏时「返回」先退出全屏，而不是直接离开播放页
              onPressed: widget.onToggleFullscreen,
              icon: const Icon(Icons.arrow_back, color: Colors.white),
              tooltip: tr('退出全屏'),
            ),
            const SizedBox(width: NekoSpace.xs),
            Expanded(
              child: Text(
                widget.title,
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

  /// 控制条：进度条独占一行，下面左边是播放和时间，右边是清晰度、倍速、音量、全屏。
  Widget _buildControls(BuildContext context) => Positioned(
    left: 0,
    right: 0,
    bottom: 0,
    child: _Reveal(
      visible: showControls,
      child: RepaintBoundary(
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
            builder: (context, box) => Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                VideoProgressBar(
                  position: shownPosition,
                  buffered: session.bufferTick,
                  duration: session.duration,
                  preview: dragPreview,
                  chapters: session.chapters,
                  onSeek: (target) => unawaited(session.seek(target)),
                  onDragging: (_) => reveal(),
                ),
                const SizedBox(height: 2),
                Row(
                  children: [
                    PlayerIconButton(
                      icon: playing ? Icons.pause : Icons.play_arrow,
                      size: 28,
                      tooltip: playing ? tr('暂停') : tr('播放'),
                      onPressed: () => unawaited(session.toggle()),
                    ),
                    if (session.hasNext)
                      PlayerIconButton(
                        icon: Icons.skip_next,
                        size: 26,
                        tooltip: tr('下一个'),
                        onPressed: () => unawaited(session.playNext()),
                      ),
                    if (session.story?.canGoBack ?? false)
                      PlayerIconButton(
                        icon: Icons.undo,
                        tooltip: tr('回到上一个选择'),
                        onPressed: () => unawaited(session.storyBack()),
                      ),
                    const SizedBox(width: NekoSpace.sm),
                    if (fullscreen && box.maxWidth >= 860) ...[
                      _buildClock(context),
                      _buildChapters(context),
                      ..._buildDanmakuButtons(),
                      const SizedBox(width: NekoSpace.sm),
                      Expanded(
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 560),
                            child: widget.danmakuInput(context),
                          ),
                        ),
                      ),
                    ] else
                      Expanded(
                        child: Align(
                          alignment: Alignment.centerLeft,
                          // 窗口特别窄、文字又放大时缩小，不把右边的按钮挤出去
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                _buildClock(context),
                                if (box.maxWidth >= 480) _buildChapters(context),
                                if (fullscreen) ..._buildDanmakuButtons(),
                              ],
                            ),
                          ),
                        ),
                      ),
                    const SizedBox(width: NekoSpace.sm),
                    if (box.maxWidth >= 480 && (session.subtitles.isNotEmpty || session.subtitlesFailed || _canMakeSubtitles))
                      _buildSubtitleButton(),
                    _buildQualityButton(context),
                    _buildRateButton(context),
                    _buildVolumeButton(),
                    PlayerIconButton(
                      icon: fullscreen ? Icons.fullscreen_exit : Icons.fullscreen,
                      size: 26,
                      tooltip: fullscreen ? tr('退出全屏') : tr('全屏'),
                      onPressed: widget.onToggleFullscreen,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  /// 全屏看不到播放器下面的弹幕栏，开关、设置和输入框都挪进控制条。
  List<Widget> _buildDanmakuButtons() => [
    const SizedBox(width: NekoSpace.md),
    PlayerIconButton(
      icon: settings.danmaku.enabled ? Icons.subtitles : Icons.subtitles_off_outlined,
      tooltip: settings.danmaku.enabled ? tr('弹幕开') : tr('弹幕关'),
      onPressed: _toggleDanmaku,
    ),
    PlayerIconButton(icon: Icons.tune, size: 20, tooltip: tr('弹幕设置'), onPressed: widget.onDanmakuSettings),
  ];

  Widget _buildClock(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([shownPosition, dragPreview]),
    builder: (context, _) {
      final drag = dragPreview.value;
      final shown = drag == null
          ? shownPosition.value
          : Duration(milliseconds: (session.duration.inMilliseconds * drag).round());
      return Text(
        '${formatDuration(shown.inSeconds)} / ${formatDuration(session.duration.inSeconds)}',
        maxLines: 1,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
          color: Colors.white,
          fontWeight: FontWeight.w400,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      );
    },
  );

  Widget _barLabel(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 8),
    child: Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: Theme.of(context).textTheme.labelLarge?.copyWith(fontSize: 13, color: Colors.white),
    ),
  );

  /// 缓冲卡住时画面中间的转圈和下载速度；卡久了给一个直接打开清晰度的按钮。
  Widget _buildBuffering(BuildContext context) => StallBuilder(
    stalled: session.stalled,
    builder: (context, stage) {
      // 正在挑清晰度时缓冲好了，也等挑完再收起
      if (stage == StallStage.none && !_bufferPopup) return const SizedBox.shrink();
      final source = session.source;
      final lower = source != null && source.acceptQuality.any((qn) => qn < source.quality);
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const IgnorePointer(child: CircularProgressIndicator(color: Colors.white70)),
          const SizedBox(height: NekoSpace.sm),
          if (session.bufferSpeed case final speed?)
            IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(color: const Color(0x80000000), borderRadius: BorderRadius.circular(20)),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: NekoSpace.md, vertical: 4),
                  child: ValueListenableBuilder<int?>(
                    valueListenable: speed,
                    builder: (context, value, _) => Text(
                      bufferingLabel(value),
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(color: Colors.white),
                    ),
                  ),
                ),
              ),
            ),
          if (lower && (stage == StallStage.long || _bufferPopup)) ...[
            const SizedBox(height: NekoSpace.sm),
            Material(
              color: const Color(0x52FFFFFF),
              borderRadius: BorderRadius.circular(20),
              child: _buildQualityButton(
                context,
                label: tr('网速较慢，降低画质'),
                onOpenChanged: (open) {
                  setState(() => _bufferPopup = open);
                  _onPopup(open);
                },
              ),
            ),
          ],
        ],
      );
    },
  );

  Widget _buildQualityButton(BuildContext context, {String? label, ValueChanged<bool>? onOpenChanged}) {
    final current = session.source?.quality ?? settings.quality;
    return PlayerPopup(
      tooltip: tr('清晰度'),
      onOpenChanged: onOpenChanged ?? _onPopup,
      button: _barLabel(context, label ?? qualityLabel(current)),
      popup: (context, close) => PlayerMenuList(
        width: 168,
        items: [
          // 只列服务端对当前账号真正提供的档位，避免选了 1080P 实际还是 720P
          for (final qn
              in (session.source?.acceptQuality.isNotEmpty ?? false)
                  ? session.source!.acceptQuality
                  : const [80, 64, 32, 16])
            PlayerMenuItem(
              label: session.source?.labelFor(qn) ?? qualityLabel(qn),
              selected: qn == current,
              onTap: () {
                close();
                unawaited(session.selectQuality(qn));
              },
            ),
        ],
        footer: BiliSession.instance.account.isLogin
            ? null
            : Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
                child: Text(
                  tr('登录后可播放 1080P / 4K、发送弹幕，并同步收藏与历史。'),
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(color: Colors.white60, height: 1.45),
                ),
              ),
      ),
    );
  }

  bool get _canMakeSubtitles => LyricMaker.instance?.supported == true && session.asTrack != null;

  /// 菜单最后的「生成字幕」；正在做时是进度和取消。
  List<PlayerMenuItem> _makerItems(VoidCallback close) {
    final maker = LyricMaker.instance;
    final track = session.asTrack;
    if (maker == null || track == null || !maker.supported) return const [];
    final job = maker.jobFor(lyricKey(track));
    if (job != null) {
      return [
        PlayerMenuItem(label: lyricJobLabel(maker, job), selected: false, onTap: () {}),
        PlayerMenuItem(label: tr('取消生成'), selected: false, onTap: () => maker.cancel(job.key)),
      ];
    }
    if (session.extraSubtitles.any((track) => track.language == 'neko-${LyricOrigin.generated.name}')) return const [];
    return [
      PlayerMenuItem(
        label: tr('生成字幕'),
        selected: false,
        onTap: () {
          close();
          unawaited(requestLyrics(context, maker, LyricJob(track, video: true)));
        },
      ),
    ];
  }

  Widget _buildSubtitleButton() => PlayerPopup(
    tooltip: tr('字幕'),
    onOpenChanged: (open) {
      if (open) unawaited(session.loadExtraSubtitles());
      _onPopup(open);
    },
    button: Icon(
      session.subtitle == null ? Icons.closed_caption_off_outlined : Icons.closed_caption_rounded,
      color: Colors.white,
      size: 22,
    ),
    popup: (context, close) => ListenableBuilder(
      listenable: Listenable.merge([session, LyricMaker.instance]),
      builder: (context, _) => PlayerMenuList(
      width: 208,
      items: [
        if (session.subtitlesFailed)
          PlayerMenuItem(
            label: tr('没取到字幕，点击重试'),
            selected: false,
            onTap: () {
              close();
              unawaited(session.loadSubtitles());
            },
          ),
        if (session.subtitles.isNotEmpty || session.extraSubtitles.isNotEmpty)
          for (final track in [null, ...session.subtitles, ...session.extraSubtitles])
            PlayerMenuItem(
              label: track?.name ?? tr('关闭字幕'),
              selected: track == session.subtitle,
              onTap: () {
                close();
                unawaited(session.selectSubtitle(track));
              },
            ),
        if (session.subtitles.isNotEmpty || session.extraSubtitles.isNotEmpty)
          PlayerMenuItem(
            label: tr('保存字幕'),
            selected: false,
            onTap: () {
              close();
              // 菜单自己的 context 关掉就失效了，存好以后没法提示
              unawaited(saveVideoSubtitle(this.context, session));
            },
          ),
        ..._makerItems(close),
      ],
      ),
    ),
  );

  /// 正放到哪一段；点开能跳到别的段。
  Widget _buildChapters(BuildContext context) {
    final chapters = session.chapters;
    if (chapters.isEmpty) return const SizedBox.shrink();
    return ValueListenableBuilder<int>(
      valueListenable: session.chapterIndex,
      builder: (context, current, _) => PlayerPopup(
        tooltip: tr('章节'),
        onOpenChanged: _onPopup,
        button: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 220),
          child: _barLabel(context, chapters[math.max(0, current)].title),
        ),
        popup: (context, close) => PlayerMenuList(
          width: 280,
          items: [
            for (final (index, chapter) in chapters.indexed)
              PlayerMenuItem(
                label: chapter.title,
                time: formatDuration(chapter.start.inSeconds),
                selected: index == current,
                onTap: () {
                  close();
                  unawaited(session.seek(chapter.start));
                },
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildRateButton(BuildContext context) => PlayerPopup(
    tooltip: tr('倍速'),
    onOpenChanged: _onPopup,
    button: _barLabel(context, settings.rate == 1 ? tr('倍速') : '${settings.rate}x'),
    popup: (context, close) => PlayerMenuList(
      width: 84,
      items: [
        for (final rate in const [3.0, 2.0, 1.5, 1.25, 1.0, 0.75, 0.5])
          PlayerMenuItem(
            label: '${rate}x',
            selected: rate == settings.rate,
            onTap: () {
              close();
              session.setRate(rate);
            },
          ),
      ],
    ),
  );

  Widget _buildVolumeButton() => PlayerPopup(
    tooltip: settings.muted ? tr('取消静音') : tr('静音'),
    onOpenChanged: _onPopup,
    onPressed: session.toggleMute,
    button: Icon(
      session.volume == 0
          ? Icons.volume_off_rounded
          : session.volume < 50
          ? Icons.volume_down_rounded
          : Icons.volume_up_rounded,
      color: Colors.white,
      size: 22,
    ),
    popup: (context, _) => PlayerVolumePanel(session: session),
  );
}

/// 控制条的淡入淡出；隐藏时不接收点击。
class _Reveal extends StatelessWidget {
  const _Reveal({required this.visible, required this.child});

  final bool visible;
  final Widget child;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    ignoring: !visible,
    child: AnimatedOpacity(
      opacity: visible ? 1 : 0,
      duration: const Duration(milliseconds: 180),
      child: Material(type: MaterialType.transparency, child: child),
    ),
  );
}
