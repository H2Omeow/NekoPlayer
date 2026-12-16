import 'package:flutter/material.dart';

import '../../i18n/tr.dart';
import '../../video/bili_client.dart';

/// 等级标的底色，和 B 站一致：0–1 灰、2 绿、3 蓝、4 黄、5 橙、6 红。
Color levelColor(int level) => switch (level) {
  <= 1 => const Color(0xFF9499A0),
  2 => const Color(0xFF6DC781),
  3 => const Color(0xFF45A8E8),
  4 => const Color(0xFFE5A52B),
  5 => const Color(0xFFF07A2D),
  _ => const Color(0xFFE63A3A),
};

/// 名字后面的「LV5」。
class LevelBadge extends StatelessWidget {
  const LevelBadge(this.level, {super.key});

  final int level;

  @override
  Widget build(BuildContext context) => SmallBadge('LV$level', color: levelColor(level));
}

class SmallBadge extends StatelessWidget {
  const SmallBadge(this.label, {super.key, required this.color, this.foreground = Colors.white, this.outlined = false});

  /// 主色底的「UP」。
  factory SmallBadge.up(BuildContext context) => SmallBadge(
    'UP',
    color: Theme.of(context).colorScheme.primary,
    foreground: Theme.of(context).colorScheme.onPrimary,
  );

  final String label;
  final Color color;
  final Color foreground;
  final bool outlined;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
    decoration: BoxDecoration(
      color: outlined ? null : color,
      border: outlined ? Border.all(color: color) : null,
      borderRadius: BorderRadius.circular(3),
    ),
    child: Text(
      label,
      style: TextStyle(color: outlined ? color : foreground, fontSize: 10, height: 1.25, fontWeight: FontWeight.w700),
    ),
  );
}

/// 评论时间：一天以内写「几小时前」，再早写日期。
String formatCommentTime(int seconds, {DateTime? now}) {
  if (seconds <= 0) return '';
  final current = now ?? DateTime.now();
  final passed = current.difference(DateTime.fromMillisecondsSinceEpoch(seconds * 1000));
  if (passed.inMinutes < 1) return tr('刚刚');
  if (passed.inHours < 1) return tr('{count} 分钟前', {'count': passed.inMinutes});
  if (passed.inHours < 24) return tr('{count} 小时前', {'count': passed.inHours});
  return formatPubdate(seconds, full: false, now: current);
}

/// B 站接口失败时给人看的话。
String biliErrorText(Object failure) {
  if (failure is BiliException) {
    if (failure.restricted) return tr('B 站暂时限制了访问，登录后再试');
    if (failure.needsLogin) return tr('登录状态已失效，请重新登录 B 站账号');
    if (failure.message.isNotEmpty) return tr('加载失败：') + failure.message;
  }
  return tr('加载失败，请检查网络后重试');
}
