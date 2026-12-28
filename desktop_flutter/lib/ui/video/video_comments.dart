import 'dart:async';

import 'package:flutter/material.dart';

import '../../i18n/tr.dart';
import '../../video/bili_client.dart';
import '../../video/bili_replies.dart';
import '../../video/bili_upload.dart';
import '../../video/reply_locator.dart';
import '../neko_theme.dart';
import 'video_badges.dart';
import 'video_comment_text.dart';
import 'video_feedback.dart';
import 'video_feedback_menu.dart';
import 'video_hub.dart';
import 'video_images.dart';
import 'video_music_actions.dart';
import 'video_skeletons.dart';
import 'video_widgets.dart';

/// 楼中楼展开后的状态。
class _Thread {
  List<BiliReply> items = const [];
  int page = 0;
  int total = 0;
  bool loading = false;
  bool failed = false;

  /// 从中间某条开始看时，前面还有这么多页没取。
  int earlierPages = 0;

  /// 和点的那条在同一页、排在它前面的；已经取到，点「查看前面的回复」就露出来。
  List<BiliReply> held = const [];
  bool loadingEarlier = false;
  bool earlierFailed = false;

  /// 点的那一条，刚出现时亮一下。
  int focused = 0;

  /// 点的那条没找到。
  bool missing = false;

  bool get hasEarlier => earlierPages > 0 || held.isNotEmpty;
  int get skipped => earlierPages * BiliReplyApi.pageSize + held.length;
  bool get hasMore => skipped + items.length < total;
}

/// 视频下面的评论区：发评论、热门 / 最新、点赞、回复、楼中楼。
class VideoComments extends StatefulWidget {
  const VideoComments({super.key, required this.hub, required this.aid, this.count = 0, this.upMid = 0, this.onSeek});

  final VideoHub hub;
  final int aid;

  /// 视频信息里的评论总数；评论接口返回之前先用它。
  final int count;
  final int upMid;

  /// 点了正文里的时间点；为空时时间点只是普通文字。
  final ValueChanged<Duration>? onSeek;

  @override
  State<VideoComments> createState() => _VideoCommentsState();
}

class _VideoCommentsState extends State<VideoComments> {
  BiliClient get client => widget.hub.client;

  BiliReplySort sort = BiliReplySort.hot;
  List<BiliReply> top = const [];
  List<BiliReply> items = const [];
  late int total = widget.count;
  late int upMid = widget.upMid;
  int next = 0;
  bool isEnd = false;
  bool loading = false;
  Object? failure;
  int _generation = 0;

  final threads = <int, _Thread>{};
  final _liking = <int>{};

  /// 正在回复谁；[_replyRoot] 是所在的那一楼。
  BiliReply? _replyTarget;
  int _replyRoot = 0;

  /// 没登录时只给看几条，登录以后要从头再取。
  late final StreamSubscription<BiliAccount> _accounts;
  late bool _member;

  @override
  void initState() {
    super.initState();
    _member = client.session.account.isLogin;
    _accounts = client.session.changes.listen((account) {
      if (account.isLogin == _member) return;
      _member = account.isLogin;
      unawaited(_load(reset: true));
    });
    widget.hub.local.addListener(_onHidden);
    unawaited(_load(reset: true));
  }

  void _onHidden() => setState(() {});

  bool _shown(BiliReply reply) => !widget.hub.local.comments.contains(reply.rpid);

  @override
  void didUpdateWidget(VideoComments old) {
    super.didUpdateWidget(old);
    // 评论比视频信息先到时，信息里的内容后补上
    if (total == 0) total = widget.count;
    if (upMid == 0) upMid = widget.upMid;
  }

  @override
  void dispose() {
    widget.hub.local.removeListener(_onHidden);
    unawaited(_accounts.cancel());
    super.dispose();
  }

