import 'package:nekoplayer_desktop/cloud/cloud_files_client.dart';
import 'package:nekoplayer_desktop/cloud/cloud_transfers.dart';
import 'package:nekoplayer_desktop/data/account_store.dart';
import 'package:nekoplayer_desktop/data/library_store.dart';

const _mb = 1024 * 1024;
const _gb = 1024 * _mb;

class SignedInAccounts extends AccountStore {
  @override
  String get siteToken => 'token';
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
      ),
  ];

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
      expiresAt: _in(const Duration(days: 29)),
    ),
  ];
  @override
  Future<void> revokeShare(String token) async => calls.add('revoke $token');
  @override
  Future<SharedCloudFile> shared(String token) async =>
      SharedCloudFile(token, '朋友发来的歌.flac', 30 * _mb, 'audio');
  @override
  Future<CloudChunk> chunk({String? fileId, String? shareToken, required int offset}) async {
    calls.add('chunk ${fileId ?? shareToken}');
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
