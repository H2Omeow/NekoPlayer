import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../i18n/tr.dart';
import '../../social_controller.dart';
import '../neko_theme.dart';
import 'social_widgets.dart';

/// 社区的小窗口：主页、歌单、动态详情、通知都在里面一层层打开，可以返回。
class SocialWindow extends InheritedWidget {
  const SocialWindow({super.key, this.onChat, required super.child});

  /// 负责把聊天显示出来；已经在社区页面里时不用给。
  final void Function(String userId)? onChat;

  static SocialWindow? maybeOf(BuildContext context) => context.getInheritedWidgetOfExactType<SocialWindow>();

  /// 打开一页：已经在小窗口里就往里走一层，不在就开一个。
  static Future<void> open(BuildContext context, Widget page, {void Function(String userId)? onChat}) {
    if (maybeOf(context) != null) {
      return Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
    }
    final pages = GlobalKey<NavigatorState>();
    return showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: 480,
          height: math.min(720, MediaQuery.sizeOf(context).height - 96),
          child: SocialWindow(
            onChat: onChat,
            // 里层的页面会把 Esc 吃掉，外层的窗口收不到，所以自己接
            child: CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.escape): () async {
                  if (!(await pages.currentState?.maybePop() ?? false) && context.mounted) close(context);
                },
              },
              child: Navigator(
                key: pages,
                onGenerateRoute: (_) => MaterialPageRoute<void>(builder: (_) => page),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 关掉整个小窗口。
  static void close(BuildContext context) => Navigator.of(context, rootNavigator: true).pop();

  /// 退回上一层；已经是第一层就关掉窗口。
  static void back(BuildContext context) {
    final navigator = Navigator.of(context);
    navigator.canPop() ? navigator.pop() : close(context);
  }

  @override
  bool updateShouldNotify(SocialWindow oldWidget) => false;
}

/// 窗口里的一页：标题栏（能返回时有返回）和内容。
class SocialWindowPage extends StatelessWidget {
  const SocialWindowPage({super.key, required this.title, required this.child, this.actions = const []});
  final String title;
  final Widget child;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).dialogTheme.backgroundColor,
    child: Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(NekoSpace.sm),
          child: Row(
            children: [
              if (Navigator.of(context).canPop()) const BackButton() else const SizedBox(width: NekoSpace.sm),
              const SizedBox(width: NekoSpace.xs),
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              ...actions,
              CloseButton(onPressed: () => SocialWindow.close(context)),
            ],
          ),
        ),
        Expanded(child: child),
      ],
    ),
  );
}

/// 读一份数据来显示。没读出来时说原因、可以重试；重读时先留着旧的。
class SocialLoaded<T> extends StatefulWidget {
  const SocialLoaded({super.key, required this.load, required this.builder});
  final Future<T> Function() load;
  final Widget Function(BuildContext context, T value, VoidCallback reload) builder;

  @override
  State<SocialLoaded<T>> createState() => _SocialLoadedState<T>();
}

class _SocialLoadedState<T> extends State<SocialLoaded<T>> {
  T? value;
  String? error;
  int request = 0;

  @override
  void initState() {
    super.initState();
    unawaited(load());
  }

  Future<void> load() async {
    final current = ++request;
    T? next;
    String? failure;
    try {
      next = await widget.load();
    } catch (error) {
      failure = socialFailure(error);
    }
    if (!mounted || current != request) return;
    setState(() {
      value = next ?? value;
      error = failure;
    });
  }

  @override
  Widget build(BuildContext context) {
    final loaded = value;
    if (loaded != null) return widget.builder(context, loaded, () => unawaited(load()));
    if (error == null) return const Center(child: CircularProgressIndicator());
    return SocialNotice.failed(
      error!,
      onRetry: () {
        setState(() => error = null);
        unawaited(load());
      },
    );
  }
}

/// 列表的最后一行：露出来就接着读下一页，没读出来时点一下重试。
class SocialTail extends StatelessWidget {
  const SocialTail({super.key, required this.failed, required this.onLoad});
  final bool failed;
  final VoidCallback onLoad;

  @override
  Widget build(BuildContext context) {
    if (failed) {
      return Padding(
        padding: const EdgeInsets.all(NekoSpace.md),
        child: Center(
          child: TextButton(onPressed: onLoad, child: Text(tr('没读出来，点这里重试'))),
        ),
      );
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (context.mounted) onLoad();
    });
    return const Padding(
      padding: EdgeInsets.all(NekoSpace.lg),
      child: Center(child: CircularProgressIndicator()),
    );
  }
}
