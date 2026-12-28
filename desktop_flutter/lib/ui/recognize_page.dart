import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../i18n/tr.dart';
import '../recognize/recognize_controller.dart';
import '../recognize/song_recognizer.dart';
import '../recognize/sound_recorder.dart';
import '../stats/stats_data.dart';
import 'neko_theme.dart';
import 'stats/stats_text.dart';
import 'widgets/artwork.dart';
import 'widgets/page_layout.dart';
import 'widgets/song_row.dart';

/// 听歌识曲。离开这一页就停下。
class RecognizePage extends StatefulWidget {
  const RecognizePage({super.key, required this.controller, required this.onPlay, required this.onSearch});

  final RecognizeController controller;

  /// 找到能放的就放，返回 false 是没找到。
  final Future<bool> Function(RecognizedSong song) onPlay;
  final void Function(RecognizedSong song) onSearch;

  @override
  State<RecognizePage> createState() => _RecognizePageState();
}

class _RecognizePageState extends State<RecognizePage> {
  /// 正在找哪一首来放。
  RecognizedSong? _finding;

  @override
  void dispose() {
    WidgetsBinding.instance.addPostFrameCallback((_) => widget.controller.stop());
    super.dispose();
  }

  Future<void> _play(RecognizedSong song) async {
    if (_finding != null) return;
    setState(() => _finding = song);
    final messenger = ScaffoldMessenger.maybeOf(context);
    var found = false;
    try {
      found = await widget.onPlay(song);
    } catch (_) {
      // 和没找到一样处理
    }
    if (!mounted) return;
    setState(() => _finding = null);
    if (found) return;
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(tr('没有找到能直接放的，可以自己搜搜看')),
          action: SnackBarAction(label: tr('搜索'), onPressed: () => widget.onSearch(song)),
        ),
      );
  }

  void _copy(RecognizedSong song) {
    Clipboard.setData(ClipboardData(text: '${song.title} - ${song.artist}'));
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(tr('已复制'))));
  }

  void _clear() {
    final controller = widget.controller;
    final before = controller.history;
    controller.clearHistory();
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(tr('已清空')),
          action: SnackBarAction(
            label: tr('撤销'),
            // 清空以后又认出来的留着
            onPressed: () => controller.restore([...controller.history, ...before]),
          ),
        ),
      );
  }

  List<SongAction> _actions(RecognizedSong song) => [
    SongAction(tr('搜索'), Icons.search_rounded, () => widget.onSearch(song)),
    SongAction(tr('复制歌名'), Icons.copy_rounded, () => _copy(song)),
    SongAction(tr('从列表里删掉'), Icons.delete_outline_rounded, () => widget.controller.remove(song)),
  ];

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final controller = widget.controller;
      final theme = Theme.of(context);
      final faded = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
      return Scaffold(
        appBar: AppBar(title: Text(tr('听歌识曲'))),
        body: PanelPage(
          children: [
            Align(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 720),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: _parts(context, controller, faded)),
              ),
            ),
          ],
        ),
      );
    },
  );

  List<Widget> _parts(BuildContext context, RecognizeController controller, TextStyle? faded) => [
    const SizedBox(height: NekoSpace.sm),
    Center(
      child: Wrap(
        spacing: NekoSpace.sm,
        children: [
          for (final (source, label) in [
            (SoundSource.computer, tr('这台电脑放的声音')),
            (SoundSource.microphone, tr('麦克风')),
          ])
            ChoiceChip(label: Text(label), selected: controller.source == source, onSelected: (_) => controller.choose(source)),
        ],
      ),
    ),
    const SizedBox(height: NekoSpace.lg),
    Center(child: _ListenButton(controller: controller)),
    const SizedBox(height: NekoSpace.lg),
    _status(context),
    if (controller.song case final song? when controller.stage == RecognizeStage.found) ...[
      const SizedBox(height: NekoSpace.lg),
      _Found(
        song: song,
        finding: _finding != null,
        onPlay: () => _play(song),
        onSearch: () => widget.onSearch(song),
        onCopy: () => _copy(song),
      ),
    ],
    if (controller.history.isNotEmpty) ...[
      SectionHeader(tr('认出过的歌'), action: TextButton(onPressed: _clear, child: Text(tr('清空')))),
      for (final song in controller.history)
        SongRow(
          key: ValueKey(song.at.millisecondsSinceEpoch),
          title: song.title,
          subtitle: [song.artist, _when(song.at)].where((part) => part.isNotEmpty).join(' · '),
          artwork: song.artwork,
          onTap: () => _play(song),
          actions: _actions(song),
          trailing: identical(_finding, song)
              ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : null,
        ),
    ],
    const SizedBox(height: NekoSpace.xl),
    Text(tr('由 Shazam 识别。只把声纹发过去查歌名，录音不保存，也不上传；声纹还原不出原来的声音。'), style: faded, textAlign: TextAlign.center),
  ];

  static String _when(DateTime at) {
    final now = DateTime.now();
    final sameDay = at.year == now.year && at.month == now.month && at.day == now.day;
    return sameDay ? DateFormat.Hm().format(at) : statDate(StatDates.of(at), DateFormat.yMMMd);
  }

  Widget _status(BuildContext context) {
    final controller = widget.controller;
    final computer = controller.source == SoundSource.computer;
    final (title, hint) = switch (controller.stage) {
      RecognizeStage.idle => (tr('点一下，听听这是什么歌'), computer ? tr('浏览器和其他软件放的也能认') : tr('离声音近一点更容易认出来')),
      RecognizeStage.opening || RecognizeStage.waiting => (tr('在等声音…'), computer ? tr('先让电脑放出声音来') : tr('离声音近一点更容易认出来')),
      RecognizeStage.listening => (tr('正在听…'), tr('一般几秒就好，最多 12 秒')),
      RecognizeStage.found => (tr('认出来了'), ''),
      RecognizeStage.missed => (tr('没认出来'), tr('换一段旋律清楚的地方再试；翻唱和现场版不一定认得出')),
      RecognizeStage.failed => (controller.message, tr('点一下再试')),
    };
    final theme = Theme.of(context);
    return Semantics(
      liveRegion: true,
      child: Column(
        children: [
          Text(title, style: theme.textTheme.titleLarge, textAlign: TextAlign.center),
          if (hint.isNotEmpty) ...[
            const SizedBox(height: NekoSpace.xs),
            Text(hint, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant), textAlign: TextAlign.center),
          ],
        ],
      ),
    );
  }
}

