import 'dart:async';

import 'package:flutter/material.dart';

import '../../i18n/tr.dart';
import '../../update/update_checker.dart';
import '../../update/update_controller.dart';
import '../toast.dart';

/// 首次启动：要不要开启热更新。必须选一个，不能点旁边关掉。
Future<bool?> askAboutHotfix(BuildContext context) => showDialog<bool>(
  context: context,
  barrierDismissible: false,
  builder: (context) => AlertDialog(
    title: Text(tr('开启热更新？')),
    scrollable: true,
    content: SizedBox(
      width: 420,
      child: Text(tr('修好小问题时，会在后台下载几 MB 的补丁，下次打开软件就生效，不用重新安装。以后可以在「关于」页更改。')),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('暂不开启'))),
      FilledButton(autofocus: true, onPressed: () => Navigator.pop(context, true), child: Text(tr('开启（推荐）'))),
    ],
  ),
);

/// 补丁下好了：不打断用户，想马上用可以点「立即重启」。
void showHotfixReady(BuildContext context, UpdateController updates, ReleaseInfo release) => showActionToast(
  context,
  tr('修复版 {version} 已下载，下次打开软件时生效', {'version': release.version}),
  label: tr('立即重启'),
  onPressed: (context) => unawaited(_restart(context, updates)),
);

Future<void> _restart(BuildContext context, UpdateController updates) async {
  if (await updates.restart() || !context.mounted) return;
  ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(tr('没能自动重启，请关掉软件再打开。'))));
}

/// 热更新在启动时要做的事：说一声换了版本、第一次问要不要开、检查到新版本先试补丁。
class HotfixPrompts {
  HotfixPrompts({
    required this.context,
    required this.updates,
    required this.offer,
    required this.busy,
    this.settle = const Duration(milliseconds: 1500),
  });

  /// 界面没了以后返回 null。
  final BuildContext? Function() context;
  final UpdateController updates;

  /// 补丁走不通时：弹出原来的「有新版本」。
  final void Function(ReleaseInfo release) offer;

  /// 正在全屏看视频，先不打扰。
  final bool Function() busy;

  /// 启动后先让界面画出来。
  final Duration settle;

  Future<void>? _started;

  Future<void> start() => _started ??= _start();

  Future<void> _start() async {
    final runtime = updates.hotfix?.runtime;
    if (runtime == null) return;
    await updates.load();
    await Future<void>.delayed(settle);
    final notice = switch (runtime) {
      _ when runtime.failed != null => tr('修复版 {version} 没能正常启动，已换回 {installed}', {
        'version': runtime.failed!,
        'installed': runtime.installed,
      }),
      _ when runtime.takeFirstRun() => tr('已更新到 {version}', {'version': runtime.active!}),
      _ => null,
    };
    if (notice != null) {
      if (await _free() case final context? when context.mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(notice)));
      }
    }
    if (updates.hotfixChoice != null) return;
    final context = await _free();
    if (context == null || !context.mounted) return;
    final choice = await askAboutHotfix(context);
    if (choice != null) await updates.setHotfix(choice);
  }

  /// 自动检查发现了新版本。
  Future<void> found(ReleaseInfo release) async {
    // 还在问要不要开启时等用户选完，免得两个弹窗叠在一起
    await start();
    final ready = await updates.prepareHotfix(release);
    if (!ready) {
      if (context() != null) offer(release);
      return;
    }
    if (await _free() case final context? when context.mounted) showHotfixReady(context, updates, release);
  }

  /// 等到没有别的弹窗、也没在全屏看视频；界面没了返回 null。
  Future<BuildContext?> _free() async {
    while (true) {
      final context = this.context();
      if (context == null || !context.mounted) return null;
      if (!busy() && !_covered(context)) return context;
      await Future<void>.delayed(const Duration(seconds: 1));
    }
  }

  static bool _covered(BuildContext context) {
    Route<dynamic>? top;
    Navigator.of(context, rootNavigator: true).popUntil((route) {
      top = route;
      return true;
    });
    return top is PopupRoute;
  }
}
