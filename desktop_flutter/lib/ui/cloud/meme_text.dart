import 'package:flutter/material.dart';

import '../../i18n/tr.dart';

/// 3.25、32.5 和 7.99 连点 7 次会弹出它们的来历，和安卓端一致。
class MemeText extends StatelessWidget {
  const MemeText(this.text, {super.key, this.style, this.textAlign});
  final String text;
  final TextStyle? style;
  final TextAlign? textAlign;

  static final _numbers = RegExp(r'(?<![\d.])(3\.25|32\.5|7\.99)(?!\d)');
  static final _taps = <String, int>{};

  /// 云存储页打开时用来告诉服务器；返回 card、later 或空。
  static Future<String> Function(String kind)? onFound;

  static void _tap(BuildContext context, String number) {
    final kind = number == '7.99' ? '799' : '325';
    final count = (_taps[kind] ?? 0) + 1;
    _taps[kind] = count >= 7 ? 0 : count;
    if (count < 7) return;
    final gift = onFound?.call(kind);
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr(kind == '325' ? '已完成今日325大学习' : '799 的来历')),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(kind == '325' ? _story325 : _story799),
                FutureBuilder<String>(
                  future: gift,
                  builder: (context, found) => (found.data ?? '').isEmpty
                      ? const SizedBox.shrink()
                      : Padding(
                          padding: const EdgeInsets.only(top: 16),
                          child: Text(
                            found.data == 'later'
                                ? tr('你找到了 ???，送你 1 张每周重置卡。手里已经有 1 张，用掉后自动补发。')
                                : tr('你找到了 ???，送你 1 张每周重置卡，在「额度」页可以使用。'),
                            style: Theme.of(context).textTheme.titleSmall?.copyWith(
                              color: Theme.of(context).colorScheme.primary,
                            ),
                          ),
                        ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('关闭'))),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final spans = <InlineSpan>[];
    var index = 0;
    for (final match in _numbers.allMatches(text)) {
      if (match.start > index) spans.add(TextSpan(text: text.substring(index, match.start)));
      final number = match.group(0)!;
      spans.add(
        WidgetSpan(
          alignment: PlaceholderAlignment.baseline,
          baseline: TextBaseline.alphabetic,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _tap(context, number),
            child: Text(number, style: style),
          ),
        ),
      );
      index = match.end;
    }
    if (spans.isEmpty) return Text(text, style: style, textAlign: textAlign);
    spans.add(TextSpan(text: text.substring(index)));
    return Text.rich(TextSpan(children: spans), style: style, textAlign: textAlign);
  }
}

// 两段梗的原文和安卓端相同，不翻译
const _story325 =
    '所以325是什么意思🤔，难道是出自明日方舟up主魔法ZC目录2024年3月11日的直播，'
    '彼时由龙哥哥今天又鸽了主办的明日方舟集成战略民间赛事仙术杯第五届正在如火如荼地展开中，'
    '本届仙术杯采取团队赛的形式，ZC 代表冠军厨小队的第二位出战，'
    '使用科学分队焰影苇草开但由于临场过于紧张运气Maybe和肉鸽基础不够扎实等原因'
    '在第三层关底利刃所指暴毙，局内结算325分吗？🤔';

const _story799 =
    '提丰满配 X 模组、二技能打 0–2 重敌人时的对单 DPS：\n'
    '(1189 + 90) × 1.5 ÷ 2.4 = 799.375\n\n'
    '算法刻意不算无视防御、首次加攻和高重加攻，还把二连击折半，所以刚好落在 799 上。';
