import 'package:flutter/material.dart';

import '../../festival/fortune.dart';
import '../../i18n/tr.dart';
import '../neko_theme.dart';
import '../widgets/artwork.dart';

/// 今天抽到的歌签。
Future<void> showFortuneDialog(BuildContext context, Fortune fortune, {required VoidCallback onPlay}) =>
    showDialog<void>(
      context: context,
      builder: (context) {
        final colors = Theme.of(context).colorScheme;
        final text = Theme.of(context).textTheme;
        final track = fortune.track;
        return AlertDialog(
          title: Text(tr('今日歌签'), textAlign: TextAlign.center),
          scrollable: true,
          content: SizedBox(
            width: 320,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  fortune.level,
                  style: text.displaySmall?.copyWith(color: colors.primary, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: NekoSpace.sm),
                Text(fortune.words, textAlign: TextAlign.center, style: text.titleMedium),
                if (track != null) ...[
                  const SizedBox(height: NekoSpace.xl),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Artwork(size: 48, track: track),
                    title: Text(track.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text(track.artist, maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('关闭'))),
            if (track != null)
              FilledButton.icon(
                onPressed: () {
                  Navigator.pop(context);
                  onPlay();
                },
                icon: const Icon(Icons.play_arrow_rounded),
                label: Text(tr('播放')),
              ),
          ],
        );
      },
    );
