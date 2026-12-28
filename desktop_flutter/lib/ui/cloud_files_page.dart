import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../appearance_controller.dart';
import '../cloud/cloud_files_client.dart';
import '../cloud/cloud_public.dart';
import '../cloud/cloud_thumb_cache.dart';
import '../cloud/cloud_thumbs.dart';
import '../cloud/cloud_transfers.dart';
import '../data/account_store.dart';
import '../domain/library.dart' show Track;
import '../domain/social.dart';
import '../player_controller.dart';
import '../social_controller.dart';
import '../i18n/tr.dart';
import 'cloud/cloud_public_tab.dart';
import 'cloud/cloud_quota_tab.dart';
import 'cloud/cloud_share_views.dart';
import 'cloud/cloud_sponsor_tab.dart';
import 'cloud/cloud_thumb.dart';
import 'cloud/cloud_transfers_tab.dart';
import 'cloud/meme_text.dart';
import 'cloud/new_category.dart';
import 'neko_theme.dart';
import 'toast.dart';
import 'widgets/page_layout.dart';
import 'widgets/empty_state.dart';

/// 云存储：公开文件库、文件、传输、分享、额度与赞赏。与 Android 端共用 player.nekoh2o.top 的接口。
class CloudFilesPage extends StatefulWidget {
  const CloudFilesPage({
    super.key,
    required this.accounts,
    this.social,
    this.player,
    this.onLogin,
    this.sharedToken,
    this.transfers,
    this.sponsor = false,
    this.public = false,
  });
  final AccountStore accounts;
  final SocialController? social;

  /// 有播放器时，下载好的音乐可以直接播放。
  final PlayerController? player;

  /// 打开 NekoPlayer 账号登录页；不提供时未登录状态只提示去设置里登录。
  final VoidCallback? onLogin;

  /// 从分享链接打开时带上的口令，加载完直接问要不要下载。
  final String? sharedToken;

  /// 打开就停在赞赏那一页。
  final bool sponsor;

  /// 打开就停在公开文件库。
  final bool public;

  /// 测试时替换传输队列。
  final CloudTransfers? transfers;

  @override
  State<CloudFilesPage> createState() => _CloudFilesPageState();
}

enum _Sort {
  newest('最新上传'),
  name('名称'),
  largest('从大到小');

  const _Sort(this.label);
  final String label;
}

enum _Tab { public, files, transfers, shares, quota, sponsor }

const _pageSize = 100;

class _CloudFilesPageState extends State<CloudFilesPage> with SingleTickerProviderStateMixin {
  // 没登录也能看公开文件库；从分享链接进来的要先登录，直接给登录入口
  late final TabController _tabs = TabController(
    length: _Tab.values.length,
    initialIndex: (widget.sponsor
            ? _Tab.sponsor
            : !widget.public && (_signedIn || widget.sharedToken != null)
            ? _Tab.files
            : _Tab.public)
        .index,
    vsync: this,
  );
  late final CloudTransfers _transfers = widget.transfers ?? CloudTransfers.of(widget.accounts);
  CloudFilesClient get _client => _transfers.client;

  bool _loading = true;
  bool _needSkland = false;
  bool _busy = false;
  String? _error;
  List<CloudFile> _files = const [];
  CloudState? _state;
  List<CloudShare>? _shares;
  late final PublicBrowser _browser = PublicBrowser(_client.publicFiles);
  List<PublicTag> _publicTags = const [];
  MyPublic? _myPublic;
  int _unread = 0;

  final _search = TextEditingController();
  String _category = '';
  _Sort _sort = _Sort.newest;
  int _visible = _pageSize;
  final Set<String> _selected = {};
  bool _selecting = false;

  late int _completed = _transfers.completed;
  late String? _pendingShare = widget.sharedToken;
  late bool _signedIn = widget.accounts.siteToken.isNotEmpty;

  @override
  void initState() {
    super.initState();
    widget.accounts.addListener(_accountsChanged);
    _transfers.addListener(_transfersChanged);
    _tabs.addListener(_tabChanged);
    unawaited(_transfers.load());
    unawaited(CloudThumbCache.shared.trim());
    MemeText.onFound = _found;
    _reload();
    if (_tab == _Tab.public) _loadPublic();
  }

  _Tab get _tab => _Tab.values[_tabs.index];
  void _go(_Tab tab) => _tabs.animateTo(tab.index);

  @override
  void dispose() {
    if (MemeText.onFound == _found) MemeText.onFound = null;
    widget.accounts.removeListener(_accountsChanged);
    _transfers.removeListener(_transfersChanged);
    _tabs.dispose();
    _browser.dispose();
    _search.dispose();
    super.dispose();
  }

  // 在别的页面登录或退出后回来，直接切换状态，不用手动刷新
  void _accountsChanged() {
    final signedIn = widget.accounts.siteToken.isNotEmpty;
    if (signedIn == _signedIn || !mounted) return;
    _signedIn = signedIn;
    _reload();
    if (_tab == _Tab.public) _loadPublic();
  }

  void _transfersChanged() {
    if (!mounted) return;
    if (_transfers.completed != _completed) {
      _completed = _transfers.completed;
      _reload(quiet: true);
    }
    setState(() {});
  }

  void _tabChanged() {
    if (_tabs.indexIsChanging || !mounted) return;
    setState(() {});
    if (_tab == _Tab.public) _loadPublic();
    if (_tab == _Tab.shares) _loadShares();
    if (_tab == _Tab.quota) _reload(quiet: true);
  }

