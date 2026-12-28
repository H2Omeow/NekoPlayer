import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../i18n/tr.dart';
import '../../video/advanced_danmaku.dart';
import '../../video/bili_client.dart';
import '../../video/bili_danmaku_send.dart';
import '../neko_theme.dart';
import 'advanced_danmaku_layer.dart';
import 'danmaku_style_panel.dart';
import 'video_feedback.dart';

/// 正在编的高级弹幕。编辑面板改它，画面上的预览读它。
class AdvancedEditorState extends ChangeNotifier {
  AdvancedEditorState({String text = '', required this.cid})
    : body = AdvancedDanmaku(
        text: text.isEmpty ? tr('在这里写弹幕') : text,
        from: const Offset(.2, .3),
        to: const Offset(.6, .3),
        lifeMs: 4000,
        moveMs: 2000,
      );

  /// 给哪一 P 编的；中途换了视频就作废。
  final int cid;

  AdvancedDanmaku body;
  int size = 36;
  int color = 0xFFFFFF;

  /// 直接改原文；读不懂时画面上仍是上一次能读懂的样子。
  final raw = TextEditingController();
  bool rawOpen = false;
  bool rawBroken = false;

  /// 正在画面上画路径。
  bool drawing = false;

  /// 每点一次预览加一，从头放一遍。
  int playCount = 0;

  /// 不预览时把字停在哪一刻：刚出现时，或者移动完。
  bool showEnd = false;

  void edit(AdvancedDanmaku Function(AdvancedDanmaku) change) => update(() {
    body = change(body);
    if (rawOpen) raw.text = body.encode();
    rawBroken = false;
  });

  void update(VoidCallback change) {
    change();
    notifyListeners();
  }

  void openRaw(bool open) => update(() {
    rawOpen = open;
    rawBroken = false;
    if (open) raw.text = body.encode();
  });

  void typeRaw(String text) => update(() {
    final parsed = AdvancedDanmaku.parse(text);
    rawBroken = parsed == null;
    if (parsed != null) body = parsed;
  });

  void preview() => update(() {
    drawing = false;
    playCount++;
  });

  /// 发出去的正文。直接写的原文原样发，不替人改格式。
  String get content => rawOpen && !rawBroken ? raw.text : body.encode();
  bool get sendable => !rawBroken && body.text.trim().isNotEmpty;

  @override
  void dispose() {
    raw.dispose();
    super.dispose();
  }
}

/// 画在视频画面上的预览：拖「起」「终」两个点改位置，或者直接画出路径。只在本机画，不会发出去。
class AdvancedPreview extends StatefulWidget {
  const AdvancedPreview({super.key, required this.state});

  final AdvancedEditorState state;

  @override
  State<AdvancedPreview> createState() => _AdvancedPreviewState();
}

class _AdvancedPreviewState extends State<AdvancedPreview> with SingleTickerProviderStateMixin {
  AdvancedEditorState get state => widget.state;
  late final AnimationController clock = AnimationController(vsync: this)
    ..addStatusListener((status) {
      if (status == AnimationStatus.completed) clock.reset();
    });
  late int _played = state.playCount;
  List<Offset>? _stroke;
  Offset _grabbed = Offset.zero;
  Offset _start = Offset.zero;
  bool _moveEnd = false;

  @override
  void initState() {
    super.initState();
    state.addListener(_onState);
  }

  @override
  void dispose() {
    state.removeListener(_onState);
    clock.dispose();
    super.dispose();
  }

  void _onState() {
    if (state.playCount == _played) return;
    _played = state.playCount;
    clock.duration = Duration(milliseconds: math.max(1, state.body.lifeMs));
    unawaited(clock.forward(from: 0));
  }

  Offset _ratio(Size size, Offset point) {
    final at = DanmakuStage(size).ratioOf(point);
    return Offset(at.dx.clamp(-.2, 1.2), at.dy.clamp(-.2, 1.2));
  }

