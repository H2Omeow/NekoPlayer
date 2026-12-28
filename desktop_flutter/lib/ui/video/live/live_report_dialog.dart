import 'dart:async';

import 'package:flutter/material.dart';

import '../../../i18n/tr.dart';
import '../../../video/bili_live.dart';
import '../../neko_theme.dart';
import '../video_badges.dart';
import '../video_feedback.dart';
import 'live_session.dart';
import 'live_widgets.dart';

/// 举报直播间：选一个理由，可以补充说明。交不上去时还能去网页上举报。
Future<void> showLiveReport(BuildContext context, LiveSession session) async {
  final message = await showDialog<String>(context: context, builder: (_) => _ReportDialog(session: session));
  if (message != null && context.mounted) showVideoToast(context, message);
}

class _ReportDialog extends StatefulWidget {
  const _ReportDialog({required this.session});

  final LiveSession session;

  @override
  State<_ReportDialog> createState() => _ReportDialogState();
}

class _ReportDialogState extends State<_ReportDialog> {
  final detail = TextEditingController();
  List<String>? reasons;
  String reason = '';
  String? error;
  bool sending = false;

  int get room => widget.session.realId;

  @override
  void initState() {
    super.initState();
    unawaited(
      widget.session.client.live
          .reportReasons(room)
          .then(
            (value) {
              if (mounted) setState(() => reasons = value);
            },
            onError: (Object failure) {
              if (mounted) setState(() => error = biliErrorText(failure));
            },
          ),
    );
  }

  @override
  void dispose() {
    detail.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    setState(() {
      sending = true;
      error = null;
    });
    try {
      final said = await widget.session.client.live.report(room, reason, detail.text.trim());
      if (mounted) Navigator.of(context).pop(said.isEmpty ? tr('举报已提交') : said);
    } catch (failure) {
      if (!mounted) return;
      setState(() {
        sending = false;
        error = biliActionError(widget.session.client, tr('举报'), failure);
      });
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('举报直播间')),
    content: SizedBox(
      width: 460,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (reasons == null && error == null) Text(tr('加载中…')),
            Wrap(
              spacing: NekoSpace.sm,
              runSpacing: NekoSpace.sm,
              children: [
                for (final item in reasons ?? const <String>[])
                  ChoiceChip(
                    label: Text(item),
                    selected: item == reason,
                    showCheckmark: false,
                    onSelected: (_) => setState(() => reason = item),
                  ),
              ],
            ),
            const SizedBox(height: NekoSpace.md),
            TextField(
              controller: detail,
              maxLength: 200,
              minLines: 2,
              maxLines: 5,
              decoration: InputDecoration(hintText: tr('补充说明（可以不填）')),
            ),
            if (error case final reason?)
              Text(reason, style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(onPressed: () => unawaited(openWeb(context, liveLink(room))), child: Text(tr('去网页举报'))),
      TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(tr('取消'))),
      FilledButton(onPressed: reason.isEmpty || sending ? null : () => unawaited(_send()), child: Text(tr('提交'))),
    ],
  );
}