  void _snack(String text, {String? action, VoidCallback? onAction}) {
    if (!mounted) return;
    if (action != null && onAction != null) {
      showActionToast(context, text, label: action, onPressed: (_) => mounted ? onAction() : null);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> _reload({bool quiet = false}) async {
    if (!_signedIn) {
      setState(() {
        _loading = false;
        _needSkland = false;
        _error = null;
        _files = const [];
        _state = null;
        _shares = null;
        _myPublic = null;
      });
      return;
    }
    if (!quiet) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final result = await _client.files();
      if (!mounted) return;
      setState(() {
        _files = result.files;
        _state = result.state;
        _selected.removeWhere((id) => !result.files.any((file) => file.id == id));
        _needSkland = false;
        _error = null;
        _loading = false;
      });
      unawaited(_loadUnread());
      unawaited(_fillThumbs(result.files));
      if (_tab == _Tab.shares) unawaited(_loadShares());
      final token = _pendingShare;
      if (token != null) {
        _pendingShare = null;
        unawaited(_openShared(token));
      }
    } on CloudException catch (error) {
      if (!mounted) return;
      if (quiet) return;
      setState(() {
        _needSkland = error.needSkland;
        _error = error.needSkland ? null : tr(error.message);
        _loading = false;
      });
    }
  }

  /// 以前传的没有缩略图，本机正好有原文件就补上。
  Future<void> _fillThumbs(List<CloudFile> files) async {
    await _transfers.load();
    if (await fillCloudThumbs(_client, files, _transfers.tasks) > 0 && mounted) await _reload(quiet: true);
  }

  Future<void> _loadUnread() async {
    try {
      final notices = await _client.notices();
      if (mounted) setState(() => _unread = notices.unread);
    } on CloudException {
      // 消息只是提醒，拿不到不影响用文件
    }
  }

  Future<void> _loadPublic() async {
    unawaited(_browser.refresh());
    try {
      final tags = await _client.publicTags();
      if (mounted) setState(() => _publicTags = tags);
    } on CloudException {
      // 标签没拿到只是不能筛选，不用打扰
    }
  }

  Future<void> _loadMyPublic() async {
    try {
      final mine = await _client.myPublic();
      if (mounted) setState(() => _myPublic = mine);
    } on CloudException {
      // 服务器还没有公开文件库时，只显示分享链接
    }
  }

  Future<void> _loadShares() async {
    if (!_signedIn || _needSkland) return;
    unawaited(_loadMyPublic());
    try {
      final shares = await _client.shares();
      if (mounted) setState(() => _shares = shares);
    } on CloudException catch (error) {
      if (!mounted) return;
      setState(() => _shares ??= const []);
      _snack(tr(error.message));
    }
  }

  // ---------- 上传下载 ----------

  Future<void> _pickAndUpload() async {
    final picked = await openFiles(acceptedTypeGroups: [XTypeGroup(label: tr('所有文件'))]);
    if (picked.isEmpty || !mounted) return;
    for (final file in picked) {
      await _transfers.upload(file.path, file.name);
    }
    _go(_Tab.transfers);
  }

  Future<String?> _directory() async =>
      AppearanceScope.maybeOf(context)?.downloadDirectory ??
      await getDirectoryPath(confirmButtonText: tr('下载到此文件夹'));

  Future<void> _download(List<CloudFile> files) async {
    final directory = await _directory();
    if (directory == null || !mounted) return;
    for (final file in files) {
      _transfers.download(
        name: file.name,
        size: file.size,
        directory: directory,
        fileId: file.id,
      );
    }
    _stopSelecting();
    _snack(
      tr('已加入下载：{count} 个文件', {'count': files.length}),
      action: tr('查看'),
      onAction: () => _go(_Tab.transfers),
    );
  }

  Future<void> _play(String path) async {
    final player = widget.player;
    if (player == null) return;
    await player.importFiles([path]);
    final index = player.tracks.indexWhere((Track track) => track.path == path);
    if (index < 0) {
      _snack(tr('播放器不支持这种格式'));
      return;
    }
    await player.play([player.tracks[index]], 0);
  }

  Future<void> _pasteShared() async {
    final clipboard = (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
    if (!mounted) return;
    final token = await showDialog<String>(
      context: context,
      builder: (context) => _OpenLinkDialog(
        initial: cloudShareToken(clipboard) == null ? '' : clipboard.trim(),
      ),
    );
    if (token != null) await _openShared(token);
  }

  Future<void> _openShared(String token) async {
    try {
      final file = await _client.shared(token);
      if (!mounted) return;
      final wallpapers = file.wallpaper == null ? null : AppearanceScope.maybeOf(context)?.wallpapers;
      final accepted = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(wallpapers == null ? tr('下载分享的文件') : tr('分享的壁纸')),
          content: Text(
            wallpapers == null
                ? tr('{name}\n{size}，会用你自己的下载额度。', {
                    'name': file.name,
                    'size': formatCloudBytes(file.size),
                  })
                : tr('{name}\n{size}。可以直接存进壁纸库，不占你的云存储空间。', {
                    'name': file.name,
                    'size': formatCloudBytes(file.size),
                  }),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('取消'))),
            if (wallpapers == null)
              FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('下载')))
            else ...[
              TextButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('下载'))),
              FilledButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('存进壁纸库'))),
            ],
          ],
        ),
      );
      if (accepted == null || !mounted) return;
      if (!accepted) {
        await wallpapers!.save(token);
        _snack(tr('已存进我的壁纸库'));
        return;
      }
      final directory = await _directory();
      if (directory == null || !mounted) return;
      _transfers.download(
        name: file.name,
        size: file.size,
        directory: directory,
        shareToken: token,
      );
      _go(_Tab.transfers);
    } on CloudException catch (error) {
      _snack(tr(error.message));
    }
  }

  // ---------- 公开文件库 ----------

  PublicAccess get _access => !_signedIn
      ? PublicAccess.signedOut
      : _needSkland
      ? PublicAccess.needSkland
      : PublicAccess.ready;

  VoidCallback? get _unlock => switch (_access) {
    PublicAccess.signedOut => widget.onLogin,
    PublicAccess.needSkland => _bindSkland,
    PublicAccess.ready => null,
  };

  void _bindSkland() => showDialog<void>(
    context: context,
    builder: (context) => _SklandBindDialog(client: _client, onBound: _reload),
  );

  Future<bool> _confirm(String title, String text, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: SizedBox(width: 420, child: Text(text)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('取消'))),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(action)),
          ],
        ),
      ) ??
      false;

  /// 下载、转存、举报都要登录；没登录时先问要不要去登录。
  Future<bool> _member() async {
    if (_access == PublicAccess.ready) return true;
    if (_access == PublicAccess.needSkland) {
      _bindSkland();
      return false;
    }
    final login = widget.onLogin;
    if (login == null) {
      _snack(tr('请先在“设置 → 账号与同步”中登录 NekoPlayer 账号。'));
    } else if (await _confirm(tr('要先登录'), tr('登录后可以下载、转存，也能公开自己的文件。'), tr('登录'))) {
      login();
    }
    return false;
  }

  /// 执行一次操作，失败时提示原因。
  Future<bool> _attempt(Future<void> Function() work) async {
    try {
      await work();
      return mounted;
    } on CloudException catch (error) {
      _snack(tr(error.message));
      return false;
    }
  }

  Future<void> _downloadPublic(PublicFile file) async {
    if (!await _member() || !mounted) return;
    final accepted = await _confirm(
      tr('下载文件'),
      tr('{name}\n{size}，会用你自己的下载额度。', {'name': file.name, 'size': formatCloudBytes(file.size)}),
      tr('下载'),
    );
    if (!accepted || !mounted) return;
    final directory = await _directory();
    if (directory == null || !mounted) return;
    _transfers.download(
      name: file.name,
      size: file.size,
      directory: directory,
      publicId: file.id,
    );
    _snack(
      tr('已加入下载：{count} 个文件', {'count': 1}),
      action: tr('查看'),
      onAction: () => _go(_Tab.transfers),
    );
  }

  Future<void> _savePublic(PublicFile file) async {
    if (!await _member() || !mounted) return;
    final accepted = await _confirm(
      tr('转存到我的云存储'),
      tr('{name}\n和原文件是同一份，不占你的空间。对方取消公开或删除后，你转存的也会一起消失，到时会有消息告诉你。想一直留着就下载下来。', {
        'name': file.name,
      }),
      tr('转存'),
    );
    if (!accepted || !await _attempt(() => _client.savePublic(file.id))) return;
    _snack(tr('已转存，在「文件」里能看到'));
    _browser.update(file.id, (item) => item.asSaved());
    await _reload(quiet: true);
  }

  Future<void> _reportPublic(PublicFile file) async {
    if (!await _member() || !mounted) return;
    final report = await showDialog<({String reason, String note})>(
      context: context,
      builder: (context) => ReportPublicDialog(file: file),
    );
    if (report == null) return;
    if (await _attempt(() => _client.reportPublic(file.id, report.reason, report.note))) {
      _snack(tr('已举报，谢谢，我们会尽快处理'));
    }
  }

  Future<void> _pickPublic() async {
    // 刚打开时文件还没加载完，别说成没有文件
    if (_files.isEmpty) await _reload(quiet: true);
    if (!mounted) return;
    final file = await showDialog<CloudFile>(
      context: context,
      builder: (context) => PickPublicDialog(files: _files, onUpload: _pickAndUpload),
    );
    if (file != null && mounted) await _publish(file.id, file.name);
  }

  Future<void> _publish(String fileId, String name, {String current = '', NewCategory? note}) async {
    MyPublic? mine;
    if (!await _attempt(() async => mine = await _client.myPublic()) || !mounted) return;
    setState(() => _myPublic = mine);
    if (mine!.banned) {
      _snack(publicBannedText(mine!));
      return;
    }
    final tag = await showDialog<CategoryChoice>(
      context: context,
      builder: (context) => PublishDialog(name: name, mine: mine!, current: current, note: note),
    );
    NewCategory? waiting;
    if (tag == null || !await _attempt(() async => waiting = await _client.publish(fileId, tag))) return;
    _snack([
      current.isEmpty ? tr('已公开，大家都能看到了') : tr('已保存'),
      if (waiting case final waiting?) newCategoryText(waiting),
    ].join('\n'));
    if (_tab == _Tab.public) unawaited(_browser.refresh());
    if (_tab == _Tab.shares) unawaited(_loadMyPublic());
    await _reload(quiet: true);
  }

  Future<void> _unpublish(String publicId, String name) async {
    final accepted = await _confirm(
      tr('取消公开'),
      tr('「{name}」会从公开文件库里移除，别人转存的也会一起消失。文件还在你的云存储里。', {'name': name}),
      tr('取消公开'),
    );
    if (!accepted || !await _attempt(() => _client.unpublish(publicId))) return;
    _snack(tr('已取消公开'));
    _browser.update(publicId, (_) => null);
    if (_tab == _Tab.shares) unawaited(_loadMyPublic());
    await _reload(quiet: true);
  }

  // ---------- 文件操作 ----------

  Future<void> _rename(CloudFile file) async {
    final name = await showDialog<String>(
      context: context,
      builder: (context) => _RenameDialog(name: file.name),
    );
    if (name == null || name == file.name) return;
    try {
      await _client.rename(file.id, name);
      await _reload(quiet: true);
    } on CloudException catch (error) {
      _snack(tr(error.message));
    }
  }

  Future<void> _delete(List<CloudFile> files) async {
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('删除文件')),
        content: Text(_deleteText(files)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('取消'))),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('删除'))),
        ],
      ),
    );
    if (accepted != true) return;
    setState(() => _busy = true);
    try {
      for (final file in files) {
        await _client.delete(file.id);
      }
      _stopSelecting();
    } on CloudException catch (error) {
      _snack(tr(error.message));
    } finally {
      if (mounted) setState(() => _busy = false);
      await _reload(quiet: true);
    }
  }

  String _deleteText(List<CloudFile> files) {
    final one = files.length == 1 ? files.first : null;
    if (one != null && one.savedFrom.isNotEmpty) {
      return tr('确定删除「{name}」？只删你转存的这一份，原文件不受影响。', {'name': one.name});
    }
    return [
      if (one != null)
        tr('确定删除「{name}」？删除后无法恢复，它的分享链接也会失效。', {'name': one.name})
      else
        tr('确定删除选中的 {count} 个文件？删除后无法恢复，它们的分享链接也会失效。', {'count': files.length}),
      if (files.any((file) => file.publicId.isNotEmpty)) tr('公开着的文件，别人转存的也会一起消失。'),
    ].join('\n');
  }

  Future<void> _share(CloudFile file) async {
    final choice = await showDialog<CloudShareChoice>(
      context: context,
      builder: (context) => CloudShareDialog(file: file),
    );
    if (choice == null) return;
    try {
      final link = await _client.share(
        file.id,
        direct: choice.direct,
        days: choice.days,
        maxDownloads: choice.maxDownloads,
      );
      await Clipboard.setData(ClipboardData(text: link));
      _snack(
        tr('分享链接已复制：{link}', {'link': link}),
        action: widget.social == null ? null : tr('发送给好友'),
        onAction: () => _sendToFriend(link, file.name),
      );
    } on CloudException catch (error) {
      _snack(tr(error.message));
    }
  }

  Future<void> _revoke(CloudShare share) async {
    try {
      await _client.revokeShare(share.token);
      await _loadShares();
      _snack(tr('已取消分享，链接失效了'));
    } on CloudException catch (error) {
      _snack(tr(error.message));
    }
  }

  Future<void> _sendToFriend(String link, String name) async {
    final social = widget.social;
    if (social == null) return;
    final peer = await showDialog<String>(
      context: context,
      builder: (context) => _FriendPickerDialog(social: social),
    );
    if (peer == null || peer.isEmpty || !mounted) return;
    try {
      await social.repository.sendMessage(
        to: peer,
        kind: 'text',
        text: '${tr('分享了一个文件给你：')}$name\n$link',
        clientId: 'cloud-${DateTime.now().microsecondsSinceEpoch}',
      );
      _snack(tr('已发送给好友'));
    } catch (error) {
      _snack('$error');
    }
  }

  // ---------- 额度 ----------

  /// 执行一次会改变额度的操作；成功后停在额度上的下载接着下。
  Future<void> _changeQuota(Future<CloudState> Function() work, {bool resume = true}) async {
    setState(() => _busy = true);
    try {
      final state = await work();
      if (mounted) setState(() => _state = state);
      if (resume) _transfers.resumeQuota();
    } on CloudException catch (error) {
      _snack(tr(error.message));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<CloudState?> _freshState() async {
    try {
      final state = await _client.state();
      if (mounted) setState(() => _state = state);
      return state;
    } on CloudException catch (error) {
      _snack(tr(error.message));
      return null;
    }
  }

  Future<void> _borrow() async {
    final state = await _freshState();
    if (state == null || !mounted) return;
    if (state.borrowMax < 1) {
      _snack(tr('本周额度不够预支了'));
      return;
    }
    final count = await showDialog<int>(
      context: context,
      builder: (context) => CloudBorrowDialog(state: state),
    );
    if (count != null) await _changeQuota(() => _client.borrow(count));
  }

  Future<void> _useCard(String kind) async {
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(kind == 'five' ? tr('使用 5 小时重置卡') : tr('使用每周重置卡')),
        content: Text(
          kind == 'five'
              ? tr('5 小时额度立刻恢复到满，没用完的预支额度会清空。')
              : tr('每周额度立刻恢复到满。'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('取消'))),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('使用'))),
        ],
      ),
    );
    if (accepted == true) await _changeQuota(() => _client.useCard(kind));
  }

  /// 传输页的“用重置卡”：缺哪种额度就用哪种卡，没有卡时说清楚怎么得到。
  Future<void> _useCardForQuota() async {
    final state = await _freshState();
    if (state == null || !mounted) return;
    final week = state.week.used >= state.week.limit;
    final cards = week ? state.weekCards : state.fiveCards;
    if (cards < 1) {
      _snack(week ? tr('没有每周重置卡') : tr('没有 5 小时重置卡，做完每周任务可以得到'));
      _go(_Tab.quota);
      return;
    }
    await _useCard(week ? 'week' : 'five');
  }

  Future<void> _showNotices() async {
    try {
      final notices = await _client.notices();
      if (!mounted) return;
      unawaited(_client.markNoticesRead().catchError((_) {}));
      setState(() => _unread = 0);
      await showDialog<void>(
        context: context,
        builder: (context) => _NoticesDialog(items: notices.items),
      );
    } on CloudException catch (error) {
      _snack(tr(error.message));
    }
  }

  // ---------- 界面 ----------

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final ready = _signedIn && !_needSkland;
    final active = _transfers.activeCount;
    return DetailPage(
      title: tr('云存储'),
      maxWidth: 960,
      actions: [
        if (_signedIn)
          IconButton(
            tooltip: tr('消息'),
            onPressed: _showNotices,
            icon: Badge(
              isLabelVisible: _unread > 0,
              label: Text('$_unread'),
              child: const Icon(Icons.notifications_none_rounded),
            ),
          ),
        IconButton(
          tooltip: tr('打开分享链接'),
          onPressed: ready ? _pasteShared : null,
          icon: const Icon(Icons.add_link_rounded),
        ),
        IconButton(
          tooltip: tr('刷新'),
          onPressed: _tab == _Tab.public ? _loadPublic : (_signedIn ? _reload : null),
          icon: const Icon(Icons.refresh_rounded),
        ),
        IconButton(
          tooltip: tr('上传'),
          onPressed: ready ? _pickAndUpload : null,
          icon: const Icon(Icons.cloud_upload_outlined),
        ),
      ],
      children: [
        TabBar(
          controller: _tabs,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          tabs: [
            Tab(text: tr('公开文件库')),
            Tab(text: tr('文件')),
            Tab(text: active > 0 ? tr('传输 ({count})', {'count': active}) : tr('传输')),
            Tab(text: tr('分享')),
            Tab(text: tr('额度')),
            Tab(text: tr('赞赏')),
          ],
        ),
        const SizedBox(height: NekoSpace.lg),
        if (_tab == _Tab.public)
          CloudPublicTab(
            browser: _browser,
            tags: _publicTags,
            access: _access,
            onDownload: _downloadPublic,
            onSave: _savePublic,
            onReport: _reportPublic,
            onUnpublish: (file) => _unpublish(file.id, file.name),
            onPublish: _pickPublic,
            onMine: () => _go(_Tab.shares),
            onUnlock: _unlock,
          )
        else if (!_signedIn)
          // 未登录时额度、上传都没有意义，只给登录入口
          EmptyState(
            icon: Icons.cloud_off_outlined,
            title: tr('登录后使用云存储'),
            description: widget.onLogin == null
                ? tr('上传文件、生成分享链接。请先在“设置 → 账号与同步”中登录 NekoPlayer 账号。')
                : tr('上传文件、生成分享链接，在设备之间取用。'),
            action: widget.onLogin == null
                ? null
                : FilledButton(
                    onPressed: widget.onLogin,
                    child: Text(tr('登录 NekoPlayer 账号')),
                  ),
          )
        else if (_needSkland)
          _SklandGate(onBind: _bindSkland)
        else if (_loading)
          const Padding(
            padding: EdgeInsets.all(NekoSpace.xl),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (_error != null && _tab != _Tab.transfers)
          EmptyState(
            icon: Icons.cloud_off_outlined,
            title: tr('加载失败'),
            description: _error!,
            action: FilledButton(onPressed: _reload, child: Text(tr('重试'))),
          )
        else
          switch (_tab) {
            _Tab.public || _Tab.files => _filesTab(colors),
            _Tab.transfers => CloudTransfersTab(
              transfers: _transfers,
              onBorrow: _borrow,
              onUseCard: _useCardForQuota,
              onPlay: widget.player == null ? null : _play,
            ),
            _Tab.shares => _sharesTab(),
            _Tab.quota => _quotaTab(),
            _Tab.sponsor => CloudSponsorTab(client: _client, currentTier: _state?.tier.id),
          },
      ],
    );
  }

  Widget _sharesTab() {
    final mine = _myPublic;
    final links = CloudSharesTab(
      shares: _shares,
      onRevoke: _revoke,
      onSend: widget.social == null ? null : (share) => _sendToFriend(share.url, share.name),
    );
    if (mine == null) return links;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CloudMyPublic(
          mine: mine,
          onPublish: _pickPublic,
          onTag: (item) => _publish(item.fileId, item.file.name, current: item.file.tagId, note: item.newTag),
          onUnpublish: (file) => _unpublish(file.id, file.name),
        ),
        const SizedBox(height: NekoSpace.xl),
        Text(tr('分享链接'), style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: NekoSpace.sm),
        links,
      ],
    );
  }

  Widget _quotaTab() {
    final state = _state;
    if (state == null) {
      return EmptyState(
        icon: Icons.hourglass_empty_rounded,
        title: tr('暂时看不到额度'),
        description: tr('服务器正在升级云存储，请稍后刷新。'),
      );
    }
    return CloudQuotaTab(
      state: state,
      busy: _busy,
      onBorrow: _borrow,
      onUseCard: _useCard,
      onCheckIn: () => _changeQuota(_client.checkIn, resume: false),
      onCopyInvite: () {
        unawaited(
          Clipboard.setData(
            ClipboardData(
              text: tr('我在用 NekoPlayer 听歌。注册后在「云存储 → 额度」里填我的邀请码：{code}', {
                'code': state.tasks.inviteCode,
              }),
            ),
          ),
        );
        _snack(tr('已复制，发给朋友吧'));
      },
      onEnterInvite: _enterInvite,
      onSponsor: () => _go(_Tab.sponsor),
    );
  }

  Future<void> _enterInvite() async {
    final code = await showDialog<String>(context: context, builder: (_) => const _InviteDialog());
    if (code != null && mounted) await _changeQuota(() => _client.enterInvite(code), resume: false);
  }

  Future<String> _found(String kind) async {
    if (!_signedIn) return '';
    try {
      final gift = await _client.mark(kind);
      if (gift.isNotEmpty && mounted) unawaited(_reload(quiet: true));
      return gift;
    } catch (_) {
      return '';
    }
  }

  List<CloudFile> _filtered() {
    final query = _search.text.trim().toLowerCase();
    final rows = [
      for (final file in _files)
        if ((_category.isEmpty || file.category == _category) &&
            (query.isEmpty || file.name.toLowerCase().contains(query)))
          file,
    ];
    switch (_sort) {
      case _Sort.newest:
        rows.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      case _Sort.name:
        rows.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      case _Sort.largest:
        rows.sort((a, b) => b.size.compareTo(a.size));
    }
    return rows;
  }

  void _stopSelecting() {
    if (!mounted) return;
    setState(() {
      _selecting = false;
      _selected.clear();
    });
  }

  Widget _filesTab(ColorScheme colors) {
    final state = _state;
    if (_files.isEmpty) {
      return EmptyState(
        icon: Icons.cloud_upload_outlined,
        title: tr('还没有上传任何文件'),
        description: state == null ? '' : fileLimitText(state.tier) ?? '',
        action: FilledButton.icon(
          onPressed: _pickAndUpload,
          icon: const Icon(Icons.cloud_upload_outlined),
          label: Text(tr('上传文件')),
        ),
      );
    }
    final rows = _filtered();
    final shown = rows.take(_visible).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (state != null) ...[_summary(state), const SizedBox(height: NekoSpace.lg)],
        if (_selecting) _selectionBar(rows) else _filterBar(),
        const SizedBox(height: NekoSpace.md),
        if (rows.isEmpty)
          Padding(
            padding: const EdgeInsets.all(NekoSpace.xxl),
            child: Center(child: Text(tr('没有符合条件的文件'))),
          )
        else
          Card(
            clipBehavior: Clip.antiAlias,
            child: Column(children: [for (final file in shown) _fileRow(file, colors)]),
          ),
        if (rows.length > shown.length)
          Padding(
            padding: const EdgeInsets.only(top: NekoSpace.md),
            child: Center(
              child: TextButton(
                onPressed: () => setState(() => _visible += _pageSize),
                child: Text(tr('显示更多（还有 {count} 个）', {'count': rows.length - shown.length})),
              ),
            ),
          ),
      ],
    );
  }

  Widget _summary(CloudState state) => LayoutBuilder(
    builder: (context, box) {
      final storage = CloudMeterBar(label: tr('存储空间'), meter: state.storage);
      final download = CloudMeterBar(label: tr('5 小时下载额度'), meter: state.five);
      return Card(
        child: InkWell(
          onTap: () => _go(_Tab.quota),
          borderRadius: BorderRadius.circular(NekoRadius.card),
          child: Padding(
            padding: const EdgeInsets.all(NekoSpace.lg),
            child: box.maxWidth < 560
                ? Column(children: [storage, const SizedBox(height: NekoSpace.md), download])
                : Row(
                    children: [
                      Expanded(child: storage),
                      const SizedBox(width: NekoSpace.xl),
                      Expanded(child: download),
                    ],
                  ),
          ),
        ),
      );
    },
  );

  Widget _filterBar() => Wrap(
    spacing: NekoSpace.sm,
    runSpacing: NekoSpace.sm,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      SizedBox(
        width: 240,
        child: TextField(
          controller: _search,
          onChanged: (_) => setState(() => _visible = _pageSize),
          decoration: InputDecoration(
            isDense: true,
            hintText: tr('搜索文件名'),
            prefixIcon: const Icon(Icons.search_rounded),
          ),
        ),
      ),
      for (final (id, label) in cloudCategories)
        ChoiceChip(
          label: Text(tr(label)),
          selected: _category == id,
          onSelected: (_) => setState(() {
            _category = id;
            _visible = _pageSize;
          }),
        ),
      PopupMenuButton<_Sort>(
        tooltip: tr('排序'),
        initialValue: _sort,
        onSelected: (value) => setState(() => _sort = value),
        icon: const Icon(Icons.sort_rounded),
        itemBuilder: (context) => [
          for (final value in _Sort.values)
            PopupMenuItem(value: value, child: Text(tr(value.label))),
        ],
      ),
      IconButton(
        tooltip: tr('多选'),
        onPressed: () => setState(() => _selecting = true),
        icon: const Icon(Icons.checklist_rounded),
      ),
    ],
  );

  Widget _selectionBar(List<CloudFile> rows) {
    final chosen = _files.where((file) => _selected.contains(file.id)).toList();
    final bytes = chosen.fold(0, (sum, file) => sum + file.size);
    return Wrap(
      spacing: NekoSpace.sm,
      runSpacing: NekoSpace.sm,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          tr('已选 {count} 个，{size}', {'count': chosen.length, 'size': formatCloudBytes(bytes)}),
        ),
        TextButton(
          onPressed: () => setState(() => _selected.addAll(rows.map((file) => file.id))),
          child: Text(tr('全选')),
        ),
        FilledButton.tonalIcon(
          onPressed: chosen.isEmpty ? null : () => _download(chosen),
          icon: const Icon(Icons.download_rounded),
          label: Text(tr('下载')),
        ),
        FilledButton.tonalIcon(
          onPressed: chosen.isEmpty || _busy ? null : () => _delete(chosen),
          icon: const Icon(Icons.delete_outline_rounded),
          label: Text(tr('删除')),
        ),
        TextButton(onPressed: _stopSelecting, child: Text(tr('取消'))),
      ],
    );
  }

  Widget _fileRow(CloudFile file, ColorScheme colors) {
    final selected = _selected.contains(file.id);
    void toggle() => setState(() {
      selected ? _selected.remove(file.id) : _selected.add(file.id);
    });
    final saved = _transfers.downloaded(file.id);
    final playable = widget.player != null && file.category == 'audio' && saved != null;
    return ListTile(
      key: ValueKey(file.id),
      selected: selected,
      contentPadding: const EdgeInsetsDirectional.only(start: NekoSpace.lg, end: NekoSpace.sm),
      leading: _selecting
          ? Checkbox(value: selected, onChanged: (_) => toggle())
          : FileThumb(name: file.name, category: file.category, thumb: file.thumb),
      title: Text(file.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        [
          formatCloudBytes(file.size),
          cloudDateLabel(file.createdAt),
          if (file.publicId.isNotEmpty) tr('公开中'),
          if (file.savedFrom.isNotEmpty) tr('转存的，不占空间'),
          if (saved != null) tr('已下载到本机'),
        ].join(' · '),
      ),
      onTap: _selecting ? toggle : null,
      onLongPress: _selecting
          ? null
          : () => setState(() {
              _selecting = true;
              _selected.add(file.id);
            }),
      trailing: _selecting
          ? null
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (playable)
                  IconButton(
                    tooltip: tr('播放'),
                    onPressed: () => _play(saved.path),
                    icon: const Icon(Icons.play_arrow_rounded),
                  )
                else
                  IconButton(
                    tooltip: tr('下载'),
                    onPressed: () => _download([file]),
                    icon: const Icon(Icons.download_rounded),
                  ),
                IconButton(
                  tooltip: tr('分享'),
                  onPressed: () => _share(file),
                  icon: const Icon(Icons.share_outlined),
                ),
                PopupMenuButton<void Function()>(
                  tooltip: tr('更多'),
                  onSelected: (action) => action(),
                  itemBuilder: (context) => [
                    if (playable)
                      PopupMenuItem(value: () => _download([file]), child: Text(tr('重新下载'))),
                    if (file.publicId.isNotEmpty)
                      PopupMenuItem(
                        value: () => _unpublish(file.publicId, file.name),
                        child: Text(tr('取消公开')),
                      )
                    else if (file.savedFrom.isEmpty)
                      PopupMenuItem(
                        value: () => _publish(file.id, file.name),
                        child: Text(tr('公开到文件库')),
                      ),
                    PopupMenuItem(value: () => _rename(file), child: Text(tr('重命名'))),
                    PopupMenuItem(value: () => _delete([file]), child: Text(tr('删除'))),
                  ],
                ),
              ],
            ),
    );
  }
}

