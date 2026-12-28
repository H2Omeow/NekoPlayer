import 'dart:async';

import 'package:flutter/foundation.dart';

import '../i18n/tr.dart';
import 'cloud_files_client.dart';
import 'cloud_thumb_cache.dart';

int _int(Object? value) => (value as num?)?.toInt() ?? 0;
String _text(Object? value) => value == null ? '' : '$value';
Map<String, dynamic> _map(Object? value) => value is Map<String, dynamic> ? value : const {};
List<Map<String, dynamic>> _rows(Object? value) =>
    value is List ? value.whereType<Map<String, dynamic>>().toList() : const [];

/// 公开文件库的标签，由服务器下发。有 [children] 的大类只能用来筛选，公开时要选到下面的小类。
class PublicTag {
  const PublicTag(this.id, this.name, [this.children = const []]);
  final String id;
  final String name;
  final List<PublicTag> children;

  factory PublicTag.fromJson(Map<String, dynamic> json) => PublicTag(
    _text(json['id']),
    _text(json['name']),
    [for (final child in _rows(json['children'])) PublicTag.fromJson(child)],
  );
}

/// 用户自己新建的分类还在等审核，或者没通过；[reason] 是没通过的原因。
class NewCategory {
  const NewCategory(this.name, {this.refused = false, this.reason = ''});
  final String name;
  final bool refused;
  final String reason;

  static NewCategory? parse(Object? json) => json is Map<String, dynamic> && _text(json['name']).isNotEmpty
      ? NewCategory(_text(json['name']), refused: json['state'] == 'rejected', reason: _text(json['reason']))
      : null;
}

/// 今天还能新建几个分类。
class NewCategoryQuota {
  const NewCategoryQuota(this.left, [this.maxName = 12]);
  final int left;
  final int maxName;

  /// 服务器还不支持新建，或者关掉了，就是 null。
  static NewCategoryQuota? parse(Object? json) => json is Map<String, dynamic> && _int(json['limit']) > 0
      ? NewCategoryQuota(_int(json['left']), _int(json['maxName']) > 0 ? _int(json['maxName']) : 12)
      : null;
}

/// 选好的分类：现有的看 [id]，要新建的看 [newName]，[parent] 是放在哪个大类下面。
class CategoryChoice {
  const CategoryChoice(this.id) : newName = '', parent = '', fresh = false;
  const CategoryChoice.create(this.newName, [this.parent = '']) : id = '', fresh = true;
  final String id;
  final String newName;
  final String parent;
  final bool fresh;
}

/// 公开文件库里的一条。[id] 是公开库自己的编号，不是文件编号。
class PublicFile {
  const PublicFile({
    required this.id,
    required this.name,
    required this.size,
    required this.category,
    required this.owner,
    required this.tagId,
    required this.tag,
    this.group = '',
    this.downloads = 0,
    this.publishedAt = 0,
    this.mine = false,
    this.saved = false,
    this.thumb = '',
  });
  final String id;
  final String name;
  final int size;
  final String category;
  final String owner;
  final String tagId;
  final String tag;

  /// 标签所在的大类，没有时为空。
  final String group;

  /// 下载过的人数。
  final int downloads;
  final int publishedAt;
  final bool mine;

  /// 我已经转存过。
  final bool saved;

  /// 缩略图的地址，只有路径；没有时为空。
  final String thumb;

  factory PublicFile.fromJson(Map<String, dynamic> json) {
    final tag = _map(json['tag']);
    return PublicFile(
      id: _text(json['id']),
      name: _text(json['name']),
      size: _int(json['size']),
      category: _text(json['category']),
      owner: _text(json['owner']),
      tagId: _text(tag['id']),
      tag: _text(tag['name']),
      group: _text(tag['group']),
      downloads: _int(json['downloads']),
      publishedAt: _int(json['publishedAt']),
      mine: json['mine'] == true,
      saved: json['saved'] == true,
      thumb: CloudThumbCache.sitePath(json['thumb']),
    );
  }

  String get tagLabel => [group, tag].where((name) => name.isNotEmpty).map(tr).join(' / ');

  PublicFile asSaved() => PublicFile(
    id: id,
    name: name,
    size: size,
    category: category,
    owner: owner,
    tagId: tagId,
    tag: tag,
    group: group,
    downloads: downloads,
    publishedAt: publishedAt,
    mine: mine,
    saved: true,
    thumb: thumb,
  );
}

/// [next] 是下一页的位置，空的就是到底了。
class PublicPage {
  const PublicPage(this.items, [this.next = '']);
  final List<PublicFile> items;
  final String next;

