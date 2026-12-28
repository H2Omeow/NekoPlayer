import 'dart:async';

import 'package:flutter/material.dart';

import '../../i18n/tr.dart';
import '../../video/bili_client.dart';
import '../../video/bili_feedback.dart';
import '../../video/bili_replies.dart';
import '../neko_theme.dart';
import '../widgets/settings_list.dart';
import 'video_dynamic_card.dart';
import 'video_feedback.dart';
import 'video_hub.dart';
import 'video_music_actions.dart';

/// 里面的视频卡片菜单带「不感兴趣」「举报」。只有推荐类的列表放，收藏、历史里没有意义。
class VideoFeedbackScope extends InheritedWidget {
  const VideoFeedbackScope({super.key, required super.child});

  static bool of(BuildContext context) => context.getInheritedWidgetOfExactType<VideoFeedbackScope>() != null;

  @override
  bool updateShouldNotify(VideoFeedbackScope old) => false;
}

/// 用浏览器打开；打不开时说一声。
Future<void> openVideoWeb(BuildContext context, String url) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final opened = await openBiliWeb(Uri.parse(url)).catchError((_) => false);
  if (!opened) {
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(tr('没有能打开网页的软件'))));
  }
}

/// 先在本机记下，立刻就不显示；登录了再告诉 B 站，没成功也不影响。
void hideVideo(BuildContext context, VideoHub hub, BiliVideo video, {required bool wholeUp}) {
  wholeUp ? hub.local.hideUp(video.upMid) : hub.local.hideVideo(video.bvid);
  showVideoToast(
    context,
    wholeUp ? tr('以后不再显示 {name} 的视频', {'name': video.upName}) : tr('以后不再显示这个视频'),
  );
  if (hub.client.session.account.isLogin) {
    unawaited(hub.client.dislike(video, wholeUp: wholeUp).catchError((_) {}));
  }
}

/// 视频卡片和播放页「更多」共用的几项。
List<PopupMenuEntry<VoidCallback>> videoFeedbackItems(BuildContext context, VideoHub hub, BiliVideo video) => [
  musicMenuItem(
    context,
    Icons.visibility_off_outlined,
    tr('不感兴趣'),
    () => hideVideo(context, hub, video, wholeUp: false),
  ),
  if (video.upMid > 0)
    musicMenuItem(
      context,
      Icons.person_off_outlined,
      tr('不看这个 UP 主'),
      () => hideVideo(context, hub, video, wholeUp: true),
    ),
  musicMenuItem(context, Icons.flag_outlined, tr('举报'), () => unawaited(openVideoWeb(context, videoReportPage(video)))),
];

/// 视频设置里的「清空不感兴趣记录」。
class HiddenVideosTile extends StatelessWidget {
  const HiddenVideosTile({super.key, required this.hub});

  final VideoHub hub;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: hub.local,
    builder: (context, _) {
      final local = hub.local;
      final empty = local.hiddenCount == 0;
      return SettingsTile(
        title: tr('清空「不感兴趣」记录'),
        subtitle: empty
            ? tr('还没有隐藏过视频、UP 主或评论')
            : tr('已隐藏 {videos} 个视频、{ups} 个 UP 主、{comments} 条评论', {
                'videos': local.videos.length,
                'ups': local.ups.length,
                'comments': local.comments.length,
              }),
        onTap: empty ? null : () => unawaited(_confirm(context)),
      );
    },
  );

  Future<void> _confirm(BuildContext context) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('清空「不感兴趣」记录')),
        content: Text(tr('清空后，之前隐藏的视频、UP 主和评论会重新显示。')),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: Text(tr('取消'))),
          FilledButton(onPressed: () => Navigator.of(context).pop(true), child: Text(tr('清空'))),
        ],
      ),
    );
    if (sure == true) hub.local.clearHidden();
  }
}

/// 选原因再举报一条评论。
Future<void> reportComment(BuildContext context, BiliClient client, int aid, BiliReply reply) => showDialog<void>(
  context: context,
  builder: (_) => ReportCommentDialog(client: client, aid: aid, reply: reply),
);

class ReportCommentDialog extends StatefulWidget {
  const ReportCommentDialog({super.key, required this.client, required this.aid, required this.reply});

  final BiliClient client;
  final int aid;
  final BiliReply reply;

  @override
  State<ReportCommentDialog> createState() => _ReportCommentDialogState();
}

class _ReportCommentDialogState extends State<ReportCommentDialog> {
  final detail = TextEditingController();
  ReportReason? reason;
  bool sending = false;
  String? problem;

  bool get _ready => !sending && reason != null && (reason != ReportReason.other || detail.text.trim().isNotEmpty);

  @override
  void dispose() {
    detail.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      sending = true;
      problem = null;
    });
    try {
      await widget.client.reportComment(widget.aid, widget.reply.rpid, reason!, detail: detail.text.trim());
      if (!mounted) return;
      showVideoToast(context, tr('已经举报'));
      Navigator.of(context).pop();
    } catch (error) {
      if (mounted) {
        setState(() {
          sending = false;
          problem = biliActionError(widget.client, tr('举报'), error);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('举报 {name} 的评论', {'name': widget.reply.uname}), maxLines: 2, overflow: TextOverflow.ellipsis),
    content: SizedBox(
      width: 380,
      child: SingleChildScrollView(
        child: RadioGroup<ReportReason>(
          groupValue: reason,
          onChanged: (value) => setState(() => reason = value),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final item in ReportReason.values)
                RadioListTile(
                  value: item,
                  title: Text(tr(item.label)),
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  visualDensity: VisualDensity.compact,
                ),
              if (reason == ReportReason.other)
                TextField(
                  controller: detail,
                  maxLength: 200,
                  maxLines: 3,
                  minLines: 1,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(labelText: tr('说说是什么问题')),
                ),
              if (problem case final text?)
                Padding(
                  padding: const EdgeInsets.only(top: NekoSpace.sm),
                  child: Text(text, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                ),
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(tr('取消'))),
      FilledButton(
        onPressed: _ready ? () => unawaited(_submit()) : null,
        child: Text(sending ? tr('正在提交…') : tr('举报')),
      ),
    ],
  );
}
