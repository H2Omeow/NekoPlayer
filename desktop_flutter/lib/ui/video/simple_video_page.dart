import 'dart:async';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart' hide Track;
import 'package:media_kit_video/media_kit_video.dart';

import '../../desktop_integration.dart' show VideoRemote;
import '../../diagnostics/crash_log.dart';
import '../../diagnostics/mpv_logging.dart';
import '../../domain/library.dart' show Track;
import '../../domain/online_music.dart' show MusicSearchException;
import '../../i18n/tr.dart';
import '../../playback/desktop_video_controller.dart';
import '../../stats/stats_center.dart';
import '../neko_theme.dart';
import '../widgets/settings_list.dart';

/// 只有一个画面的视频页：平台的 MV 和本地视频。B 站视频有自己的页面。
class SimpleVideoPage extends StatefulWidget {
  const SimpleVideoPage({
    super.key,
    required this.id,
    required this.title,
    this.artist = '',
    required this.source,
    required this.volume,
    this.start = Duration.zero,
    this.onRemote,
    this.actions,
    this.track,
  });

  final String id;
  final String title;
  final String artist;

  /// 地址或文件路径。网上的地址会过期，重试时重新取一个。
  final Future<String> Function({required bool retrying}) source;
  final double volume;
  final Duration start;

  /// 开着时交给媒体键和系统媒体面板，关掉时给 null。
  final void Function(VideoRemote? video)? onRemote;

  /// 标题栏右边的按钮；[position] 是现在放到哪了。
  final List<Widget> Function(BuildContext context, Duration Function() position)? actions;

  /// 本地视频是哪个文件，记统计用；MV 没有。
  final Track? track;

  @override
  State<SimpleVideoPage> createState() => _SimpleVideoPageState();
}

class _SimpleVideoPageState extends State<SimpleVideoPage> {
  late final Player player;
  late final VideoController video;
  late final List<StreamSubscription<void>> subscriptions;
  late Future<void> ready;
  late final remote = _Remote(player, widget);
  late final stopStats = StatsCenter.current?.followRemote(remote, track: widget.track);
  String? error;
  Duration troubleAt = Duration.zero;

  @override
  void initState() {
    super.initState();
    player = Player(
      configuration: const PlayerConfiguration(
        title: 'NekoPlayer MV',
        bufferSize: 16 * 1024 * 1024,
        logLevel: mpvLogConfigurationLevel,
      ),
    );
    video = createDesktopVideoController(
      player,
      onOutputError: () => showTrouble(tr('视频解码失败，请检查视频地址与播放依赖。')),
    );
    subscriptions = [
      attachMpvLog(player, 'mpv-video'),
      player.stream.error.listen((message) {
        CrashLog.error('mpv-video', 'playback error: $message');
        showTrouble(tr('视频解码失败，请检查视频地址与播放依赖。'));
      }),
      player.stream.playing.listen((_) {
        widget.onRemote?.call(remote);
        remote.moved();
      }),
      // 报过错但还在往前放，就是自己好了
      player.stream.position.listen((position) {
        remote.moved();
        if (error != null && position - troubleAt > const Duration(seconds: 1)) {
          setState(() => error = null);
        }
      }),
    ];
    stopStats;
    ready = open();
  }

  void showTrouble(String message) {
    if (!mounted) return;
    setState(() {
      error = message;
      troubleAt = player.state.position;
    });
  }

  Future<void> open({Duration? resumeAt}) async {
    try {
      await video.platform.future;
      final source = await widget.source(retrying: resumeAt != null);
      if (!mounted) return;
      await player.setVolume(widget.volume.clamp(0, 100));
      await player.open(Media(source, start: resumeAt ?? widget.start));
    } catch (failure, stack) {
      CrashLog.error(
        'mpv-video',
        'Video open failed',
        error: failure,
        stack: stack,
      );
      showTrouble(
        failure is MusicSearchException
            ? failure.message
            : tr('视频无法播放，请稍后重试。'),
      );
    }
  }

  void retry() {
    final at = player.state.position;
    setState(() => error = null);
    ready = ready.then((_) => open(resumeAt: at));
  }

  @override
  void dispose() {
    stopStats?.call();
    for (final subscription in subscriptions) {
      unawaited(subscription.cancel());
    }
    // 离开时界面树是锁定的，放到之后再通知
    final onRemote = widget.onRemote;
    scheduleMicrotask(() => onRemote?.call(null));
    // The Video widget is already unmounted here; wait for any pending open
    // before tearing down libmpv and the render context.
    unawaited(
      ready.then((_) => player.dispose()).catchError((
        Object failure,
        StackTrace stack,
      ) {
        CrashLog.error(
          'mpv-video',
          'Video player dispose failed',
          error: failure,
          stack: stack,
        );
      }),
    );
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    appBar: AppBar(
      title: Text(widget.title),
      actions: [
        ...?widget.actions?.call(context, () => player.state.position),
        const SizedBox(width: NekoSpace.sm),
      ],
    ),
    body: Stack(
      children: [
        Video(controller: video),
        if (error case final message?)
          Center(
            child: Padding(
              padding: const EdgeInsets.all(NekoSpace.xl),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  InlineNotice(message, error: true),
                  const SizedBox(height: NekoSpace.md),
                  FilledButton.tonalIcon(
                    onPressed: retry,
                    icon: const Icon(Icons.refresh, size: 18),
                    label: Text(tr('重试')),
                  ),
                ],
              ),
            ),
          ),
      ],
    ),
  );
}

/// 正在放的视频，给媒体键和系统媒体面板用。
class _Remote extends ChangeNotifier implements VideoRemote {
  _Remote(this._player, this._page);

  final Player _player;
  final SimpleVideoPage _page;

  void moved() => notifyListeners();

  @override
  Listenable get progress => this;
  @override
  String get id => _page.id;
  @override
  String get title => _page.title;
  @override
  String get artist => _page.artist;
  @override
  bool get playing => _player.state.playing;
  @override
  Duration get position => _player.state.position;
  @override
  Duration get duration => _player.state.duration;
  @override
  double get volume => _player.state.volume;
  @override
  double get rate => _player.state.rate;

  @override
  Future<void> play() => _player.play();
  @override
  Future<void> pause() => _player.pause();
  @override
  Future<void> toggle() => _player.playOrPause();
  @override
  Future<void> next() async {}
  @override
  Future<void> previous() async {}
  @override
  Future<void> seek(Duration position) => _player.seek(position);
  @override
  void setVolume(double value) => unawaited(_player.setVolume(value.clamp(0, 100)));
  @override
  void setRate(double value) => unawaited(_player.setRate(value.clamp(0.5, 3)));
}
