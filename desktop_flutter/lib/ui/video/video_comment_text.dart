import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../i18n/tr.dart';
import '../../video/bili_replies.dart';
import '../neko_theme.dart';
import 'video_badges.dart';
import 'video_widgets.dart';

/// 评论正文：表情图排在文字里，时间点可以点，超过 6 行先折叠。
class CommentText extends StatefulWidget {
  const CommentText({
    super.key,
    required this.message,
    required this.emotes,
    required this.style,
    this.pinned = false,
    this.onSeek,
  });

  final String message;
  final Map<String, String> emotes;
  final TextStyle? style;

  /// 置顶评论在正文最前面放一个「置顶」。
  final bool pinned;
  final ValueChanged<Duration>? onSeek;

  static const collapsedLines = 6;

  @override
  State<CommentText> createState() => _CommentTextState();
}

class _CommentTextState extends State<CommentText> {
  bool expanded = false;
  late List<ReplySegment> segments = replySegments(widget.message, widget.emotes);
  final _recognizers = <ReplySegment, TapGestureRecognizer>{};

  @override
  void didUpdateWidget(CommentText old) {
    super.didUpdateWidget(old);
    if (old.message == widget.message) return;
    _clearRecognizers();
    segments = replySegments(widget.message, widget.emotes);
  }

  @override
  void dispose() {
    _clearRecognizers();
    super.dispose();
  }

  void _clearRecognizers() {
    for (final recognizer in _recognizers.values) {
      recognizer.dispose();
    }
    _recognizers.clear();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final size = (widget.style?.fontSize ?? 14) * 1.5;
    final children = <InlineSpan>[
      if (widget.pinned)
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Padding(
            padding: const EdgeInsets.only(right: 6),
            child: SmallBadge(tr('置顶'), color: colors.primary, outlined: true),
          ),
        ),
      for (final segment in segments)
        switch (segment) {
          ReplyEmote(:final text, :final url) => WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: Semantics(
              label: text,
              child: SizedBox.square(
                dimension: size,
                child: Image.network(
                  url,
                  headers: biliImageHeaders,
                  fit: BoxFit.contain,
                  errorBuilder: (_, _, _) => const SizedBox.shrink(),
                ),
              ),
            ),
          ),
          ReplyTime(:final text, :final position) when widget.onSeek != null => TextSpan(
            text: text,
            style: TextStyle(color: colors.primary),
            recognizer: _recognizers.putIfAbsent(
              segment,
              () => TapGestureRecognizer()..onTap = () => widget.onSeek?.call(position),
            ),
          ),
          ReplySegment(:final text) => TextSpan(text: text),
        },
    ];
    final span = TextSpan(style: widget.style, children: children);
    return LayoutBuilder(
      builder: (context, box) {
        // 图片没法直接量，用差不多宽的全角字代替，量出来的行数够判断要不要折叠
        final measure = TextPainter(
          text: TextSpan(
            style: widget.style,
            text: [
              if (widget.pinned) '置顶 ',
              for (final segment in segments) segment is ReplyEmote ? '国 ' : segment.text,
            ].join(),
          ),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          maxLines: CommentText.collapsedLines,
        )..layout(maxWidth: box.maxWidth);
        final long = measure.didExceedMaxLines;
        measure.dispose();
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text.rich(
              span,
              maxLines: long && !expanded ? CommentText.collapsedLines : null,
              overflow: long && !expanded ? TextOverflow.ellipsis : null,
            ),
            if (long)
              InkWell(
                borderRadius: BorderRadius.circular(4),
                onTap: () => setState(() => expanded = !expanded),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Text(
                    expanded ? tr('收起') : tr('展开'),
                    style: theme.textTheme.labelLarge?.copyWith(fontSize: 13, color: colors.primary),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// 发评论和回复用的输入框，超过字数上限不让发。
class ReplyComposer extends StatefulWidget {
  const ReplyComposer({
    super.key,
    required this.face,
    required this.hint,
    required this.onSend,
    this.autofocus = false,
    this.reserved = 0,
    this.onCancel,
  });

  final String face;
  final String hint;

  /// 发成功返回 true，输入框才清空。
  final Future<bool> Function(String text) onSend;
  final bool autofocus;

  /// 正文以外还要占的字数（「回复 @名字 :」）。
  final int reserved;
  final VoidCallback? onCancel;

  @override
  State<ReplyComposer> createState() => _ReplyComposerState();
}

class _ReplyComposerState extends State<ReplyComposer> {
  final controller = TextEditingController();
  bool sending = false;

  int get _left => BiliReplyApi.maxLength - widget.reserved - controller.text.trim().length;
  bool get _ready => !sending && controller.text.trim().isNotEmpty && _left >= 0;

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_ready) return;
    setState(() => sending = true);
    final sent = await widget.onSend(controller.text.trim());
    if (!mounted) return;
    setState(() {
      sending = false;
      if (sent) controller.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        VideoAvatar(url: widget.face, radius: widget.onCancel == null ? 20 : 14),
        const SizedBox(width: NekoSpace.md),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: controller,
                autofocus: widget.autofocus,
                minLines: 1,
                maxLines: 6,
                style: theme.textTheme.bodyMedium,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  hintText: widget.hint,
                  isDense: true,
                  filled: true,
                  fillColor: colors.surfaceContainerHigh,
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(NekoRadius.control),
                    borderSide: BorderSide(color: colors.outlineVariant),
                  ),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(NekoRadius.control)),
                ),
              ),
              if (controller.text.isNotEmpty || widget.onCancel != null)
                Padding(
                  padding: const EdgeInsets.only(top: NekoSpace.sm),
                  child: Row(
                    children: [
                      Expanded(
                        child: _left > 100
                            ? const SizedBox.shrink()
                            : Text(
                                _left >= 0
                                    ? tr('还可以输入 {count} 字', {'count': _left})
                                    : tr('超出 {count} 字，发不出去', {'count': -_left}),
                                style: theme.textTheme.labelMedium?.copyWith(
                                  color: _left >= 0 ? colors.onSurfaceVariant : colors.error,
                                ),
                              ),
                      ),
                      if (widget.onCancel != null) ...[
                        TextButton(onPressed: widget.onCancel, child: Text(tr('取消'))),
                        const SizedBox(width: NekoSpace.sm),
                      ],
                      FilledButton(
                        onPressed: _ready ? () => unawaited(_submit()) : null,
                        child: Text(sending ? tr('发送中…') : tr('发送')),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