class _RenameDialog extends StatefulWidget {
  const _RenameDialog({required this.name});
  final String name;

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final _name = TextEditingController(text: widget.name);

  @override
  void initState() {
    super.initState();
    // 默认选中扩展名前面的部分
    final dot = widget.name.lastIndexOf('.');
    _name.selection = TextSelection(
      baseOffset: 0,
      extentOffset: dot > 0 ? dot : widget.name.length,
    );
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _name.text.trim();
    if (name.isNotEmpty) Navigator.pop(context, name);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('重命名')),
    content: SizedBox(
      width: 400,
      child: TextField(
        controller: _name,
        autofocus: true,
        maxLength: 120,
        onSubmitted: (_) => _submit(),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('取消'))),
      FilledButton(onPressed: _submit, child: Text(tr('保存'))),
    ],
  );
}

class _OpenLinkDialog extends StatefulWidget {
  const _OpenLinkDialog({required this.initial});
  final String initial;

  @override
  State<_OpenLinkDialog> createState() => _OpenLinkDialogState();
}

class _OpenLinkDialogState extends State<_OpenLinkDialog> {
  late final _link = TextEditingController(text: widget.initial);
  bool _invalid = false;

  @override
  void dispose() {
    _link.dispose();
    super.dispose();
  }

  void _submit() {
    final token = cloudShareToken(_link.text);
    if (token == null) {
      setState(() => _invalid = true);
    } else {
      Navigator.pop(context, token);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('打开分享链接')),
    content: SizedBox(
      width: 420,
      child: TextField(
        controller: _link,
        autofocus: true,
        onChanged: (_) {
          if (_invalid) setState(() => _invalid = false);
        },
        onSubmitted: (_) => _submit(),
        decoration: InputDecoration(
          hintText: 'https://$cloudHost/c/…',
          helperText: tr('粘贴别人发来的文件分享链接'),
          errorText: _invalid ? tr('这不是 NekoPlayer 的文件分享链接') : null,
        ),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('取消'))),
      FilledButton(onPressed: _submit, child: Text(tr('打开'))),
    ],
  );
}