  Future<void> _load({bool reset = false}) async {
    if (!reset && (loading || isEnd)) return;
    final generation = reset ? ++_generation : _generation;
    setState(() {
      loading = true;
      failure = null;
      if (reset) {
        top = const [];
        items = const [];
        threads.clear();
        next = 0;
        isEnd = false;
        _replyTarget = null;
      }
    });
    try {
      final page = await client.replies.page(widget.aid, sort: sort, next: next);
      if (!mounted || generation != _generation) return;
      setState(() {
        if (reset) top = [for (final reply in page.top) _trimmed(reply)];
        final known = {for (final reply in items) reply.rpid, for (final reply in top) reply.rpid};
        items = [
          ...items,
          for (final reply in page.items)
            if (known.add(reply.rpid)) _trimmed(reply),
        ];
        next = page.next;
        isEnd = page.isEnd || page.items.isEmpty;
        if (page.total > 0) total = page.total;
        if (page.upMid > 0) upMid = page.upMid;
        loading = false;
      });
    } catch (error) {
      if (!mounted || generation != _generation) return;
      // 评论是打开页面时自动加载的，失败在原处显示并给重试，不弹提示打扰
      setState(() {
        loading = false;
        failure = error;
      });
    }
  }

  static BiliReply _trimmed(BiliReply reply) =>
      reply.replies.length > 3 ? reply.copyWith(replies: reply.replies.take(3).toList()) : reply;

  /// 把某条评论在所有出现的地方（置顶、列表、预览、展开的楼中楼）一起换掉。
  void _replace(int rpid, BiliReply Function(BiliReply) change) {
    BiliReply apply(BiliReply reply) {
      final changed = reply.rpid == rpid ? change(reply) : reply;
      return changed.replies.any((item) => item.rpid == rpid)
          ? changed.copyWith(replies: [for (final item in changed.replies) item.rpid == rpid ? change(item) : item])
          : changed;
    }

    top = top.map(apply).toList();
    items = items.map(apply).toList();
    for (final thread in threads.values) {
      thread.items = thread.items.map(apply).toList();
    }
  }

  bool _requireLogin(String action) {
    if (client.session.account.isLogin) return true;
    showBiliActionError(context, client, action, const BiliException('', -101));
    return false;
  }

  Future<void> _toggleLike(BiliReply reply) async {
    if (_liking.contains(reply.rpid) || !_requireLogin(tr('点赞'))) return;
    final liked = !reply.liked;
    _liking.add(reply.rpid);
    // 先改界面，失败再改回去
    setState(
      () => _replace(
        reply.rpid,
        (item) => item.copyWith(liked: liked, like: (item.like + (liked ? 1 : -1)).clamp(0, 1 << 31)),
      ),
    );
    try {
      await client.replies.like(widget.aid, reply.rpid, liked: liked);
    } catch (error) {
      if (!mounted) return;
      setState(() => _replace(reply.rpid, (item) => item.copyWith(liked: reply.liked, like: reply.like)));
      showBiliActionError(context, client, tr('点赞'), error);
    } finally {
      _liking.remove(reply.rpid);
    }
  }

  void _startReply(BiliReply target, int root) {
    if (!_requireLogin(tr('回复'))) return;
    setState(() {
      _replyTarget = target;
      _replyRoot = root;
    });
  }

  /// 发出去返回 true，输入框据此清空。
  Future<bool> _send(String text, List<UploadedPicture> pictures, {BiliReply? target, int root = 0}) async {
    final action = target == null ? tr('评论') : tr('回复');
    if (!_requireLogin(action)) return false;
    try {
      final message = _messageFor(text, target);
      final added = await client.replies.add(
        widget.aid,
        message,
        root: root,
        parent: target?.rpid ?? 0,
        pictures: pictures,
      );
      if (!mounted) return true;
      setState(() {
        total += 1;
        if (target == null) {
          items = [added, ...items];
        } else {
          final thread = threads[root];
          _replace(root, (item) => item.copyWith(replyCount: item.replyCount + 1, replies: [...item.replies, added]));
          if (thread != null) {
            thread.items = [...thread.items, added];
            thread.total += 1;
          }
          _replyTarget = null;
        }
      });
      // 有的地方不收图片：文字发出去了，图没了，要说清楚
      final lost = pictures.isNotEmpty && added.pictures.isEmpty;
      showVideoToast(
        context,
        lost
            ? tr('评论已发送，但 B 站没有收下图片')
            : target == null
            ? tr('评论已发送')
            : tr('回复已发送'),
      );
      return true;
    } catch (error) {
      if (mounted) showBiliActionError(context, client, action, error);
      return false;
    }
  }

