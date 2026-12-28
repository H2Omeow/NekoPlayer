import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/ui/settings/settings_browser.dart';
import 'package:nekoplayer_desktop/ui/widgets/page_layout.dart';
import 'package:nekoplayer_desktop/ui/widgets/settings_list.dart';

void main() {
  Widget app(ValueChanged<String> log) => MaterialApp(
    home: Builder(
      builder: (context) => Scaffold(
        body: PanelPage(
          children: [
            SettingsBrowser(
              groups: [
                SettingsGroup('播放', Icons.play_arrow, [
                  SettingsTile(title: '在线播放音质', subtitle: '从下一首开始生效', onTap: () => log('音质')),
                  SettingsSwitchTile(title: '显示歌词翻译', value: true, onChanged: (_) => log('翻译')),
                ]),
                const SettingsGroup('空的', Icons.abc, []),
                SettingsGroup('外观与桌面', Icons.palette, [
                  SettingsTile(
                    title: '桌面歌词与系统控制',
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => DetailPage(
                          title: '子页',
                          children: [
                            const SizedBox(height: 2000),
                            SettingsSection(children: [SettingsTile(title: '歌词外观', onTap: () {})]),
                            const SizedBox(height: 2000),
                          ],
                        ),
                      ),
                    ),
                  ),
                ]),
              ],
            ),
          ],
        ),
      ),
    ),
  );

  testWidgets('一次只看一类，空的那类不出现；窄窗口换成标签', (tester) async {
    await tester.pumpWidget(app((_) {}));
    expect(find.text('在线播放音质'), findsOneWidget);
    expect(find.text('桌面歌词与系统控制'), findsNothing);
    expect(find.text('空的'), findsNothing);
    await tester.tap(find.text('外观与桌面'));
    await tester.pump();
    expect(find.text('在线播放音质'), findsNothing);
    expect(find.text('桌面歌词与系统控制'), findsOneWidget);
    expect(find.byType(ChoiceChip), findsNothing);
    tester.view.physicalSize = const Size(480, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pump();
    expect(find.byType(ChoiceChip), findsNWidgets(2));
    expect(find.text('桌面歌词与系统控制'), findsOneWidget);
  });

  testWidgets('搜索不分类，能直接改；说明里的字也算，找不到就说一声', (tester) async {
    final log = <String>[];
    await tester.pumpWidget(app(log.add));
    await tester.enterText(find.byType(TextField), '翻译 歌词');
    await tester.pump();
    expect(find.text('在线播放音质'), findsNothing);
    await tester.tap(find.text('显示歌词翻译'));
    expect(log, ['翻译']);
    await tester.enterText(find.byType(TextField), '下一首');
    await tester.pump();
    expect(find.text('在线播放音质'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '不存在');
    await tester.pump();
    expect(find.text('没有找到相关的设置'), findsOneWidget);
    await tester.tap(find.byTooltip('清空'));
    await tester.pump();
    expect(find.text('在线播放音质'), findsOneWidget);
  });

  testWidgets('子页里的也搜得到，点了滚到那一项', (tester) async {
    await tester.pumpWidget(app((_) {}));
    await tester.enterText(find.byType(TextField), '歌词外观');
    await tester.pump();
    expect(find.text('外观与桌面 › 桌面歌词与系统控制'), findsOneWidget);
    await tester.tap(find.widgetWithText(SettingsTile, '歌词外观'));
    await tester.pumpAndSettle();
    expect(find.text('子页'), findsOneWidget);
    expect(find.text('歌词外观').hitTestable(), findsOneWidget);
  });

  test('索引里的名字和界面上的一字不差', () {
    final source = StringBuffer();
    for (final file in Directory('lib/ui').listSync(recursive: true).whereType<File>()) {
      if (file.path.endsWith('.dart') && !file.path.endsWith('settings_browser.dart')) source.write(file.readAsStringSync());
    }
    final text = '$source';
    for (final MapEntry(:key, :value) in settingsInside().entries) {
      for (final name in [key, ...value]) {
        expect(text, contains("tr('$name')"), reason: '$key › $name');
      }
    }
  });
}