class _InviteDialog extends StatefulWidget {
  const _InviteDialog();

  @override
  State<_InviteDialog> createState() => _InviteDialogState();
}

class _InviteDialogState extends State<_InviteDialog> {
  final _code = TextEditingController();

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  void _submit() {
    final code = _code.text.trim();
    if (code.isNotEmpty) Navigator.pop(context, code);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('填写邀请码')),
    content: SizedBox(
      width: 360,
      child: TextField(
        controller: _code,
        autofocus: true,
        onSubmitted: (_) => _submit(),
        decoration: InputDecoration(hintText: tr('朋友给你的 8 位邀请码')),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('取消'))),
      FilledButton(onPressed: _submit, child: Text(tr('填写'))),
    ],
  );
}

class _NoticesDialog extends StatelessWidget {
  const _NoticesDialog({required this.items});
  final List<CloudNotice> items;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('消息')),
    content: SizedBox(
      width: 440,
      height: items.isEmpty ? 60 : 360,
      child: items.isEmpty
          ? Text(tr('暂时没有新消息'))
          : ListView(
              children: [
                for (final item in items)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      tr(item.title),
                      style: TextStyle(fontWeight: item.read ? null : FontWeight.w700),
                    ),
                    subtitle: Text('${tr(item.body)}\n${cloudDateLabel(item.createdAt)}'),
                  ),
              ],
            ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('关闭'))),
    ],
  );
}

