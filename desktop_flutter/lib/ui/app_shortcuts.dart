import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// 光标在输入框里：这时方向键、空格和字母是用来打字的，不是播放器的快捷键。
bool get typingText {
  final focused = FocusManager.instance.primaryFocus?.context;
  return focused != null &&
      (focused.widget is EditableText || focused.findAncestorWidgetOfExactType<EditableText>() != null);
}

/// 换歌和播放 / 暂停的快捷键：Ctrl+←、Ctrl+→、Ctrl+空格，正在打字时留给输入框。
///
/// [others] 是输入框用不到的组合键，打字时也有效。
class PlaybackShortcuts extends StatelessWidget {
  const PlaybackShortcuts({
    super.key,
    required this.onToggle,
    required this.onNext,
    required this.onPrevious,
    this.plainSpace = false,
    this.others = const {},
    required this.child,
  });

  final Future<void> Function() onToggle;
  final Future<void> Function() onNext;
  final Future<void> Function() onPrevious;

  /// 单按空格也算播放 / 暂停。
  final bool plainSpace;
  final Map<ShortcutActivator, VoidCallback> others;
  final Widget child;

  static const _toggle = SingleActivator(LogicalKeyboardKey.space, control: true, includeRepeats: false);
  static const _space = SingleActivator(LogicalKeyboardKey.space, includeRepeats: false);
  static const _next = SingleActivator(LogicalKeyboardKey.arrowRight, control: true, includeRepeats: false);
  static const _previous = SingleActivator(LogicalKeyboardKey.arrowLeft, control: true, includeRepeats: false);

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    final keyboard = HardwareKeyboard.instance;
    for (final MapEntry(key: activator, value: action) in others.entries) {
      if (!activator.accepts(event, keyboard)) continue;
      action();
      return KeyEventResult.handled;
    }
    if (typingText) return KeyEventResult.ignored;
    for (final (activator, action) in [
      (_toggle, onToggle),
      if (plainSpace) (_space, onToggle),
      (_next, onNext),
      (_previous, onPrevious),
    ]) {
      if (!activator.accepts(event, keyboard)) continue;
      unawaited(action());
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) =>
      Focus(canRequestFocus: false, skipTraversal: true, onKeyEvent: _onKey, child: child);
}