  void _down(Size size, Offset local) {
    final at = _ratio(size, local);
    if (state.drawing) {
      _stroke = [at];
      return;
    }
    final stage = DanmakuStage(size);
    final body = state.body;
    _moveEnd = (stage.place(body.to) - local).distance < (stage.place(body.from) - local).distance;
    // 按住的地方和点差一截，整体跟着走，不会一碰就跳过去
    _grabbed = _moveEnd ? body.to : body.from;
    _start = at;
    state.update(() => state.showEnd = _moveEnd);
  }

  void _drag(Size size, Offset local) {
    final at = _ratio(size, local);
    final stroke = _stroke;
    if (stroke != null) {
      // 隔开一点再记，不然一笔下来几百个点，超过长度发不出去
      if ((at - stroke.last).distance > .03 && stroke.length < 40) stroke.add(at);
      if (stroke.length >= 2) {
        state.edit((body) => body.copyWith(path: List.of(stroke), from: stroke.first, to: stroke.last));
      }
      return;
    }
    final next = _grabbed + at - _start;
    state.edit(
      (body) => _moveEnd ? body.copyWith(to: next, path: const []) : body.copyWith(from: next, path: const []),
    );
  }

  void _up() {
    if (_stroke == null) return;
    _stroke = null;
    state.update(() => state.drawing = false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme.bodyMedium;
    return LayoutBuilder(
      builder: (context, box) {
        final size = box.biggest;
        return MouseRegion(
          cursor: state.drawing ? SystemMouseCursors.precise : SystemMouseCursors.move,
          child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: (event) => _down(size, event.localPosition),
            onPointerMove: (event) => _drag(size, event.localPosition),
            onPointerUp: (_) => _up(),
            onPointerCancel: (_) => _up(),
            child: ClipRect(
              child: CustomPaint(
                size: size,
                painter: _PreviewPainter(
                  state: state,
                  clock: clock,
                  style: TextStyle(fontFamily: theme?.fontFamily, fontFamilyFallback: theme?.fontFamilyFallback),
                  accent: Theme.of(context).colorScheme.primary,
                  pixelRatio: MediaQuery.devicePixelRatioOf(context),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _PreviewPainter extends CustomPainter {
  _PreviewPainter({
    required this.state,
    required this.clock,
    required this.style,
    required this.accent,
    required this.pixelRatio,
  }) : super(repaint: Listenable.merge([state, clock]));

  final AdvancedEditorState state;
  final AnimationController clock;
  final TextStyle style;
  final Color accent;
  final double pixelRatio;

  @override
  void paint(Canvas canvas, Size size) {
    var body = state.body;
    final playing = clock.isAnimating;
    // 静止时让半透明的也看得见，不然透明度从 0 开始的弹幕什么都没有
    if (!playing) {
      body = body.copyWith(alphaFrom: math.max(body.alphaFrom, .35), alphaTo: math.max(body.alphaTo, .35));
    }
    final entry = AdvancedEntry(startMs: 0, body: body, color: state.color, fontSize: state.size);
    final layer = AdvancedLayer(entries: [entry], size: size, pixelRatio: pixelRatio, style: style);
    final age = playing
        ? (clock.value * body.lifeMs).round()
        : state.showEnd
        ? body.delayMs + body.moveMs
        : 0;
    layer
      ..paintEntry(canvas, entry, age, 1)
      ..dispose();
    if (playing) return;

    final stage = DanmakuStage(size);
    final points = [for (final point in body.path.isEmpty ? [body.from, body.to] : body.path) stage.place(point)];
    final line = Path()..addPolygon(points, false);
    Paint stroke(Color color, double width) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..color = color;
    canvas
      ..drawPath(line, stroke(const Color(0x80000000), 4))
      ..drawPath(line, stroke(accent, 2));
    for (final (at, label) in [(points.last, tr('终')), (points.first, tr('起'))]) {
      final mark = TextPainter(
        text: TextSpan(text: label, style: style.copyWith(fontSize: 11, color: Colors.white)),
        textDirection: TextDirection.ltr,
      )..layout();
      canvas
        ..drawCircle(at, 13, Paint()..color = const Color(0x80000000))
        ..drawCircle(at, 11, Paint()..color = accent);
      mark
        ..paint(canvas, at - Offset(mark.width / 2, mark.height / 2))
        ..dispose();
    }
  }

  @override
  bool shouldRepaint(_PreviewPainter old) =>
      old.state != state || old.style != style || old.accent != accent || old.pixelRatio != pixelRatio;
}

/// 高级弹幕的编辑面板，浮在播放页右边（窄窗口在画面下面），画面上同时有 [AdvancedPreview]。
class AdvancedDanmakuEditor extends StatefulWidget {
  const AdvancedDanmakuEditor({
    super.key,
    required this.state,
    required this.client,
    required this.sending,
    required this.onSend,
    required this.onClose,
  });

  final AdvancedEditorState state;
  final BiliClient client;
  final bool sending;
  final VoidCallback onSend;
  final VoidCallback onClose;

  @override
  State<AdvancedDanmakuEditor> createState() => _AdvancedDanmakuEditorState();
}

class _AdvancedDanmakuEditorState extends State<AdvancedDanmakuEditor> {
  AdvancedEditorState get state => widget.state;
  late final text = TextEditingController(text: state.body.text);
  final scroll = ScrollController();

  /// null 是还没查到。
  AdvancedPermission? permission;
  Object? problem;
  bool requesting = false;

  @override
  void initState() {
    super.initState();
    unawaited(_check());
  }

  @override
  void dispose() {
    text.dispose();
    scroll.dispose();
    super.dispose();
  }

  Future<void> _check() async {
    setState(() => problem = null);
    try {
      final next = await widget.client.advancedPermission(state.cid);
      if (mounted) setState(() => permission = next);
    } catch (error) {
      if (mounted) setState(() => problem = error);
    }
  }

  Future<void> _request(AdvancedPermission current) async {
    final coins = current.coins;
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('申请发送高级弹幕权限')),
        content: Text(
          coins > 0
              ? tr('申请要花你 B 站账号里的 {count} 个硬币，只对这个视频有效，要等 UP 主同意才能发。UP 主不同意时退不退硬币由 B 站决定。', {'count': coins})
              : tr('这个视频申请不用花硬币，要等 UP 主同意才能发。'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: Text(tr('取消'))),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(coins > 0 ? tr('花 {count} 个硬币申请', {'count': coins}) : tr('申请')),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    setState(() => requesting = true);
    try {
      await widget.client.requestAdvancedPermission(state.cid);
      if (!mounted) return;
      showVideoToast(context, tr('已经申请，等 UP 主同意'));
      unawaited(_check());
    } catch (error) {
      if (mounted) showBiliActionError(context, widget.client, tr('申请'), error);
    } finally {
      if (mounted) setState(() => requesting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surfaceContainerLow,
      elevation: 6,
      borderRadius: BorderRadius.circular(NekoRadius.card),
      clipBehavior: Clip.antiAlias,
      child: ListenableBuilder(
        listenable: state,
        builder: (context, _) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(NekoSpace.lg, NekoSpace.sm, NekoSpace.sm, NekoSpace.sm),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      tr('高级弹幕'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  TextButton(onPressed: state.sendable ? state.preview : null, child: Text(tr('预览'))),
                  FilledButton(
                    onPressed: state.sendable && !widget.sending && (permission?.granted ?? false)
                        ? widget.onSend
                        : null,
                    child: Text(widget.sending ? tr('发送中…') : tr('发送')),
                  ),
                  IconButton(onPressed: widget.onClose, icon: const Icon(Icons.close), tooltip: tr('关闭')),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: Scrollbar(
                controller: scroll,
                child: ListView(
                  controller: scroll,
                  padding: const EdgeInsets.all(NekoSpace.lg),
                  children: _fields(context),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _label(String text) => Padding(
    padding: const EdgeInsets.only(top: NekoSpace.md, bottom: NekoSpace.sm),
    child: Text(
      text,
      style: Theme.of(context).textTheme.labelLarge?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
    ),
  );

  Widget _chip(String label, bool selected, VoidCallback onTap) => ChoiceChip(
    label: Text(label),
    selected: selected,
    showCheckmark: false,
    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
    visualDensity: VisualDensity.compact,
    onSelected: (_) => onTap(),
  );

  Widget _chips(List<Widget> children) => Wrap(spacing: NekoSpace.sm, runSpacing: NekoSpace.sm, children: children);

  List<Widget> _fields(BuildContext context) {
    final custom = !danmakuColors.contains(state.color);
    return [
      ?_permissionCard(context),
      _chips([
        _chip(tr('填参数'), !state.rawOpen, () {
          state.openRaw(false);
          text.text = state.body.text;
        }),
        _chip(tr('改原文'), state.rawOpen, () {
          if (!state.rawOpen) state.openRaw(true);
        }),
      ]),
      const SizedBox(height: NekoSpace.md),
      if (state.rawOpen)
        TextField(
          controller: state.raw,
          minLines: 5,
          maxLines: 12,
          onChanged: state.typeRaw,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(height: 1.5),
          decoration: InputDecoration(
            errorText: state.rawBroken ? tr('格式不对，看不懂这段内容') : null,
            helperText: tr('依次是：起点横、起点纵、透明度、停留秒数、文字、平面旋转、立体旋转、终点横、终点纵、移动毫秒、等待毫秒、描边、字体、匀速、路径'),
            helperMaxLines: 4,
          ),
        )
      else
        ..._parameters(context),
      _label(tr('字号')),
      _chips([
        for (final size in const [12, 16, 18, 25, 36, 45, 64])
          _chip('$size', state.size == size, () => state.update(() => state.size = size)),
      ]),
      _label(tr('颜色')),
      _chips([
        for (final color in danmakuColors)
          ColorDot(
            color: color,
            selected: state.color == color,
            onTap: () => state.update(() => state.color = color),
          ),
        ColorDot(
          color: custom ? state.color : null,
          selected: custom,
          onTap: () async {
            final color = await pickDanmakuColor(context, state.color);
            if (color != null && mounted) state.update(() => state.color = color);
          },
        ),
      ]),
    ];
  }

  Widget? _permissionCard(BuildContext context) {
    final current = permission;
    if (current?.granted ?? false) return null;
    final error = problem;
    return Container(
      margin: const EdgeInsets.only(bottom: NekoSpace.md),
      padding: const EdgeInsets.all(NekoSpace.md),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(NekoRadius.control),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              error != null
                  ? biliActionError(widget.client, tr('查询权限'), error)
                  : current == null
                  ? tr('正在查你能不能在这个视频发高级弹幕…')
                  : current.requested
                  ? tr('已经申请过了，等 UP 主同意后就能发。现在可以先编好、看预览。')
                  : current.open
                  ? tr('要 UP 主同意才能在这个视频发高级弹幕。现在可以先编好、看预览。')
                  : tr('UP 主没有开放高级弹幕申请，这里只能编辑和看预览。'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          if (error != null)
            TextButton(onPressed: () => unawaited(_check()), child: Text(tr('重试')))
          else if (current != null && !current.requested && current.open)
            TextButton(onPressed: requesting ? null : () => unawaited(_request(current)), child: Text(tr('申请权限'))),
        ],
      ),
    );
  }

  List<Widget> _parameters(BuildContext context) {
    final body = state.body;
    String percent(double value) => '${(value * 100).round()}%';
    String seconds(double ms) => tr('{seconds} 秒', {'seconds': AdvancedDanmaku.number(ms / 1000, 1)});
    String degrees(double value) => '${value.round()}°';
    // 时间按 0.1 秒一格
    int tenth(double ms) => (ms / 100).round() * 100;
    void move({Offset? from, Offset? to}) {
      state
        ..showEnd = to != null
        ..edit((body) => body.copyWith(from: from, to: to, path: const []));
    }

    Widget slider(String label, double value, double max, String Function(double) show, ValueChanged<double> onChanged, {double min = 0}) =>
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(child: Text(label, style: Theme.of(context).textTheme.bodySmall)),
                Text(
                  show(value),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.primary),
                ),
              ],
            ),
            SizedBox(
              height: 30,
              child: Slider(value: value.clamp(min, max), min: min, max: max, onChanged: onChanged),
            ),
          ],
        );

    return [
      TextField(
        controller: text,
        minLines: 1,
        maxLines: 5,
        maxLength: 300,
        decoration: InputDecoration(labelText: tr('文字'), counterText: ''),
        onChanged: (value) => state.edit((body) => body.copyWith(text: value)),
      ),
      const SizedBox(height: NekoSpace.sm),
      Text(
        state.drawing ? tr('在画面上按住划一笔，弹幕就沿着这条线走') : tr('在画面上拖「起」和「终」两个点，决定从哪走到哪'),
        style: Theme.of(context).textTheme.bodySmall,
      ),
      const SizedBox(height: NekoSpace.sm),
      _chips([
        _chip(tr('画一条路径'), state.drawing, () => state.update(() => state.drawing = !state.drawing)),
        if (body.path.isNotEmpty)
          _chip(tr('去掉路径'), false, () => state.edit((body) => body.copyWith(path: const []))),
        _chip(
          tr('停在原地'),
          body.path.isEmpty && body.from == body.to,
          () => state.edit((body) => body.copyWith(to: body.from, path: const [])),
        ),
      ]),
      const SizedBox(height: NekoSpace.md),
      slider(tr('起点横向'), body.from.dx, 1, percent, (v) => move(from: Offset(v, body.from.dy))),
      slider(tr('起点纵向'), body.from.dy, 1, percent, (v) => move(from: Offset(body.from.dx, v))),
      slider(tr('终点横向'), body.to.dx, 1, percent, (v) => move(to: Offset(v, body.to.dy))),
      slider(tr('终点纵向'), body.to.dy, 1, percent, (v) => move(to: Offset(body.to.dx, v))),
      slider(tr('显示多久'), body.lifeMs.toDouble(), 10000, seconds, min: 100,
          (v) => state.edit((body) => body.copyWith(lifeMs: tenth(v)))),
      slider(tr('移动多久'), body.moveMs.toDouble(), 10000, seconds,
          (v) => state.edit((body) => body.copyWith(moveMs: tenth(v)))),
      slider(tr('先等多久再动'), body.delayMs.toDouble(), 10000, seconds,
          (v) => state.edit((body) => body.copyWith(delayMs: tenth(v)))),
      slider(tr('出现时的不透明度'), body.alphaFrom, 1, percent, (v) => state.edit((body) => body.copyWith(alphaFrom: v))),
      slider(tr('消失时的不透明度'), body.alphaTo, 1, percent, (v) => state.edit((body) => body.copyWith(alphaTo: v))),
      slider(tr('平面旋转'), body.rotateZ, 360, degrees, (v) => state.edit((body) => body.copyWith(rotateZ: v))),
      slider(tr('立体旋转'), body.rotateY, 360, degrees, (v) => state.edit((body) => body.copyWith(rotateY: v))),
      _label(tr('字体')),
      _chips([
        for (final (font, name) in [('', tr('默认')), ('SimHei', tr('黑体')), ('SimSun', tr('宋体')), ('Consolas', tr('等宽'))])
          _chip(name, body.font == font, () => state.edit((body) => body.copyWith(font: font))),
        _chip(tr('描边'), body.outline, () => state.edit((body) => body.copyWith(outline: !body.outline))),
      ]),
    ];
  }
}