class _FriendPickerDialog extends StatefulWidget {
  const _FriendPickerDialog({required this.social});
  final SocialController social;

  @override
  State<_FriendPickerDialog> createState() => _FriendPickerDialogState();
}

class _FriendPickerDialogState extends State<_FriendPickerDialog> {
  late Future<List<SocialConversation>> _future;

  @override
  void initState() {
    super.initState();
    _future = widget.social.repository.conversations();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('发送给好友')),
    content: SizedBox(
      width: 360,
      height: 320,
      child: FutureBuilder<List<SocialConversation>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          final rows = snapshot.data ?? const <SocialConversation>[];
          if (rows.isEmpty) {
            return Center(child: Text(tr('还没有可以发消息的好友。')));
          }
          return ListView.builder(
            itemCount: rows.length,
            itemBuilder: (context, index) {
              final row = rows[index];
              return ListTile(
                leading: const Icon(Icons.person_outline_rounded),
                title: Text(row.peer?.displayName ?? tr('用户')),
                onTap: () => Navigator.of(context).pop(row.peerId),
              );
            },
          );
        },
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(tr('取消'))),
    ],
  );
}

class _SklandGate extends StatelessWidget {
  const _SklandGate({required this.onBind});
  final VoidCallback onBind;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: NekoSpace.xl),
      child: Column(
        children: [
          const Icon(Icons.shield_outlined, size: 40),
          const SizedBox(height: NekoSpace.md),
          Text(tr('云存储需要绑定森空岛账号'), style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: NekoSpace.sm),
          Text(
            tr('绑定后用于确认账号归属，不会读取你的游戏数据。'),
            style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
          ),
          const SizedBox(height: NekoSpace.lg),
          FilledButton(
            onPressed: onBind,
            child: Text(tr('去绑定')),
          ),
        ],
      ),
    );
  }
}

