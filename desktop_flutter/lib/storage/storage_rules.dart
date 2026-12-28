import '../domain/online_music.dart';

/// 占地方的东西分成这几类。前四类能设自动清理。
enum StorageKind {
  music,
  wallpaper,
  download,
  other,
  account,
  app;

  bool get cleanable => index <= other.index;
}

enum StorageOrder { leastUsed, largest }

/// 一类东西什么时候自动删、先删哪些。
class StorageRule {
  const StorageRule({this.limit = 0, this.order = StorageOrder.leastUsed, this.idleDays = 0});

  /// 超过多少字节就删到这个数以内；0 是不限。
  final int limit;
  final StorageOrder order;

  /// 多少天没用过就删；0 是不删。
  final int idleDays;

  bool get active => limit > 0 || idleDays > 0;

  StorageRule copyWith({int? limit, StorageOrder? order, int? idleDays}) => StorageRule(
    limit: limit ?? this.limit,
    order: order ?? this.order,
    idleDays: idleDays ?? this.idleDays,
  );

  Map<String, dynamic> toJson() => {'limit': limit, 'order': order.name, 'idleDays': idleDays};

  factory StorageRule.fromJson(Map<String, dynamic> json) {
    final limit = json['limit'] as int;
    final idleDays = json['idleDays'] as int;
    if (limit < 0 || idleDays < 0) throw const FormatException('Invalid storage rule');
    return StorageRule(limit: limit, order: StorageOrder.values.byName(json['order'] as String), idleDays: idleDays);
  }

  @override
  bool operator ==(Object other) =>
      other is StorageRule && other.limit == limit && other.order == order && other.idleDays == idleDays;

  @override
  int get hashCode => Object.hash(limit, order, idleDays);
}

const storageMegabyte = 1024 * 1024;

const defaultStorageRules = {
  StorageKind.music: StorageRule(limit: 512 * storageMegabyte),
  StorageKind.wallpaper: StorageRule(limit: 200 * storageMegabyte),
  StorageKind.download: StorageRule(),
  StorageKind.other: StorageRule(),
};

/// 能单独看、单独删的一项：一首歌、一张壁纸、一个文件、一个登录。
class StorageItem {
  const StorageItem({
    required this.kind,
    required this.id,
    required this.title,
    required this.size,
    this.detail = '',
    this.used = 0,
    this.uses = 0,
    this.kept = false,
    this.inUse = false,
    this.onlyCopy = false,
    this.image,
    this.path,
    this.song,
    this.source,
  });

  final StorageKind kind;
  final String id;
  final String title;
  final String detail;
  final int size;

  /// 最近一次用到的时间（毫秒）；没用过就是存下来的时间，0 是不知道。
  final int used;
  final int uses;

  /// 自动清理不动它。
  final bool kept;

  /// 正在播放、正在当背景或者正在下，这时不能删。
  final bool inUse;

  /// 只有本机这一份，删了找不回来：不自动删，不算进上限，清空也跳过，只能一项一项地删。
  final bool onlyCopy;

  /// 封面地址。
  final String? image;

  /// 本机上的文件。
  final String? path;
  final OnlineSong? song;

  /// 架子自己认得的原物，删的时候用。
  final Object? source;

  StorageItem marked({required bool kept, required int uses, required int used}) => StorageItem(
    kind: kind,
    id: id,
    title: title,
    detail: detail,
    size: size,
    used: used,
    uses: uses,
    kept: kept,
    inUse: inUse,
    onlyCopy: onlyCopy,
    image: image,
    path: path,
    song: song,
    source: source,
  );
}

int storageSize(Iterable<StorageItem> items) => items.fold(0, (total, item) => total + item.size);

/// 按 [rule] 现在该删哪些。保留的和正在用的从不在内，但它们占的地方照样算进总量。
///
/// 一天内用过的排在最后：刚存下来的只用过一次，不这样新歌总是第一个被删。刚下载好的文件则完全不动，
/// 不能让人等了半天，下完就没了。
List<StorageItem> cleanupPlan(List<StorageItem> items, StorageRule rule, DateTime now) {
  final fresh = now.subtract(const Duration(days: 1)).millisecondsSinceEpoch;
  final free = items
      .where(
        (item) =>
            !item.kept &&
            !item.inUse &&
            !item.onlyCopy &&
            item.size > 0 &&
            !(item.kind == StorageKind.download && item.used > fresh),
      )
      .toList();
  final plan = <StorageItem>[];
  if (rule.idleDays > 0) {
    final deadline = now.subtract(Duration(days: rule.idleDays)).millisecondsSinceEpoch;
    plan.addAll(free.where((item) => item.used > 0 && item.used < deadline));
    free.removeWhere(plan.contains);
  }
  if (rule.limit <= 0) return plan;
  var total = storageSize(items.where((item) => !item.onlyCopy)) - storageSize(plan);
  if (total <= rule.limit) return plan;
  free.sort((first, second) {
    final firstFresh = first.used > fresh, secondFresh = second.used > fresh;
    if (firstFresh != secondFresh) return firstFresh ? 1 : -1;
    final order = switch (rule.order) {
      StorageOrder.largest => second.size.compareTo(first.size),
      StorageOrder.leastUsed => first.uses.compareTo(second.uses),
    };
    return order != 0 ? order : first.used.compareTo(second.used);
  });
  for (final item in free) {
    if (total <= rule.limit) break;
    plan.add(item);
    total -= item.size;
  }
  return plan;
}
