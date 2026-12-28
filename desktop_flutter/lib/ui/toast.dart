import 'package:flutter/material.dart';

typedef _Offer = ({
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason> bar,
  ScaffoldMessengerState messenger,
});

/// 正在显示的带按钮的提示。
_Offer? _offer;

/// 带按钮的底部提示，几秒后自动收起（Flutter 默认让带按钮的一直留着）。
///
/// [onPressed] 拿到的是整个窗口的导航：等用户点的时候，弹出提示的那个页面可能已经关了，
/// 用那个页面的 context 会什么反应也没有。
void showActionToast(
  BuildContext context,
  String message, {
  required String label,
  required void Function(BuildContext context) onPressed,
}) {
  final navigator = Navigator.of(context, rootNavigator: true);
  final messenger = ScaffoldMessenger.of(context)
    ..clearSnackBars()
    ..removeCurrentSnackBar();
  final shown = messenger.showSnackBar(
    SnackBar(
      content: Text(message),
      persist: false,
      duration: const Duration(seconds: 6),
      action: SnackBarAction(
        label: label,
        onPressed: () {
          if (navigator.mounted) onPressed(navigator.context);
        },
      ),
    ),
  );
  _offer = (bar: shown, messenger: messenger);
  shown.closed.whenComplete(() {
    if (identical(_offer?.bar, shown)) _offer = null;
  }).ignore();
}

/// 换了页面就收起带按钮的提示：它说的是上一个页面的事。
class ActionToastObserver extends NavigatorObserver {
  void _dismiss(Route<dynamic>? route) {
    if (route is! PageRoute) return;
    final offer = _offer;
    if (offer == null) return;
    // 换页时界面树可能正在重建，画完这一帧再收。那时它可能已经被新提示顶掉，或者整个界面都没了
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!identical(_offer?.bar, offer.bar)) return;
      _offer = null;
      if (offer.messenger.mounted) offer.bar.close();
    });
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => _dismiss(route);
  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => _dismiss(route);
  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) => _dismiss(route);
  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) => _dismiss(newRoute);
}
