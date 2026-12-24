import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../i18n/tr.dart';
import '../../video/bili_client.dart';
import '../../video/browser_login.dart';
import '../neko_theme.dart';

/// B 站扫码登录：二维码 + 2 秒轮询 + Cookie 手动导入。
class BiliLoginDialog extends StatefulWidget {
  const BiliLoginDialog({super.key, required this.client});

  final BiliClient client;

  @override
  State<BiliLoginDialog> createState() => _BiliLoginDialogState();
}

class _BiliLoginDialogState extends State<BiliLoginDialog> {
  BiliQrTicket? ticket;
  String status = '正在生成二维码…';
  bool expired = false;
  bool busy = false;
  Timer? poller;
  bool polling = false;
  final cookieController = TextEditingController();

  @override
  void initState() {
    super.initState();
    unawaited(_generate());
  }

  @override
  void dispose() {
    poller?.cancel();
    cookieController.dispose();
    super.dispose();
  }

  Future<void> _generate() async {
    poller?.cancel();
    setState(() {
      status = '正在生成二维码…';
      expired = false;
    });
    try {
      final next = await widget.client.qrGenerate();
      if (!mounted) return;
      setState(() {
        ticket = next;
        status = '打开哔哩哔哩 App 扫一扫';
      });
      poller = Timer.periodic(const Duration(seconds: 2), (_) async {
        // 网络慢时上一次还没回来就不再问：两次都回答「成功」会把后面的页面也关掉
        if (ticket == null || polling) return;
        polling = true;
        try {
          final result = await widget.client.qrPoll(ticket!.key);
          if (!mounted) return;
          switch (result.state) {
            case BiliQrState.waiting:
              setState(() => status = '等待扫码');
              break;
            case BiliQrState.scanned:
              setState(() => status = '已扫码，请在手机上确认');
              break;
            case BiliQrState.success:
              poller?.cancel();
              if (mounted) Navigator.of(context).pop();
              break;
            case BiliQrState.expired:
              poller?.cancel();
              setState(() {
                expired = true;
                status = result.message;
              });
              break;
          }
        } catch (_) {
          // 轮询失败继续重试
        } finally {
          polling = false;
        }
      });
    } catch (failure) {
      if (mounted) setState(() => status = '二维码生成失败：$failure');
    }
  }

  /// 能用就登录并关掉窗口，返回 true。
  Future<bool> _import(String cookie, {bool quiet = false}) async {
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final session = widget.client.session;
    final (previous, account) = (session.cookieHeader, session.account);
    await session.importCookie(cookie);
    await widget.client.refreshAccount();
    if (!session.account.isLogin) {
      // 服务端不认这份 Cookie（过期或抄错），不能当成登录成功；原来登录着的也不能被它顶掉
      previous.isEmpty ? await session.logout() : await session.restore(previous, account);
      if (!quiet) messenger.showSnackBar(SnackBar(content: Text(tr('Cookie 无效或已过期，请重新获取'))));
      return false;
    }
    if (session.csrf.isEmpty) {
      messenger.showSnackBar(
        SnackBar(content: Text(tr('已登录，但 Cookie 里没有 bili_jct：可以观看，无法点赞、投币、收藏和发弹幕'))),
      );
    }
    if (mounted) navigator.pop();
    return true;
  }

