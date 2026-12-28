import 'package:nekoplayer_desktop/cloud/cloud_files_client.dart';
import 'package:nekoplayer_desktop/cloud/cloud_public.dart';
import 'package:nekoplayer_desktop/cloud/cloud_transfers.dart';
import 'package:nekoplayer_desktop/data/account_store.dart';
import 'package:nekoplayer_desktop/data/library_store.dart';

const _mb = 1024 * 1024;
const _gb = 1024 * _mb;

class SignedInAccounts extends AccountStore {
  @override
  String get siteToken => 'token';
}

class SignedOutAccounts extends AccountStore {
  @override
  String get siteToken => '';
}

class MemoryTransferStore implements LibraryStore {
  @override
  Future<String?> read() async => null;
  @override
  Future<void> write(String value) async {}
}

CloudTransfers fakeTransfers(FakeCloudClient client) =>
    CloudTransfers(client: client, store: MemoryTransferStore());

/// 不联网的云存储：额度按服务器规则的样子给几组典型数据。
class FakeCloudClient extends CloudFilesClient {
  FakeCloudClient() : super(token: () => 'token');

  final calls = <String>[];
  int cards = 2;
  int weekCards = 0;
  Set<String> gifts = const {};
  Set<String>? received;
  bool sale = false;
  num? orderAmount;
  bool checkedIn = false;
  int borrowed = 0;

  final _now = DateTime.now();
  int _in(Duration time) => _now.add(time).millisecondsSinceEpoch;

  late List<CloudFile> items = [
    for (final (index, (name, size, category)) in const [
      ('夜航星 (Live).flac', 24 * _mb, 'audio'),
      ('毕业旅行混剪.mp4', 48 * _mb, 'video'),
      ('专辑封面.png', 3 * _mb, 'image'),
      ('歌单备份 2026 冬.zip', 320 * _mb, 'custom'),
    ].indexed)
      CloudFile(
        id: 'f$index',
        name: name,
        size: size,
        category: category,
        createdAt: _in(Duration(days: -index - 1)),
        publicId: name.startsWith('歌单') ? 'p0' : '',
        savedFrom: name.startsWith('专辑') ? 'public:p9' : '',
      ),
  ];

  // ---------- 公开文件库 ----------

  static const tags = [
    PublicTag('game', '游戏', [
      PublicTag('game-homebrew', '自制'),
      PublicTag('game-galgame', 'galgame'),
      PublicTag('game-patch', '汉化补丁'),
      PublicTag('game-mod', '模组'),
      PublicTag('game-pack', '整合包'),
      PublicTag('game-save', '存档'),
      PublicTag('game-other', '其他'),
    ]),
    PublicTag('tool', '工具', [
      PublicTag('tool-system', '系统优化'),
      PublicTag('tool-browser', '网页浏览'),
      PublicTag('tool-player', '影音播放'),
      PublicTag('tool-download', '下载传输'),
      PublicTag('tool-image', '图像处理'),
      PublicTag('tool-av', '音视频处理'),
      PublicTag('tool-office', '办公学习'),
      PublicTag('tool-android', '安卓应用'),
      PublicTag('tool-other', '其他'),
    ]),
    PublicTag('look', '美化', [
      PublicTag('look-theme', '主题'),
      PublicTag('look-font', '字体'),
      PublicTag('look-icon', '图标'),
      PublicTag('look-cursor', '鼠标指针'),
      PublicTag('look-pet', '桌宠'),
      PublicTag('look-other', '其他'),
    ]),
    PublicTag('music', '音乐', [
      PublicTag('music-original', '原创'),
      PublicTag('music-cover', '翻唱'),
      PublicTag('music-backing', '伴奏'),
      PublicTag('music-sfx', '音效素材'),
      PublicTag('music-lyrics', '歌词'),
      PublicTag('music-other', '其他'),
    ]),
    PublicTag('image', '图片', [
      PublicTag('image-art', '插画'),
      PublicTag('image-wallpaper', '壁纸'),
      PublicTag('image-avatar', '头像'),
      PublicTag('image-sticker', '表情包'),
      PublicTag('image-photo', '摄影'),
      PublicTag('image-other', '其他'),
    ]),
    PublicTag('video', '视频', [
      PublicTag('video-original', '原创'),
      PublicTag('video-edit', '剪辑'),
      PublicTag('video-record', '录屏'),
      PublicTag('video-mmd', 'MMD'),
      PublicTag('video-other', '其他'),
    ]),
    PublicTag('doc', '文档', [
      PublicTag('doc-guide', '教程'),
      PublicTag('doc-study', '学习资料'),
      PublicTag('doc-novel', '原创小说'),
      PublicTag('doc-template', '模板'),
      PublicTag('doc-other', '其他'),
    ]),
    PublicTag('dev', '开发', [
      PublicTag('dev-source', '源码'),
      PublicTag('dev-plugin', '插件'),
      PublicTag('dev-script', '脚本'),
      PublicTag('dev-model', 'AI 模型'),
      PublicTag('dev-other', '其他'),
    ]),
    PublicTag('other', '其他'),
  ];