  /// 回复楼中楼里的人时要在前面写明是回复谁。这是 B 站约定的格式，会发出去，不能跟着界面语言翻译。
  static String _messageFor(String text, BiliReply? target) =>
      target != null && target.root > 0 ? '回复 @${target.uname} :$text' : text;

  Future<void> _loadThread(BiliReply root) async {
    final thread = threads.putIfAbsent(root.rpid, _Thread.new);
    if (thread.loading) return;
    final generation = _generation;
    setState(() {
      thread.loading = true;
      thread.failed = false;
    });
    try {
      final page = await client.replies.thread(widget.aid, root.rpid, page: thread.page + 1);
      if (!mounted || generation != _generation) return;
      setState(() {
        final known = {for (final reply in thread.items) reply.rpid};
        thread
          ..items = [
            ...thread.items,
            for (final reply in page.items)
              if (known.add(reply.rpid)) reply,
          ]
          ..page += 1
          // 有的回复被删了或折叠了，总数永远凑不齐；这一页没有新内容就算到底
          ..total = page.items.isEmpty ? thread.skipped + thread.items.length : page.total
          ..loading = false;
      });
    } catch (_) {
      if (!mounted || generation != _generation) return;
      setState(() {
        thread.loading = false;
        thread.failed = true;
      });
    }
  }

  /// 点了预览里的 [target]：从它那里开始显示。
  Future<void> _openThreadAt(BiliReply root, BiliReply target) async {
    if (threads.containsKey(root.rpid)) return;
    final thread = threads[root.rpid] = _Thread();
    final generation = _generation;
    bool stale() => !mounted || generation != _generation || threads[root.rpid] != thread;
    setState(() => thread.loading = true);
    try {
      final found = await locateReply(
        target,
        root.replyCount,
        (page) => client.replies.thread(widget.aid, root.rpid, page: page),
      );
      if (stale()) return;
      if (found == null) {
        // 被删了之类的：从头显示，说明一声
        thread
          ..missing = true
          ..loading = false;
        await _loadThread(root);
        return;
      }
      setState(
        () => thread
          ..items = found.content.items.sublist(found.index)
          ..held = found.content.items.sublist(0, found.index)
          ..earlierPages = found.page - 1
          ..page = found.page
          ..total = found.content.total
          ..focused = target.rpid
          ..loading = false,
      );
    } catch (_) {
      if (!mounted || stale()) return;
      setState(() => threads.remove(root.rpid));
      showVideoToast(context, tr('没加载出来，再点一次试试'));
    }
  }

  Future<void> _loadEarlier(BiliReply root, _Thread thread) async {
    if (thread.loadingEarlier) return;
    if (thread.held.isNotEmpty) {
      setState(() {
        thread.items = [...thread.held, ...thread.items];
        thread.held = const [];
      });
      return;
    }
    setState(() {
      thread.loadingEarlier = true;
      thread.earlierFailed = false;
    });
    try {
      final page = await client.replies.thread(widget.aid, root.rpid, page: thread.earlierPages);
      if (!mounted) return;
      setState(() {
        final known = {for (final reply in thread.items) reply.rpid};
        thread
          ..items = [
            for (final reply in page.items)
              if (known.add(reply.rpid)) reply,
            ...thread.items,
          ]
          ..earlierPages -= 1;
      });
    } catch (_) {
      if (mounted) setState(() => thread.earlierFailed = true);
    }
    if (mounted) setState(() => thread.loadingEarlier = false);
  }

  void _hide(BiliReply reply) {
    widget.hub.local.hideComment(reply.rpid);
    showVideoToast(context, tr('不再显示这条评论，可以在视频设置里清空记录'));
  }

  void _report(BiliReply reply) {
    if (_requireLogin(tr('举报'))) unawaited(reportComment(context, client, widget.aid, reply));
  }

  void _collapse(BiliReply root) => setState(() => threads.remove(root.rpid));

  void _openUser(BiliReply reply) => widget.hub.openSpace(context, reply.mid, name: reply.uname, face: reply.face);

