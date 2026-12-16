import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../i18n/tr.dart';
import '../../video/bili_client.dart';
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
  Timer? poller;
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
        if (ticket == null) return;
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
        }
      });
    } catch (failure) {
      if (mounted) setState(() => status = '二维码生成失败：$failure');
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
            const SizedBox(height: 4),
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
                  onPressed: () async {
                    var raw = cookieController.text.trim();
                    if (raw.isEmpty) return;
                    // 只贴了 SESSDATA 的值时补上键名
                    if (!raw.contains('=')) raw = 'SESSDATA=$raw';
                    final navigator = Navigator.of(context);
                    final messenger = ScaffoldMessenger.of(context);
                    final session = widget.client.session;
                    await session.importCookie(raw);
                    await widget.client.refreshAccount();
                    if (!session.account.isLogin) {
                      // 服务端不认这份 Cookie（过期或抄错），不能当成登录成功
                      await session.logout();
                      messenger.showSnackBar(SnackBar(content: Text(tr('Cookie 无效或已过期，请重新获取'))));
                      return;
                    }
                    if (session.csrf.isEmpty) {
                      messenger.showSnackBar(
                        SnackBar(content: Text(tr('已登录，但 Cookie 里没有 bili_jct：可以观看，无法点赞、投币、收藏和发弹幕'))),
                      );
                    }
                    navigator.pop();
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