class _SklandBindDialog extends StatefulWidget {
  const _SklandBindDialog({required this.client, required this.onBound});
  final CloudFilesClient client;
  final Future<void> Function() onBound;

  @override
  State<_SklandBindDialog> createState() => _SklandBindDialogState();
}

enum _SklandMode { scan, sms, password }

class _SklandBindDialogState extends State<_SklandBindDialog> {
  SklandTicket? ticket;
  String state = 'loading';
  String message = '';
  Timer? timer;
  _SklandMode mode = _SklandMode.scan;
  final phone = TextEditingController();
  final code = TextEditingController();
  final password = TextEditingController();
  bool busy = false;
  bool polling = false;
  int countdown = 0;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void dispose() {
    timer?.cancel();
    phone.dispose();
    code.dispose();
    password.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    timer?.cancel();
    setState(() {
      ticket = null;
      state = 'loading';
      message = '';
    });
    try {
      final value = await widget.client.sklandStart();
      if (!mounted || mode != _SklandMode.scan) return;
      setState(() {
        ticket = value;
        state = 'waiting';
      });
      timer?.cancel();
      timer = Timer.periodic(const Duration(seconds: 2), (_) => _poll());
    } on CloudException catch (error) {
      if (!mounted) return;
      setState(() {
        state = 'error';
        message = error.message;
      });
    }
  }