  /// 用浏览器里已经登录的 B 站账号，读哪个由用户选。
  Future<void> _fromBrowser() async {
    final messenger = ScaffoldMessenger.of(context);
    void say(String text) => messenger.showSnackBar(SnackBar(content: Text(text)));
    setState(() => busy = true);
    try {
      final browsers = <String, List<BrowserProfile>>{};
      for (final profile in installedBrowsers()) {
        (browsers[profile.browser] ??= []).add(profile);
      }
      final (usual, web) = await (defaultBrowser(), WebLoginWindow.available()).wait;
      if (!mounted) return;
      final source = await showDialog<LoginSource>(
        context: context,
        builder: (_) => BrowserPicker(browsers: browsers, usual: usual, web: web),
      );
      if (source == null || !mounted) return;
      if (source.web) {
        final cookie = await WebLoginWindow.open(tr('登录 B 站账号'));
        if (cookie != null && mounted) await _import(cookie);
        return;
      }
      var profiles = source.profiles;
      if (profiles == null) {
        final folder = await getDirectoryPath(confirmButtonText: tr('选择这个文件夹'));
        if (folder == null || !mounted) return;
        profiles = browserProfilesIn(folder);
      }
      final found = await readBrowserLogins(profiles);
      if (!mounted) return;
      if (found.isEmpty) {
        say(tr('这个浏览器里没有找到 B 站登录信息，请先在里面登录，或改用扫码。'));
        return;
      }
      // 同一个浏览器里登录过几个账号：先试第一个能用的
      for (final login in found) {
        if (await _import(login.cookie, quiet: login != found.last) || !mounted) return;
      }
    } catch (_) {
      say(tr('读取浏览器失败，请改用扫码。'));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Row(
        children: [
          Text(tr('登录 B 站账号')),
          const Spacer(),
          IconButton(onPressed: () => Navigator.of(context).pop(), icon: const Icon(Icons.close, size: 18)),
        ],
      ),
      // 窗口矮的时候放不下，要能滚动
      scrollable: true,
      content: SizedBox(
        width: 340,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.all(NekoSpace.md),
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(NekoRadius.card)),
              child: Column(
                children: [
                  ticket == null
                      ? const SizedBox(height: 200, child: Center(child: CircularProgressIndicator()))
                      : Opacity(
                          opacity: expired ? 0.25 : 1,
                          child: QrImageView(data: ticket!.url, size: 200, backgroundColor: Colors.white),
                        ),
                  const SizedBox(height: 8),
                  GestureDetector(
                    onTap: _generate,
                    child: Text(
                      expired ? tr('点击刷新二维码') : tr('二维码 180 秒后失效 · 点击刷新'),
                      style: TextStyle(fontSize: 11, color: colors.primary),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: NekoSpace.md),
            Text(
              status,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
            ),
            const SizedBox(height: NekoSpace.md),
            Text(
              tr('登录后可播放 1080P / 4K、发送弹幕，并同步收藏与历史。'),
              style: Theme.of(context).textTheme.labelSmall?.copyWith(color: colors.onSurfaceVariant),
            ),
            const SizedBox(height: NekoSpace.sm),
            OutlinedButton.icon(
              onPressed: busy ? null : () => unawaited(_fromBrowser()),
              icon: const Icon(Icons.public_rounded, size: 18),
              label: Text(busy ? tr('正在读取…') : tr('用浏览器里的登录')),
            ),
            const SizedBox(height: NekoSpace.sm),
            TextField(
              controller: cookieController,
              maxLines: 2,
              style: const TextStyle(fontSize: 12),
              decoration: InputDecoration(
                hintText: tr('已有 Cookie？粘贴 SESSDATA=...; bili_jct=...'),
                hintStyle: const TextStyle(fontSize: 11),
                isDense: true,
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                TextButton.icon(
                  onPressed: () async {
                    final data = await Clipboard.getData(Clipboard.kTextPlain);
                    final text = data?.text?.trim() ?? '';
                    if (text.isEmpty) return;
                    cookieController.text = text;
                  },
                  icon: const Icon(Icons.content_paste, size: 16),
                  label: Text(tr('从剪贴板粘贴')),
                ),
                const Spacer(),
                TextButton(
                  onPressed: busy
                      ? null
                      : () {
                          final raw = cookieController.text.trim();
                          if (raw.isEmpty) return;
                          // 只贴了 SESSDATA 的值时补上键名
                          unawaited(_import(raw.contains('=') ? raw : 'SESSDATA=$raw'));
                        },
                  child: Text(tr('导入 Cookie')),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// 选中的来源：网页窗口、某个浏览器，或者（[profiles] 为 null）自己指定文件夹。
typedef LoginSource = ({bool web, List<BrowserProfile>? profiles});

/// 选从哪里拿登录信息。
class BrowserPicker extends StatelessWidget {
  const BrowserPicker({super.key, required this.browsers, required this.usual, required this.web});

  final Map<String, List<BrowserProfile>> browsers;

  /// 默认浏览器的名字。
  final String usual;

  /// 能不能在软件里打开网页登录。
  final bool web;

  @override
  Widget build(BuildContext context) {
    final names = [
      if (browsers.containsKey(usual)) usual,
      for (final name in browsers.keys)
        if (name != usual) name,
    ];
    Widget row(IconData icon, String title, String? hint, LoginSource source) => ListTile(
      leading: Icon(icon),
      title: Text(title),
      subtitle: hint == null ? null : Text(hint),
      onTap: () => Navigator.pop(context, source),
    );
    return AlertDialog(
      title: Text(tr('用哪里的登录？')),
      contentPadding: const EdgeInsets.symmetric(vertical: NekoSpace.md),
      scrollable: true,
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final name in names)
              row(Icons.public_rounded, name, name == usual ? tr('默认浏览器') : null, (web: false, profiles: browsers[name])),
            if (web) row(Icons.open_in_new_rounded, tr('在软件里打开网页登录'), tr('打开 B 站官网，登录后自动完成'), (web: true, profiles: null)),
            row(Icons.folder_open_rounded, tr('选择其他浏览器…'), tr('自己指定浏览器的资料文件夹'), (web: false, profiles: null)),
            Padding(
              padding: const EdgeInsets.fromLTRB(NekoSpace.xl, NekoSpace.sm, NekoSpace.xl, 0),
              child: Text(
                Platform.isWindows
                    ? tr('只读取你选中的那一个，而且只读 B 站的登录信息。Windows 上的 Chrome 和 Edge 不让别的软件读取。')
                    : tr('只读取你选中的那一个，而且只读 B 站的登录信息。'),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
              ),
            ),
          ],
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('取消')))],
    );
  }
}
