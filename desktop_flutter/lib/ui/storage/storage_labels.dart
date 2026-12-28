import 'package:flutter/material.dart';

import '../../cloud/cloud_files_client.dart' show formatCloudBytes;
import '../../i18n/tr.dart';
import '../../storage/storage_rules.dart';

String storageSizeLabel(int bytes) => formatCloudBytes(bytes);

String storageKindLabel(StorageKind kind) => switch (kind) {
  StorageKind.music => tr('音乐缓存'),
  StorageKind.wallpaper => tr('壁纸缓存'),
  StorageKind.download => tr('下载的文件'),
  StorageKind.other => tr('其他缓存'),
  StorageKind.account => tr('账户信息'),
  StorageKind.app => tr('软件本体'),
};

IconData storageKindIcon(StorageKind kind) => switch (kind) {
  StorageKind.music => Icons.music_note_rounded,
  StorageKind.wallpaper => Icons.wallpaper_rounded,
  StorageKind.download => Icons.download_rounded,
  StorageKind.other => Icons.folder_outlined,
  StorageKind.account => Icons.person_outline_rounded,
  StorageKind.app => Icons.apps_rounded,
};

/// 分段条的颜色。每一类固定一种，按这个顺序排时相邻两段连色觉不同的人也分得开。
Color storageKindColor(StorageKind kind, Brightness brightness) => Color(
  (brightness == Brightness.dark
      ? const [0xff338ced, 0xffe76624, 0xff00a888, 0xffd28e05, 0xffe24d8b, 0xff0aac23]
      : const [0xff257de0, 0xfff47230, 0xff00b894, 0xfff2a600, 0xffee7fac, 0xff008a17])[kind.index],
);

/// 删掉以后会失去什么。
String storageLossLabel(StorageKind kind) => switch (kind) {
  StorageKind.music => tr('没网时这些歌就听不了了，再听会重新缓存。'),
  StorageKind.wallpaper => tr('再用到时会重新下载，正在用的这张会留下。'),
  StorageKind.download => tr('文件会从设备上删掉，没网时用不了，要再用得重新下载。'),
  _ => tr('都是软件自己存的，删了不影响使用。'),
};

/// 退出这个登录会失去什么。
String accountLossLabel(String id) => switch (id) {
  'site' => tr('云同步、云存储和社区会用不了，已经同步到云端的不会丢。'),
  'bili' => tr('只能看低清晰度，也看不到收藏夹、历史记录和关注。'),
  _ => tr('会员歌曲和高音质会放不了，要重新登录才行。'),
};

String storageLimitLabel(int bytes) => bytes <= 0 ? tr('不限') : storageSizeLabel(bytes);

String storageOrderLabel(StorageOrder order) => switch (order) {
  StorageOrder.leastUsed => tr('用得最少的'),
  StorageOrder.largest => tr('最大的'),
};

String storageIdleLabel(int days) => days <= 0 ? tr('不删') : tr('{count} 天没用过', {'count': days});

/// 一句话说清这一类现在怎么自动清理。
String storageRuleLabel(StorageRule rule) {
  if (!rule.active) return tr('不自动清理');
  return [
    if (rule.limit > 0) tr('最多 {size}', {'size': storageSizeLabel(rule.limit)}),
    if (rule.idleDays > 0) tr('{count} 天没用过就删', {'count': rule.idleDays}),
  ].join(' · ');
}

String storageDayLabel(int time, DateTime now) {
  final then = DateTime.fromMillisecondsSinceEpoch(time);
  final days = DateTime(now.year, now.month, now.day).difference(DateTime(then.year, then.month, then.day)).inHours;
  // 夏令时那天只有 23 小时
  final count = (days / 24).round();
  return switch (count) {
    <= 0 => tr('今天'),
    1 => tr('昨天'),
    < 60 => tr('{count} 天前', {'count': count}),
    < 730 => tr('{count} 个月前', {'count': count ~/ 30}),
    _ => tr('{count} 年前', {'count': count ~/ 365}),
  };
}

/// 「12MB · 用过 3 次 · 上次用到：昨天」
String storageUsageLabel(StorageItem item, DateTime now) => [
  storageSizeLabel(item.size),
  if (item.uses > 0) tr('用过 {count} 次', {'count': item.uses}),
  if (item.used > 0)
    item.uses > 0
        ? tr('上次用到：{time}', {'time': storageDayLabel(item.used, now)})
        : tr('{time}存的', {'time': storageDayLabel(item.used, now)}),
].join(' · ');