  late List<PublicFile> library = [
    for (final (id, name, size, category, owner, tag, tagName, group, downloads, mine) in const [
      ('p1', '雪夜列车 汉化版 v1.2.zip', 860 * _mb, 'custom', '白露', 'game-galgame', 'galgame', '游戏', 128, false),
      ('p2', '桌面整理小工具.exe', 6 * _mb, 'custom', '一个名字特别特别长的用户', 'tool-system', '系统优化', '工具', 46, false),
      ('p0', '歌单备份 2026 冬.zip', 320 * _mb, 'custom', '我', 'other', '其他', '', 3, true),
      ('p3', '像素小镇原声.flac', 38 * _mb, 'audio', '阿澄', 'game-homemade', '自制', '游戏', 0, false),
    ])
      PublicFile(
        id: id,
        name: name,
        size: size,
        category: category,
        owner: owner,
        tagId: tag,
        tag: tagName,
        group: group,
        downloads: downloads,
        publishedAt: _in(const Duration(days: -1)),
        mine: mine,
        saved: id == 'p3',
      ),
  ];
  MyPublic? mineOverride;

  /// 一页几个；0 是不分页。
  int pageSize = 0;

  @override
  Future<PublicPage> publicFiles(PublicQuery query, String after) async {
    calls.add('public ${query.tag}|${query.text}|${query.hot ? 'hot' : 'new'}|$after');
    final rows = [
      for (final file in library)
        if ((query.tag.isEmpty || file.tagId.startsWith(query.tag)) && file.name.contains(query.text)) file,
    ];
    if (query.hot) rows.sort((a, b) => b.downloads - a.downloads);
    final start = int.tryParse(after) ?? 0;
    final end = pageSize == 0 ? rows.length : (start + pageSize).clamp(0, rows.length);
    return PublicPage(rows.sublist(start, end), end < rows.length ? '$end' : '');
  }

  @override
  Future<List<PublicTag>> publicTags() async => tags;
  @override
  Future<MyPublic> myPublic() async =>
      mineOverride ??
      MyPublic(
        tags: tags,
        left: 18,
        items: [
          for (final file in library)
            if (file.mine) MyPublicFile(file, fileId: 'f3', saves: 2),
        ],
      );
  @override
  Future<NewCategory?> publish(String fileId, CategoryChoice tag) async {
    calls.add(tag.fresh ? 'publish $fileId new:${tag.newName}@${tag.parent}' : 'publish $fileId ${tag.id}');
    return tag.fresh ? NewCategory(tag.newName) : null;
  }

  @override
  Future<void> putThumb(String fileId, List<int> bytes) async => calls.add('thumb $fileId');
  @override
  Future<void> unpublish(String publicId) async {
    calls.add('unpublish $publicId');
    library = library.where((file) => file.id != publicId).toList();
  }

  @override
  Future<void> savePublic(String publicId) async => calls.add('save $publicId');
  @override
  Future<void> reportPublic(String publicId, String reason, String note) async =>
      calls.add('report $publicId $reason $note');

  static const tiers = [
    CloudTier(
      id: 'sponsor',
      label: 'Pro',
      price: 7.99,
      storageBytes: 34896609280,
      fiveBytes: 1744830464,
      weekBytes: 17448304640,
      weekCardDays: 60,
      trafficNote: '= 免费 × 3.25',
    ),
    CloudTier(
      id: 'sponsor_plus',
      label: 'Max',
      price: 32.5,
      storageBytes: 106 * _gb,
      fiveBytes: 5690831667,
      weekBytes: 53 * _gb,
      weekCardDays: 30,
      storageNote: '≈ Pro × 3.25',
      trafficNote: '≈ Pro × 3.25',
    ),
    CloudTier(
      id: 'sponsor_pro',
      label: 'Ultra',
      price: 64.8,
      storageBytes: 212 * _gb,
      fiveBytes: 11381663334,
      weekBytes: 106 * _gb,
      weekCardDays: 30,
      storageNote: '= Max × 2',
      trafficNote: '= Max × 2',
    ),
  ];

  CloudState get current => CloudState(
    tier: const CloudTier(
      id: 'free',
      label: '免费',
      price: 0,
      storageBytes: 5 * _gb,
      fiveBytes: 500 * _mb,
      weekBytes: 5 * _gb,
      fileLimits: [_gb, _gb, _gb, _gb],
    ),
    storage: const CloudMeter(395 * _mb, 5 * _gb),
    files: items.length,
    fileLimit: 50,
    five: CloudMeter(500 * _mb, 500 * _mb, _in(Duration(hours: 2 + borrowed * 10))),
    extra: CloudMeter(0, borrowed * 500 * _mb),
    week: CloudMeter((1200 + borrowed * 500) * _mb, 5 * _gb, _in(Duration(days: 4 + borrowed))),
    available: borrowed * 500 * _mb,
    sitePaused: false,
    borrowMax: 7 - borrowed,
    borrowBytes: 500 * _mb,
    borrowHours: 10,
    borrowDays: 1,
    fiveCards: cards,
    weekCards: weekCards,
    gifts: gifts,
    received: received,
    tasks: CloudTasks(
      checkedIn: checkedIn,
      transferred: true,
      listenSeconds: 780,
      listenNeed: 1200,
      todayDone: checkedIn,
      points: checkedIn ? 4 : 3,
      weekNeed: 5,
      weekEndsAt: _in(const Duration(days: 3)),
      weeks: 2,
      weeksNeed: 4,
      hidden: found,
      inviteCode: '7KQ2MXRA',
      canEnterInvite: !calls.any((call) => call.startsWith('invite')),
    ),
  );

