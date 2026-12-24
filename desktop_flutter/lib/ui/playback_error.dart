import 'package:flutter/material.dart';

import '../i18n/tr.dart';
import '../player_controller.dart';
import 'neko_theme.dart';
import 'widgets/settings_list.dart';

/// 播放出错的原因，点「知道了」或者又能放了就消失。没有错误时不占地方。
class PlaybackErrorNotice extends StatelessWidget {
  const PlaybackErrorNotice({super.key, required this.player});

  final PlayerController player;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: player,
    builder: (context, _) => switch (player.error) {
      null => const SizedBox.shrink(),
      final message => Padding(
        padding: const EdgeInsets.fromLTRB(NekoSpace.lg, NekoSpace.lg, NekoSpace.lg, 0),
        child: InlineNotice(
          message,
          error: true,
          action: TextButton(onPressed: player.dismissError, child: Text(tr('知道了'))),
        ),
      ),
    },
  );
}
