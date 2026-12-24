import 'package:flutter/material.dart';

import '../../i18n/tr.dart';

/// 请用户输入一段文字；取消返回 null。
Future<String?> showTextEntryDialog(
  BuildContext context, {
  required String title,
  required String confirm,
  String? note,
  String? label,
  String? hint,
  bool secret = false,
  int? maxLength,
  int lines = 1,
}) => showDialog<String>(
  context: context,
  builder: (_) => _TextEntryDialog(
    title: title,
    confirm: confirm,
    note: note,
    label: label,
    hint: hint,
    secret: secret,
    maxLength: maxLength,
    lines: lines,
  ),
);

/// 输入框的控制器跟着窗口走：窗口收起的动画还没放完就收掉控制器会报错。
class _TextEntryDialog extends StatefulWidget {
  const _TextEntryDialog({
    required this.title,
    required this.confirm,
    required this.note,
    required this.label,
    required this.hint,
    required this.secret,
    required this.maxLength,
    required this.lines,
  });
  final String title;
  final String confirm;
  final String? note;
  final String? label;
  final String? hint;
  final bool secret;
  final int? maxLength;
  final int lines;

  @override
  State<_TextEntryDialog> createState() => _TextEntryDialogState();
}

class _TextEntryDialogState extends State<_TextEntryDialog> {
  final _input = TextEditingController();

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  void _submit() => Navigator.pop(context, _input.text);

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: SizedBox(
      width: 440,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.note case final note?) ...[Text(note), const SizedBox(height: 12)],
          TextField(
            controller: _input,
            autofocus: true,
            obscureText: widget.secret,
            autocorrect: !widget.secret,
            enableSuggestions: !widget.secret,
            maxLength: widget.maxLength,
            minLines: widget.lines,
            maxLines: widget.lines == 1 ? 1 : widget.lines * 2,
            onSubmitted: widget.lines == 1 ? (_) => _submit() : null,
            decoration: InputDecoration(labelText: widget.label, hintText: widget.hint),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('取消'))),
      FilledButton(onPressed: _submit, child: Text(widget.confirm)),
    ],
  );
}