  @override
  Future<({List<CloudFile> files, CloudState? state})> files() async =>
      (files: List.of(items), state: current);
  @override
  Future<CloudState> state() async => current;
  @override
  Future<CloudState> borrow(int count) async {
    calls.add('borrow $count');
    borrowed += count;
    return current;
  }

  @override
  Future<CloudState> useCard(String kind) async {
    calls.add('card $kind');
    cards--;
    return current;
  }

  @override
  Future<CloudState> checkIn() async {
    checkedIn = true;
    return current;
  }

  bool found = false;
  @override
  Future<String> mark(String kind) async {
    if (found) return '';
    found = true;
    return 'card';
  }

  @override
  Future<CloudState> enterInvite(String code) async {
    calls.add('invite $code');
    return current;
  }

  @override
  Future<void> rename(String id, String name) async => calls.add('rename $id $name');
  @override
  Future<void> delete(String id) async {
    calls.add('delete $id');
    items = items.where((file) => file.id != id).toList();
  }

  @override
  Future<String> share(
    String id, {
    required bool direct,
    required int days,
    int maxDownloads = 0,
  }) async {
    calls.add('share $id $direct $days $maxDownloads');
    return 'https://player.nekoh2o.top/${direct ? 'd' : 'c'}/Token1234567';
  }

  @override
  Future<List<CloudShare>> shares() async => [
    CloudShare(
      token: 'a',
      name: '夜航星 (Live).flac',
      size: 24 * _mb,
      direct: false,
      url: 'https://player.nekoh2o.top/c/a',
      downloads: 3,
      maxDownloads: 0,
      expiresAt: _in(const Duration(days: 6)),
    ),
    CloudShare(
      token: 'b',
      name: '专辑封面.png',
      size: 3 * _mb,
      direct: true,
      url: 'https://player.nekoh2o.top/d/b/x.png',
      downloads: 1,
      maxDownloads: 5,
      expiresAt: 0,
    ),
  ];
  @override
  Future<void> revokeShare(String token) async => calls.add('revoke $token');
  @override
  Future<SharedCloudFile> shared(String token) async =>
      SharedCloudFile(token, '朋友发来的歌.flac', 30 * _mb, 'audio');
  @override
  Future<CloudChunk> chunk({
    String? fileId,
    String? shareToken,
    String? publicId,
    String? wallpaperId,
    required int offset,
  }) async {
    calls.add('chunk ${fileId ?? shareToken ?? publicId ?? wallpaperId}');
    throw CloudException(
      429,
      '5 小时额度已用完',
      quotaReason: 'five',
      resetAt: _in(const Duration(hours: 2)),
    );
  }

  @override
  Future<({List<CloudNotice> items, int unread})> notices() async => (
    items: [CloudNotice('收到 1 张 5 小时重置卡', '在云存储的「额度」页可以使用。', _in(Duration.zero), read: false)],
    unread: 1,
  );
  @override
  Future<void> markNoticesRead() async {}
  @override
  Future<CloudPricing> pricing() async => sale
      ? CloudPricing([
          for (final tier in tiers)
            CloudTier(
              id: tier.id,
              label: tier.label,
              price: (tier.price * 80).round() / 100,
              originalPrice: tier.price,
              storageBytes: tier.storageBytes,
              fiveBytes: tier.fiveBytes,
              weekBytes: tier.weekBytes,
              weekCardDays: tier.weekCardDays,
              storageNote: tier.storageNote,
              trafficNote: tier.trafficNote,
            ),
        ], CloudDiscount('元旦优惠', 80, DateTime(2027, 1, 4).millisecondsSinceEpoch))
      : const CloudPricing(tiers);
  @override
  Future<({String id, num? amount})> createOrder(String tier, int months) async {
    calls.add('order $tier $months');
    await Future<void>.delayed(const Duration(milliseconds: 300));
    return (id: 'NP20270101-000001', amount: orderAmount);
  }

  @override
  Future<List<CloudOrder>> myOrders() async => [
    CloudOrder(
      id: 'NP20261217-000325',
      tier: 'sponsor',
      months: 1,
      status: 'pending',
      amount: 7.99,
      createdAt: _in(Duration.zero),
    ),
  ];
}
