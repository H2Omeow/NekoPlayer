import 'package:flutter/material.dart';

ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? _offer;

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
  final shown = _offer = messenger.showSnackBar(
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
  shown.closed.whenComplete(() {
    if (identical(_offer, shown)) _offer = null;
  }).ignore();
}

/// 换了页面就收起带按钮的提示：它说的是上一个页面的事。
class ActionToastObserver extends NavigatorObserver {
  void _dismiss(Route<dynamic>? route) {
    if (route is! PageRoute) return;
    final shown = _offer;
    _offer = null;
    // 换页时界面树可能正在重建
    if (shown != null) WidgetsBinding.instance.addPostFrameCallback((_) => shown.close());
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