  @override
  Widget build(BuildContext context) {
    final empty = items.isEmpty && top.isEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildHeader(context),
        const SizedBox(height: NekoSpace.sm),
        ReplyComposer(
          key: const ValueKey('comment-composer'),
          face: client.session.account.face,
          hint: client.session.account.isLogin ? tr('发一条友善的评论') : tr('登录后可以发评论'),
          client: client,
          canAttach: () => _requireLogin(tr('评论')),
          onSend: _send,
        ),
        const SizedBox(height: NekoSpace.sm),
        if (empty && loading)
          const CommentsSkeleton()
        else if (empty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: NekoSpace.xxl),
            child: Center(child: _buildEmpty(context)),
          )
        else ...[
          for (final reply in top)
            if (_shown(reply)) _buildComment(context, reply, pinned: true),
          for (final reply in items)
            if (_shown(reply)) _buildComment(context, reply),
          _buildFooter(context),
        ],
      ],
    );
  }

  Widget _buildHeader(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    Widget tab(BiliReplySort value, String label) => InkWell(
      borderRadius: BorderRadius.circular(4),
      onTap: () {
        if (sort == value) return;
        sort = value;
        unawaited(_load(reset: true));
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: Text(
          label,
          style: theme.textTheme.labelLarge?.copyWith(
            fontSize: 13,
            color: sort == value ? colors.onSurface : colors.onSurfaceVariant,
            fontWeight: sort == value ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: NekoSpace.sm),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: NekoSpace.sm,
        children: [
          Text(tr('评论'), style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w500)),
          if (total > 0)
            Text(formatCount(total), style: theme.textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant)),
          const SizedBox(width: NekoSpace.md),
          tab(BiliReplySort.hot, tr('热门')),
          tab(BiliReplySort.latest, tr('最新')),
        ],
      ),
    );
  }

  Widget _buildEmpty(BuildContext context) {
    if (failure != null) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            biliErrorText(failure!),
            textAlign: TextAlign.center,
            style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
          ),
          const SizedBox(height: NekoSpace.sm),
          TextButton.icon(
            onPressed: () => unawaited(_load(reset: true)),
            icon: const Icon(Icons.refresh, size: 16),
            label: Text(tr('重试')),
          ),
        ],
      );
    }
    return Text(tr('还没有评论'), style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant));
  }

  Widget _buildFooter(BuildContext context) {
    if (isEnd && failure == null) {
      final guest = !client.session.account.isLogin && items.length < total;
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: NekoSpace.lg),
        child: Center(
          child: guest
              ? TextButton(onPressed: () => showBiliLogin(context, client), child: Text(tr('登录后可查看更多评论')))
              : Text(
                  tr('没有更多评论了'),
                  style: Theme.of(
                    context,
                  ).textTheme.labelMedium?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                ),
        ),
      );
    }
    return Center(
      child: TextButton(
        onPressed: loading ? null : () => unawaited(_load()),
        child: Text(
          loading
              ? tr('加载中…')
              : failure != null
              ? tr('加载失败，点击重试')
              : tr('加载更多评论'),
        ),
      ),
    );
  }

  Widget _buildComment(BuildContext context, BiliReply reply, {bool pinned = false}) {
    final theme = Theme.of(context);
    final thread = threads[reply.rpid];
    return Padding(
      key: ValueKey('comment-${reply.rpid}'),
      padding: const EdgeInsets.only(top: NekoSpace.lg),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildAvatar(reply, 20),
          const SizedBox(width: NekoSpace.md),
          Expanded(
            child: Container(
              padding: const EdgeInsets.only(bottom: NekoSpace.lg),
              decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5))),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildName(context, reply),
                  const SizedBox(height: 6),
                  CommentText(
                    message: reply.message,
                    emotes: reply.emotes,
                    animatedEmotes: reply.animatedEmotes,
                    pinned: pinned,
                    onSeek: widget.onSeek,
                    style: theme.textTheme.bodyMedium?.copyWith(height: 1.6),
                  ),
                  if (reply.pictures.isNotEmpty) ...[
                    const SizedBox(height: NekoSpace.sm),
                    ImageThumbs(
                      urls: [for (final picture in reply.pictures) picture.url],
                      aspect: reply.pictures.first.aspect,
                    ),
                  ],
                  const SizedBox(height: 6),
                  _buildActions(context, reply, reply.rpid),
                  if (reply.upLiked || reply.upReplied) _buildUpMarks(context, reply),
                  if (reply.replies.isNotEmpty || thread != null || reply.replyCount > 0)
                    _buildReplies(context, reply, thread),
                  if (_replyTarget != null && _replyRoot == reply.rpid)
                    Padding(
                      padding: const EdgeInsets.only(top: NekoSpace.md),
                      child: ReplyComposer(
                        key: ValueKey('reply-${_replyTarget!.rpid}'),
                        face: client.session.account.face,
                        hint: tr('回复 @{name}', {'name': _replyTarget!.uname}),
                        autofocus: true,
                        reserved: _messageFor('', _replyTarget).length,
                        onCancel: () => setState(() => _replyTarget = null),
                        client: client,
                        onSend: (text, pictures) => _send(text, pictures, target: _replyTarget, root: _replyRoot),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAvatar(BiliReply reply, double radius) => InkWell(
    customBorder: const CircleBorder(),
    onTap: reply.mid > 0 ? () => _openUser(reply) : null,
    child: VideoAvatar(url: reply.face, radius: radius),
  );

  Widget _buildName(BuildContext context, BiliReply reply) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Row(
      children: [
        Flexible(
          child: InkWell(
            borderRadius: BorderRadius.circular(4),
            onTap: reply.mid > 0 ? () => _openUser(reply) : null,
            child: Text(
              reply.uname,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelLarge?.copyWith(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: reply.vip ? colors.primary : colors.onSurfaceVariant,
              ),
            ),
          ),
        ),
        const SizedBox(width: 6),
        LevelBadge(reply.level),
        if (upMid > 0 && reply.mid == upMid) ...[const SizedBox(width: 4), SmallBadge.up(context)],
      ],
    );
  }

  Widget _buildActions(BuildContext context, BiliReply reply, int root) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final style = theme.textTheme.labelMedium?.copyWith(color: colors.onSurfaceVariant, fontWeight: FontWeight.w400);
    return Wrap(
      spacing: NekoSpace.md,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          [formatCommentTime(reply.ctime), reply.location].where((part) => part.isNotEmpty).join(' · '),
          style: style,
        ),
        Semantics(
          button: true,
          selected: reply.liked,
          label: tr('点赞'),
          child: InkWell(
            key: ValueKey('like-${reply.rpid}'),
            borderRadius: BorderRadius.circular(4),
            onTap: () => unawaited(_toggleLike(reply)),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    reply.liked ? Icons.thumb_up : Icons.thumb_up_outlined,
                    size: 15,
                    color: reply.liked ? colors.primary : colors.onSurfaceVariant,
                  ),
                  if (reply.like > 0) ...[
                    const SizedBox(width: 4),
                    Text(formatCount(reply.like), style: reply.liked ? style?.copyWith(color: colors.primary) : style),
                  ],
                ],
              ),
            ),
          ),
        ),
        InkWell(
          key: ValueKey('answer-${reply.rpid}'),
          borderRadius: BorderRadius.circular(4),
          onTap: () => _startReply(reply, root),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
            child: Text(tr('回复'), style: style),
          ),
        ),
        SizedBox(
          width: 28,
          height: 24,
          child: PopupMenuButton<VoidCallback>(
            key: ValueKey('more-${reply.rpid}'),
            tooltip: tr('更多'),
            padding: EdgeInsets.zero,
            iconSize: 16,
            icon: Icon(Icons.more_vert, color: colors.onSurfaceVariant),
            onSelected: (run) => run(),
            itemBuilder: (_) => [
              musicMenuItem(context, Icons.visibility_off_outlined, tr('不看这条'), () => _hide(reply)),
              musicMenuItem(context, Icons.flag_outlined, tr('举报'), () => _report(reply)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildUpMarks(BuildContext context, BiliReply reply) {
    final colors = Theme.of(context).colorScheme;
    Widget mark(String label) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(color: colors.primary.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(4)),
      child: Text(label, style: Theme.of(context).textTheme.labelSmall?.copyWith(color: colors.primary)),
    );
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Wrap(
        spacing: 6,
        runSpacing: 4,
        children: [if (reply.upLiked) mark(tr('UP 主觉得很赞')), if (reply.upReplied) mark(tr('UP 主回复了'))],
      ),
    );
  }

  Widget _buildReplies(BuildContext context, BiliReply root, _Thread? thread) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final link = theme.textTheme.labelLarge?.copyWith(fontSize: 13, color: colors.primary);
    Widget button(String label, VoidCallback? onTap) => InkWell(
      borderRadius: BorderRadius.circular(4),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Text(label, style: onTap == null ? link?.copyWith(color: colors.onSurfaceVariant) : link),
      ),
    );

    // 展开后第一页还没到时，先继续显示预览的几条
    final preview = thread == null || thread.items.isEmpty;
    final shown = (preview ? root.replies : thread.items).where(_shown);
    return Container(
      margin: const EdgeInsets.only(top: NekoSpace.sm),
      padding: const EdgeInsets.fromLTRB(NekoSpace.md, NekoSpace.sm, NekoSpace.md, NekoSpace.sm),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(NekoRadius.control),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (thread != null && thread.missing)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text(
                tr('没找到这条回复，可能已经被删了，从头开始显示'),
                style: theme.textTheme.labelMedium?.copyWith(color: colors.onSurfaceVariant),
              ),
            ),
          if (thread != null && thread.hasEarlier)
            Align(
              alignment: Alignment.centerLeft,
              child: button(
                thread.loadingEarlier
                    ? tr('加载中…')
                    : thread.earlierFailed
                    ? tr('加载失败，点击重试')
                    : tr('查看前面的回复'),
                thread.loadingEarlier ? null : () => unawaited(_loadEarlier(root, thread)),
              ),
            ),
          for (final reply in shown)
            _ReplyRow(
              key: ValueKey('sub-${reply.rpid}'),
              highlighted: thread?.focused == reply.rpid,
              // 只露出几条时，点哪条就从哪条开始看
              onTap: thread == null && root.replyCount > root.replies.length
                  ? () => unawaited(_openThreadAt(root, reply))
                  : null,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildAvatar(reply, 12),
                  const SizedBox(width: NekoSpace.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Padding(padding: const EdgeInsets.only(top: 3), child: _buildName(context, reply)),
                        const SizedBox(height: 3),
                        CommentText(
                          message: reply.message,
                          emotes: reply.emotes,
                          animatedEmotes: reply.animatedEmotes,
                          onSeek: widget.onSeek,
                          style: theme.textTheme.bodyMedium?.copyWith(fontSize: 13.5, height: 1.55),
                        ),
                        if (reply.pictures.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          ImageThumbs(
                            urls: [for (final picture in reply.pictures) picture.url],
                            aspect: reply.pictures.first.aspect,
                            size: 80,
                          ),
                        ],
                        _buildActions(context, reply, root.rpid),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          Wrap(
            spacing: NekoSpace.lg,
            children: [
              if (thread == null && root.replyCount > root.replies.length)
                button(tr('共 {count} 条回复', {'count': root.replyCount}), () => unawaited(_loadThread(root)))
              else if (thread != null) ...[
                if (thread.loading)
                  button(tr('加载中…'), null)
                else if (thread.failed)
                  button(tr('加载失败，点击重试'), () => unawaited(_loadThread(root)))
                else if (thread.hasMore)
                  button(tr('查看更多回复'), () => unawaited(_loadThread(root))),
                button(tr('收起'), () => _collapse(root)),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

/// 一条楼中楼回复；从它开始看时底色亮一下再褪掉。
class _ReplyRow extends StatelessWidget {
  const _ReplyRow({super.key, required this.highlighted, required this.onTap, required this.child});

  final bool highlighted;
  final VoidCallback? onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final padded = Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: child);
    final row = onTap == null
        ? padded
        : InkWell(borderRadius: BorderRadius.circular(6), onTap: onTap, child: padded);
    if (!highlighted) return row;
    final color = Theme.of(context).colorScheme.primary;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: .2, end: 0),
      duration: const Duration(milliseconds: 2400),
      curve: const Interval(.5, 1),
      builder: (_, alpha, child) => DecoratedBox(
        decoration: BoxDecoration(color: color.withValues(alpha: alpha), borderRadius: BorderRadius.circular(6)),
        child: child,
      ),
      child: row,
    );
  }
}
