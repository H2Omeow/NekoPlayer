import 'package:flutter/material.dart';

import '../../i18n/tr.dart';
import '../../video/bili_client.dart';
import 'video_login_dialog.dart';

void showBiliLogin(BuildContext context, BiliClient client) => showDialog<void>(
  context: context,
  builder: (_) => BiliLoginDialog(client: client),
);

void showVideoToast(BuildContext context, String message) => ScaffoldMessenger.of(context)
  ..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(message)));

/// 把互动失败翻译成用户能据此行动的话，而不是一律「请先登录」。
String biliActionError(BiliClient client, String action, Object failure) {
  if (failure is BiliException) {
    if (failure.code == BiliException.noCsrf) {
      return tr('当前登录信息缺少 bili_jct，无法{action}。请改用扫码登录，或重新导入完整 Cookie', {'action': action});
    }
    if (failure.needsLogin) {
      return client.session.account.isLogin
          ? tr('登录状态已失效，请重新登录 B 站账号')
          : tr('{action}失败，请先登录 B 站账号', {'action': action});
    }
    if (failure.message.isNotEmpty) {
      return tr('{action}失败：{reason}', {'action': action, 'reason': failure.message});
    }
  }
  return tr('{action}失败，请检查网络后重试', {'action': action});
}

/// 提示互动失败；是登录的问题时直接给登录入口。
void showBiliActionError(BuildContext context, BiliClient client, String action, Object failure) {
  final needsLogin = failure is BiliException && (failure.needsLogin || failure.code == BiliException.noCsrf);
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(biliActionError(client, action, failure)),
        action: needsLogin ? SnackBarAction(label: tr('登录'), onPressed: () => showBiliLogin(context, client)) : null,
      ),
    );
}
