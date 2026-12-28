import 'dart:async';

import 'package:flutter/material.dart';

import '../../data/social_community_repository.dart';
import '../../domain/social_community.dart';
import '../../i18n/tr.dart';
import '../../social_controller.dart';
import '../neko_theme.dart';
import 'social_widgets.dart';

String _reasonLabel(String reason) => switch (reason) {
  'spam' => tr('广告或刷屏'),
  'abuse' => tr('骂人或骚扰'),
  'porn' => tr('色情'),
  'illegal' => tr('违法'),
  'copyright' => tr('侵权'),
  _ => tr('其他'),
};

/// 举报。[target] 是种类加编号：动态直接用它的编号，回复 r、私信 m、歌曲评论 c、用户 u。
Future<void> showReportDialog(BuildContext context, SocialController social, String target) => showDialog<void>(
  context: context,
  builder: (_) => _ReportDialog(social: social, target: target),
);

class _ReportDialog extends StatefulWidget {
  const _ReportDialog({required this.social, required this.target});
  final SocialController social;
  final String target;

  @override
  State<_ReportDialog> createState() => _ReportDialogState();
}

class _ReportDialogState extends State<_ReportDialog> {
  final note = TextEditingController();
  String? reason;
  String? error;
  bool busy = false;

  @override
  void dispose() {
    note.dispose();
    super.dispose();
  }

  Future<void> send() async {
    setState(() {
      busy = true;
      error = null;
    });
    String? failure;
    try {
      await widget.social.repository.report(widget.target, reason!, note.text.trim());
    } catch (error) {
      failure = socialFailure(error);
    }
    if (!mounted) return;
    if (failure == null) {
      Navigator.of(context).pop();
      widget.social.onSnack?.call(tr('举报已提交，处理好了会通知你'));
      return;
    }
    setState(() {
      busy = false;
      error = failure;
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('举报')),
    scrollable: true,
    content: SizedBox(
      width: 420,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SocialChoice(
            title: tr('有什么问题？'),
            options: [for (final value in reportReasons) (value, _reasonLabel(value))],
            selected: reason,
            onSelect: busy ? null : (value) => setState(() => reason = value),
          ),
          const SizedBox(height: NekoSpace.lg),
          TextField(
            controller: note,
            maxLength: 300,
            minLines: 2,
            maxLines: 4,
            decoration: InputDecoration(hintText: tr('补充说明（可选）'), border: const OutlineInputBorder()),
          ),
          if (error != null) Text(error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: busy ? null : () => Navigator.of(context).pop(), child: Text(tr('取消'))),
      FilledButton(onPressed: busy || reason == null ? null : () => unawaited(send()), child: Text(tr('提交'))),
    ],
  );
}
