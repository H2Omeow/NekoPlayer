import 'dart:async';

import 'package:flutter/material.dart';

import '../data/site_client.dart';
import '../domain/online_music.dart';
import '../i18n/tr.dart';
import 'neko_theme.dart';

/// 领一个几分钟内有效的注册码；点「打开注册页」时把它作为结果返回。
class RegisterCodeDialog extends StatefulWidget {
  const RegisterCodeDialog({super.key, required this.client});

  final SiteClient client;

  @override
  State<RegisterCodeDialog> createState() => _RegisterCodeDialogState();
}

class _RegisterCodeDialogState extends State<RegisterCodeDialog> {
  String? code;
  String? error;
  DateTime? expiresAt;
  Timer? timer;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  Duration get remaining {
    final left = expiresAt?.difference(DateTime.now()) ?? Duration.zero;
    return left.isNegative ? Duration.zero : left;
  }

  Future<void> _load() async {
    timer?.cancel();
    setState(() {
      code = null;
      error = null;
    });
    try {
      final result = await widget.client.registerCode();
      if (!mounted) return;
      setState(() {
        code = result.code;
        expiresAt = DateTime.now().add(Duration(seconds: result.expiresIn));
      });
      timer = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (remaining == Duration.zero) timer.cancel();
        setState(() {});
      });
    } on MusicSearchException catch (failure) {
      if (mounted) setState(() => error = failure.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final code = this.code;
    final left = remaining;
    final expired = code != null && left == Duration.zero;
    final time = '${left.inMinutes}:${(left.inSeconds % 60).toString().padLeft(2, '0')}';
    return AlertDialog(
      title: Text(tr('注册 NekoPlayer 账号')),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (error != null)
              Text(error!, style: TextStyle(color: colors.error), textAlign: TextAlign.center)
            else if (code == null)
              const CircularProgressIndicator()
            else ...[
              SelectableText(code, style: text.headlineMedium?.copyWith(letterSpacing: 2)),
              const SizedBox(height: NekoSpace.sm),
              Text(
                expired ? tr('注册码已过期，请重新获取。') : tr('{time} 后失效，只能用一次', {'time': time}),
                style: text.bodySmall?.copyWith(color: expired ? colors.error : null),
              ),
              const SizedBox(height: NekoSpace.md),
              Text(
                tr('注册码会自动填进注册页，不用手动输入。'),
                style: text.bodyMedium,
                textAlign: TextAlign.center,
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('取消'))),
        if (error != null || expired)
          FilledButton(onPressed: () => unawaited(_load()), child: Text(tr('重新获取')))
        else
          FilledButton(
            onPressed: code == null ? null : () => Navigator.pop(context, code),
            child: Text(tr('打开注册页')),
          ),
      ],
    );
  }
}
