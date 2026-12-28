import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import '../deep_links.dart';
import '../i18n/app_language.dart';
import '../i18n/tr.dart';
import '../update/hotfix_state.dart';
import 'neko_theme.dart';

/// 启动时发现好像已经开着一个 NekoPlayer，但它不回应。返回 true 表示仍然打开，false 表示再试一次。
Future<bool> askAboutOtherInstance() async {
  // 正式的语言设置要等确定只有自己之后才读
  final language = AppLanguage();
  await language.initialize();
  final answer = Completer<bool>();
  runApp(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'NekoPlayer',
      theme: nekoTheme(brightness: Brightness.light),
      darkTheme: nekoTheme(),
      locale: language.locale,
      supportedLocales: const [Locale('zh', 'CN'), Locale('zh', 'TW'), Locale('en'), Locale('ja')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: OtherInstancePage(
        onRetry: () => answer.complete(false),
        onContinue: () => answer.complete(true),
        onQuit: () {
          HotfixRuntime.current?.giveBack();
          exit(0);
        },
      ),
    ),
  );
  return answer.future;
}

class OtherInstancePage extends StatefulWidget {
  const OtherInstancePage({super.key, required this.onRetry, required this.onContinue, required this.onQuit});

  final VoidCallback onRetry;
  final VoidCallback onContinue;
  final VoidCallback onQuit;

  @override
  State<OtherInstancePage> createState() => _OtherInstancePageState();
}

class _OtherInstancePageState extends State<OtherInstancePage> {
  bool _answered = false;

  VoidCallback? _once(VoidCallback action) => _answered
      ? null
      : () {
          setState(() => _answered = true);
          action();
        };

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Padding(
          padding: const EdgeInsets.all(NekoSpace.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(tr('NekoPlayer 好像已经开着了'), style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: NekoSpace.md),
              Text(
                tr('但是它没有回应。可能是更新前的旧版本还在运行（看看系统托盘），也可能是别的程序占用了端口 {port}。同时开着两个会互相覆盖设置，请先退出旧的再重试。', {
                  'port': DeepLinkRouter.defaultPort,
                }),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: NekoSpace.xl),
              Wrap(
                spacing: NekoSpace.sm,
                runSpacing: NekoSpace.sm,
                alignment: WrapAlignment.center,
                children: [
                  TextButton(onPressed: _once(widget.onQuit), child: Text(tr('退出'))),
                  OutlinedButton(onPressed: _once(widget.onContinue), child: Text(tr('仍然打开'))),
                  FilledButton(autofocus: true, onPressed: _once(widget.onRetry), child: Text(tr('重试'))),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