  factory PublicPage.fromJson(Map<String, dynamic> json) => PublicPage(
    [for (final item in _rows(json['items'])) PublicFile.fromJson(item)],
    _text(json['next']),
  );
}

/// 我公开的一个文件；[down] 是被管理员下架了。
class MyPublicFile {
  const MyPublicFile(this.file, {required this.fileId, this.down = false, this.reason = '', this.saves = 0, this.newTag});
  final PublicFile file;
  final String fileId;
  final bool down;
  final String reason;
  final int saves;
  final NewCategory? newTag;

  factory MyPublicFile.fromJson(Map<String, dynamic> json) => MyPublicFile(
    PublicFile.fromJson(json),
    fileId: _text(json['fileId']),
    down: json['down'] == true,
    reason: _text(json['reason']),
    saves: _int(json['saves']),
    newTag: NewCategory.parse(json['newTag']),
  );
}

class MyPublic {
  const MyPublic({
    this.items = const [],
    this.tags = const [],
    this.banned = false,
    this.banReason = '',
    this.left = -1,
    this.rewardDownloads = 0,
    this.rewardKind = '',
    this.newTag,
  });
  final List<MyPublicFile> items;
  final List<PublicTag> tags;
  final bool banned;
  final String banReason;

  /// 今天还能公开几个，-1 是不限。
  final int left;

  /// 有多少人下载就送一张重置卡，0 是没有这个活动；[rewardKind] 是 five 或 week。
  final int rewardDownloads;
  final String rewardKind;

  /// 不能新建分类时为空。
  final NewCategoryQuota? newTag;

  factory MyPublic.fromJson(Map<String, dynamic> json) => MyPublic(
    items: [for (final item in _rows(json['items'])) MyPublicFile.fromJson(item)],
    tags: [for (final tag in _rows(json['tags'])) PublicTag.fromJson(tag)],
    banned: json['banned'] == true,
    banReason: _text(json['banReason']),
    left: _int(json['left']),
    rewardDownloads: _int(_map(json['reward'])['downloads']),
    rewardKind: _text(_map(json['reward'])['kind']),
    newTag: NewCategoryQuota.parse(json['newTag']),
  );
}

typedef PublicQuery = ({String tag, String text, bool hot});

/// 浏览公开文件库：筛选、搜索、一页页往下加载。换了条件以后，之前还没回来的结果就不要了。
class PublicBrowser extends ChangeNotifier {
  PublicBrowser(this._load);
  final Future<PublicPage> Function(PublicQuery query, String after) _load;

  PublicQuery query = (tag: '', text: '', hot: false);
  List<PublicFile> items = const [];
  bool loading = false;
  String? error;

  /// 至少加载成功过一次，才能说“没有文件”。
  bool loaded = false;
  String _next = '';
  int _turn = 0;
  Timer? _typing;

  bool get hasMore => _next.isNotEmpty;

  void change({String? tag, String? text, bool? hot}) {
    final next = (tag: tag ?? query.tag, text: text ?? query.text, hot: hot ?? query.hot);
    if (next == query) return;
    final typed = next.text != query.text;
    query = next;
    _typing?.cancel();
    if (!typed) {
      unawaited(refresh());
      return;
    }
    // 打字时等停下来再查，免得每个字都查一次
    _turn++;
    loading = true;
    error = null;
    notifyListeners();
    _typing = Timer(const Duration(milliseconds: 350), refresh);
  }

  Future<void> refresh() => _run('');

  Future<void> more() async {
    if (!loading && hasMore) await _run(_next);
  }

  /// 转存、取消公开以后，不用整页重来。
  void update(String id, PublicFile? Function(PublicFile file) change) {
    items = [for (final item in items) ?(item.id == id ? change(item) : item)];
    notifyListeners();
  }

  Future<void> _run(String after) async {
    _typing?.cancel();
    final turn = ++_turn;
    loading = true;
    error = null;
    notifyListeners();
    try {
      final page = await _load(query, after);
      if (turn != _turn) return;
      if (after.isEmpty) {
        items = page.items;
      } else {
        // 翻页时排名可能变了，同一条不显示两次
        final known = {for (final item in items) item.id};
        items = [...items, for (final item in page.items) if (known.add(item.id)) item];
      }
      _next = page.next;
      loaded = true;
    } catch (problem) {
      if (turn != _turn) return;
      if (after.isEmpty) items = const [];
      error = problem is CloudException ? tr(problem.message) : tr('连接中断，请重试');
    }
    loading = false;
    notifyListeners();
  }

  @override
  void dispose() {
    _typing?.cancel();
    // 还没回来的请求回来后不再通知
    _turn = -1;
    super.dispose();
  }
}