  Future<void> _poll() async {
    final value = ticket;
    // 上一次还没回来就不再问：同时回来两个「绑定成功」会多关掉一个页面
    if (value == null || polling) return;
    polling = true;
    try {
      final next = await widget.client.sklandPoll(value.sid);
      if (!mounted || ticket != value || mode != _SklandMode.scan) return;
      setState(() => state = next);
      if (next == 'ok') {
        await _bound();
      } else if (next == 'expired' || next == 'login_required') {
        timer?.cancel();
      }
    } on CloudException {
      // 过两秒还会再问
    } finally {
      polling = false;
    }
  }

  Future<void> _bound() async {
    timer?.cancel();
    await widget.onBound();
    if (mounted) Navigator.pop(context);
  }

  Future<void> _sendCode() async {
    setState(() {
      busy = true;
      message = '';
    });
    try {
      await widget.client.sklandSmsSend(phone.text.trim());
      if (!mounted) return;
      setState(() {
        countdown = 60;
        message = tr('验证码已发送');
      });
      Timer.periodic(const Duration(seconds: 1), (t) {
        if (!mounted || countdown <= 0) {
          t.cancel();
          return;
        }
        setState(() => countdown -= 1);
      });
    } on CloudException catch (error) {
      if (mounted) setState(() => message = error.message);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _submit() async {
    setState(() {
      busy = true;
      message = '';
    });
    try {
      final result = mode == _SklandMode.password
          ? await widget.client.sklandPasswordVerify(phone.text.trim(), password.text)
          : await widget.client.sklandSmsVerify(phone.text.trim(), code.text.trim());
      if (!mounted) return;
      if (result == 'ok') await _bound();
    } on CloudException catch (error) {
      if (mounted) setState(() => message = error.message);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scanLabel = switch (state) {
      'scanned' => tr('已扫码，请在手机上确认'),
      'expired' => tr('二维码已失效，点击重新生成'),
      'login_required' => tr('请先登录 NekoPlayer 账号'),
      'ok' => tr('绑定成功'),
      'error' => message.isEmpty ? tr('森空岛暂时不可用') : message,
      _ => tr('打开森空岛 App 扫码'),
    };
    return AlertDialog(
      title: Text(tr('绑定森空岛')),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SegmentedButton<_SklandMode>(
              segments: [
                ButtonSegment(value: _SklandMode.scan, label: Text(tr('扫码'))),
                ButtonSegment(value: _SklandMode.sms, label: Text(tr('验证码'))),
                ButtonSegment(value: _SklandMode.password, label: Text(tr('密码'))),
              ],
              selected: {mode},
              onSelectionChanged: (value) {
                final next = value.first;
                if (next == mode) return;
                timer?.cancel();
                setState(() {
                  mode = next;
                  message = '';
                  state = next == _SklandMode.scan ? 'loading' : 'waiting';
                });
                if (next == _SklandMode.scan) _start();
              },
            ),
            const SizedBox(height: NekoSpace.md),
            if (mode == _SklandMode.scan) ...[
              Center(
                child: ticket != null
                    ? QrImageView(data: ticket!.url, size: 200, backgroundColor: Colors.white)
                    : SizedBox(
                        width: 200,
                        height: 200,
                        child: Center(
                          child: state == 'error'
                              ? const Icon(Icons.cloud_off_rounded, size: 40)
                              : const CircularProgressIndicator(),
                        ),
                      ),
              ),
              const SizedBox(height: NekoSpace.md),
              Text(scanLabel, textAlign: TextAlign.center),
            ] else ...[
              TextField(
                controller: phone,
                keyboardType: TextInputType.phone,
                decoration: InputDecoration(labelText: tr('手机号')),
              ),
              const SizedBox(height: NekoSpace.sm),
              if (mode == _SklandMode.sms)
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: code,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(labelText: tr('验证码')),
                      ),
                    ),
                    const SizedBox(width: NekoSpace.sm),
                    TextButton(
                      onPressed: busy || countdown > 0 ? null : _sendCode,
                      child: Text(countdown > 0 ? '$countdown s' : tr('发送验证码')),
                    ),
                  ],
                )
              else
                TextField(
                  controller: password,
                  obscureText: true,
                  decoration: InputDecoration(labelText: tr('密码')),
                ),
              const SizedBox(height: NekoSpace.sm),
              Text(
                message.isNotEmpty
                    ? message
                    : mode == _SklandMode.password
                    ? tr('密码只在内存中使用一次以换取凭证，服务器不会保存。')
                    : tr('验证码会发送到该手机号，只用于换取森空岛凭证。'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: NekoSpace.md),
              FilledButton(
                onPressed: busy ? null : _submit,
                child: Text(tr('绑定')),
              ),
            ],
          ],
        ),
      ),
      actions: [
        if (mode == _SklandMode.scan && (state == 'expired' || state == 'error'))
          TextButton(onPressed: _start, child: Text(state == 'error' ? tr('重试') : tr('重新生成'))),
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('关闭'))),
      ],
    );
  }
}

/// 上传前的说明，数字按服务器后台的设置来。
String? fileLimitText(CloudTier tier) {
  if (!tier.free) return tr('文件数量和大小都不限');
  final limits = tier.fileLimits;
  if (limits == null) return null;
  String size(int bytes) => bytes > 0 ? formatCloudBytes(bytes) : tr('不限');
  if (limits.every((limit) => limit == 0)) return tr('单个文件大小不限');
  if (limits.toSet().length == 1) return tr('每个文件最多 {size}', {'size': size(limits.first)});
  return tr('视频最多 {video}，图片 {image}，音乐 {audio}，自定义文件 {custom}', {
    'video': size(limits[0]),
    'image': size(limits[1]),
    'audio': size(limits[2]),
    'custom': size(limits[3]),
  });
}
