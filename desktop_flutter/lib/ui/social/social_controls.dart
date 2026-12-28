import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../i18n/tr.dart';

/// 菜单里的一项。
typedef SocialAction = ({IconData icon, String label, VoidCallback run});

SocialAction copyAction(String text, void Function(String message)? say) => (
  icon: Icons.copy_outlined,
  label: tr('复制文字'),
  run: () {
    Clipboard.setData(ClipboardData(text: text));
    say?.call(tr('已复制'));
  },
);

List<PopupMenuEntry<VoidCallback>> _entries(BuildContext context, List<SocialAction> actions) => [
  for (final action in actions)
    PopupMenuItem(
      value: action.run,
      height: 42,
      child: Row(
        children: [
          Icon(action.icon, size: 18, color: Theme.of(context).colorScheme.onSurfaceVariant),
          const SizedBox(width: 12),
          Flexible(child: Text(action.label)),
        ],
      ),
    ),
];

/// 在鼠标的位置弹出菜单。
Future<void> showSocialMenu(BuildContext context, Offset at, List<SocialAction> actions) async {
  if (actions.isEmpty) return;
  // 小窗口里有自己的一层导航，菜单的位置要从它的左上角算起
  final overlay = Navigator.of(context).overlay!.context.findRenderObject()! as RenderBox;
  final run = await showMenu<VoidCallback>(
    context: context,
    position: RelativeRect.fromRect(overlay.globalToLocal(at) & const Size(1, 1), Offset.zero & overlay.size),
    items: _entries(context, actions),
  );
  run?.call();
}

/// 「更多」按钮，和右键是同一个菜单。
class SocialMoreButton extends StatelessWidget {
  const SocialMoreButton({super.key, required this.actions, this.size = 20});
  final List<SocialAction> actions;
  final double size;

  @override
  Widget build(BuildContext context) => PopupMenuButton<VoidCallback>(
    tooltip: tr('更多'),
    icon: Icon(Icons.more_horiz_rounded, size: size),
    padding: EdgeInsets.zero,
    onSelected: (run) => run(),
    itemBuilder: (context) => _entries(context, actions),
  );
}

/// 右键弹出菜单。
class SocialMenuRegion extends StatelessWidget {
  const SocialMenuRegion({super.key, required this.actions, required this.child});
  final List<SocialAction> actions;
  final Widget child;

  @override
  Widget build(BuildContext context) => actions.isEmpty
      ? child
      : GestureDetector(
          onSecondaryTapUp: (details) => showSocialMenu(context, details.globalPosition, actions),
          child: child,
        );
}

/// 输入框里按回车发送，Shift+回车换行。[enter] 为假时回车照常换行，要 Ctrl+回车才发送。
class SendOnEnter extends StatelessWidget {
  const SendOnEnter({
    super.key,
    required this.controller,
    required this.onSend,
    required this.child,
    this.enter = true,
  });
  final TextEditingController controller;
  final VoidCallback onSend;
  final bool enter;
  final Widget child;

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final key = event.logicalKey;
    if (event is KeyUpEvent || (key != LogicalKeyboardKey.enter && key != LogicalKeyboardKey.numpadEnter)) {
      return KeyEventResult.ignored;
    }
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isShiftPressed || (!enter && !keyboard.isControlPressed)) return KeyEventResult.ignored;
    // 输入法正在选字，这个回车是给它的
    if (controller.value.isComposingRangeValid && !controller.value.composing.isCollapsed) return KeyEventResult.ignored;
    // 按着不放只发一次
    if (event is KeyDownEvent) onSend();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) =>
      Focus(canRequestFocus: false, skipTraversal: true, onKeyEvent: _onKey, child: child);
}

/// 问一句再删。
Future<bool> confirmDelete(BuildContext context, String title) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(tr('此操作不能撤销。')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('取消'))),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('删除'))),
        ],
      ),
    ) ??
    false;