class _Found extends StatelessWidget {
  const _Found({required this.song, required this.finding, required this.onPlay, required this.onSearch, required this.onCopy});

  final RecognizedSong song;
  final bool finding;
  final VoidCallback onPlay;
  final VoidCallback onSearch;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(NekoSpace.lg),
        child: Row(
          children: [
            Artwork(size: 112, url: song.artwork, label: song.title, radius: NekoRadius.card),
            const SizedBox(width: NekoSpace.lg),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.only(top: NekoSpace.xs),
                          child: Text(song.title, style: theme.textTheme.titleLarge, maxLines: 2, overflow: TextOverflow.ellipsis),
                        ),
                      ),
                      IconButton(tooltip: tr('复制歌名'), onPressed: onCopy, icon: const Icon(Icons.copy_rounded, size: 20)),
                    ],
                  ),
                  Text(
                    song.artist,
                    style: theme.textTheme.bodyLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: NekoSpace.md),
                  Wrap(
                    spacing: NekoSpace.sm,
                    runSpacing: NekoSpace.sm,
                    children: [
                      FilledButton.icon(
                        onPressed: finding ? null : onPlay,
                        icon: finding
                            ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Icons.play_arrow_rounded),
                        label: Text(tr('播放')),
                      ),
                      OutlinedButton.icon(onPressed: onSearch, icon: const Icon(Icons.search_rounded, size: 18), label: Text(tr('搜索'))),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 中间的大圆按钮：听的时候外面的圈跟着声音大小动，细圈是录了多少。
class _ListenButton extends StatefulWidget {
  const _ListenButton({required this.controller});
  final RecognizeController controller;

  @override
  State<_ListenButton> createState() => _ListenButtonState();
}

class _ListenButtonState extends State<_ListenButton> with SingleTickerProviderStateMixin {
  static const _size = 132.0;
  static const _room = 240.0;
  late final AnimationController _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 2400));

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_follow);
    WidgetsBinding.instance.addPostFrameCallback((_) => _follow());
  }

  /// 不听的时候不动，免得一直重画。
  void _follow() {
    if (!mounted) return;
    final moving = widget.controller.busy && !MediaQuery.disableAnimationsOf(context);
    if (moving && !_pulse.isAnimating) _pulse.repeat();
    if (!moving && _pulse.isAnimating) _pulse.stop();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_follow);
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final colors = Theme.of(context).colorScheme;
    final busy = controller.busy;
    return SizedBox.square(
      dimension: _room,
      child: RepaintBoundary(
        child: CustomPaint(
          painter: _Ripples(
            pulse: _pulse,
            level: controller.level,
            progress: controller.progress,
            active: busy,
            color: colors.primary,
            inner: _size / 2,
          ),
          child: Center(
            child: Semantics(
              button: true,
              label: busy ? tr('停止') : tr('开始听'),
              child: Tooltip(
                message: busy ? tr('停止') : tr('开始听'),
                child: Material(
                  color: colors.primary,
                  shape: const CircleBorder(),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: busy ? controller.stop : controller.start,
                    child: SizedBox.square(
                      dimension: _size,
                      child: Icon(busy ? Icons.stop_rounded : Icons.graphic_eq_rounded, size: 56, color: colors.onPrimary),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Ripples extends CustomPainter {
  _Ripples({
    required this.pulse,
    required this.level,
    required this.progress,
    required this.active,
    required this.color,
    required this.inner,
  }) : super(repaint: Listenable.merge([pulse, level, progress]));

  final Animation<double> pulse;
  final ValueNotifier<double> level;
  final ValueNotifier<double> progress;
  final bool active;
  final Color color;
  final double inner;

  @override
  void paint(Canvas canvas, Size size) {
    if (!active) return;
    final center = size.center(Offset.zero);
    final outer = size.shortestSide / 2;
    canvas.drawCircle(center, inner + 6 + level.value * (outer - inner - 6) * .7, Paint()..color = color.withValues(alpha: .16));
    for (var ring = 0; ring < 2; ring++) {
      final at = (pulse.value + ring / 2) % 1;
      canvas.drawCircle(
        center,
        inner + 4 + at * (outer - inner - 6),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = color.withValues(alpha: .35 * (1 - at)),
      );
    }
    if (progress.value > 0) {
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: inner + 5),
        -pi / 2,
        2 * pi * progress.value,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..strokeCap = StrokeCap.round
          ..color = color,
      );
    }
  }

  @override
  bool shouldRepaint(_Ripples old) => old.active != active || old.color != color;
}
