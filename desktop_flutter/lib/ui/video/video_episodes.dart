import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../i18n/tr.dart';
import '../../video/bili_client.dart';
import '../neko_theme.dart';
import 'video_session.dart';

/// 播放页右栏的「视频选集」和「合集」。两样都没有时 [available] 为 false，不占地方。
class VideoEpisodes extends StatelessWidget {
  const VideoEpisodes({super.key, required this.session});

  final VideoSession session;

  static bool available(VideoSession session) =>
      !session.interactive && (session.parts.length > 1 || (session.season?.episodes.length ?? 0) > 1);

  @override
  Widget build(BuildContext context) {
    final season = session.season;
    final parts = session.parts;
    final showSeason = season != null && season.episodes.length > 1;
    final autoplay = _AutoplaySwitch(session: session);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (parts.length > 1)
          _EpisodePanel(
            key: ValueKey('parts-${session.video?.bvid}'),
            title: tr('视频选集'),
            index: session.partIndex,
            trailing: autoplay,
            items: [
              for (final part in parts)
                _EpisodeItem(
                  leading: 'P${part.page}',
                  title: part.title.isEmpty ? 'P${part.page}' : part.title,
                  detail: part.durationSec > 0 ? formatDuration(part.durationSec) : '',
                ),
            ],
            onTap: (index) {
              if (index != session.partIndex) unawaited(session.playPart(parts[index]));
            },
          ),
        if (parts.length > 1 && showSeason) const SizedBox(height: NekoSpace.lg),
        if (showSeason)
          _EpisodePanel(
            key: ValueKey('season-${season.id}'),
            title: tr('合集 · {title}', {'title': season.title}),
            index: season.indexOf(session.video?.bvid ?? ''),
            trailing: parts.length > 1 ? null : autoplay,
            items: [
              for (final (index, episode) in season.episodes.indexed)
                _EpisodeItem(
                  section:
                      episode.section.isNotEmpty &&
                          (index == 0 || season.episodes[index - 1].section != episode.section)
                      ? episode.section
                      : null,
                  title: episode.title,
                  detail: episode.durationSec > 0 ? formatDuration(episode.durationSec) : '',
                ),
            ],
            onTap: (index) {
              if (index != season.indexOf(session.video?.bvid ?? '')) {
                unawaited(session.openEpisode(season.episodes[index]));
              }
            },
          ),
      ],
    );
  }
}

class _AutoplaySwitch extends StatelessWidget {
  const _AutoplaySwitch({required this.session});

  final VideoSession session;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return MergeSemantics(
      child: InkWell(
        borderRadius: BorderRadius.circular(NekoRadius.control),
        onTap: () => session.setAutoplayNext(!session.settings.autoplayNext),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(width: NekoSpace.xs),
            Text(tr('自动连播'), style: Theme.of(context).textTheme.labelMedium?.copyWith(color: colors.onSurfaceVariant)),
            SizedBox(
              height: 28,
              width: 44,
              child: FittedBox(
                child: Switch(value: session.settings.autoplayNext, onChanged: session.setAutoplayNext),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EpisodeItem {
  const _EpisodeItem({required this.title, required this.detail, this.leading, this.section});

  final String? leading;
  final String title;
  final String detail;

  /// 合集分了小节时，每节第一个视频上面的节名。
  final String? section;
}

class _EpisodePanel extends StatefulWidget {
  const _EpisodePanel({
    super.key,
    required this.title,
    required this.index,
    required this.items,
    required this.onTap,
    this.trailing,
  });

  final String title;
  final int index;
  final List<_EpisodeItem> items;
  final ValueChanged<int> onTap;
  final Widget? trailing;

  @override
  State<_EpisodePanel> createState() => _EpisodePanelState();
}

class _EpisodePanelState extends State<_EpisodePanel> {
  static const _rowHeight = 38.0;
  static const _sectionHeight = 30.0;
  late final controller = ScrollController(initialScrollOffset: _offsetOf(widget.index));

  double _heightOf(_EpisodeItem item) => _rowHeight + (item.section == null ? 0 : _sectionHeight);

  /// 让当前这一集露在列表中间偏上的位置。
  double _offsetOf(int index) {
    var offset = -_rowHeight * 2;
    for (var at = 0; at < index && at < widget.items.length; at++) {
      offset += _heightOf(widget.items[at]);
    }
    return math.max(0, offset);
  }

  @override
  void didUpdateWidget(_EpisodePanel old) {
    super.didUpdateWidget(old);
    if (old.index == widget.index) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !controller.hasClients) return;
      unawaited(
        controller.animateTo(
          math.min(_offsetOf(widget.index), controller.position.maxScrollExtent),
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        ),
      );
    });
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final total = widget.items.fold<double>(0, (sum, item) => sum + _heightOf(item));
    return Container(
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(NekoRadius.control),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(NekoSpace.md, NekoSpace.sm, NekoSpace.sm, NekoSpace.sm),
            child: Row(
              children: [
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          widget.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                        ),
                      ),
                      const SizedBox(width: NekoSpace.sm),
                      Text(
                        '${math.max(0, widget.index) + 1}/${widget.items.length}',
                        style: theme.textTheme.labelMedium?.copyWith(color: colors.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                ?widget.trailing,
              ],
            ),
          ),
          SizedBox(
            height: math.min(total + NekoSpace.sm, 320),
            child: Material(
              type: MaterialType.transparency,
              child: ListView.builder(
                controller: controller,
                primary: false,
                padding: const EdgeInsets.fromLTRB(NekoSpace.xs, 0, NekoSpace.xs, NekoSpace.sm),
                itemCount: widget.items.length,
                itemBuilder: (context, index) => _buildRow(context, index),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRow(BuildContext context, int index) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final item = widget.items[index];
    final selected = index == widget.index;
    final color = selected ? colors.primary : colors.onSurface;
    final small = theme.textTheme.labelMedium?.copyWith(
      color: selected ? colors.primary : colors.onSurfaceVariant,
      fontWeight: FontWeight.w400,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (item.section != null)
          Container(
            height: _sectionHeight,
            alignment: Alignment.bottomLeft,
            padding: const EdgeInsets.fromLTRB(NekoSpace.sm, 0, NekoSpace.sm, 6),
            child: Text(item.section!, maxLines: 1, overflow: TextOverflow.ellipsis, style: small),
          ),
        Semantics(
          selected: selected,
          button: true,
          child: SizedBox(
            height: _rowHeight,
            child: Material(
              color: selected ? colors.primary.withValues(alpha: 0.12) : Colors.transparent,
              borderRadius: BorderRadius.circular(6),
              child: InkWell(
                borderRadius: BorderRadius.circular(6),
                onTap: () => widget.onTap(index),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: NekoSpace.sm),
                  child: Row(
                    children: [
                      if (selected) ...[
                        Icon(Icons.graphic_eq, size: 15, color: colors.primary),
                        const SizedBox(width: 6),
                      ],
                      if (item.leading != null) ...[
                        Text(item.leading!, style: small),
                        const SizedBox(width: NekoSpace.sm),
                      ],
                      Expanded(
                        child: Text(
                          item.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontSize: 13.5,
                            color: color,
                            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                          ),
                        ),
                      ),
                      const SizedBox(width: NekoSpace.sm),
                      Text(item.detail, style: small),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
