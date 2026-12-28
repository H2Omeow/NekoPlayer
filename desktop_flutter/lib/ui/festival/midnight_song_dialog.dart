import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as paths;

import '../../data/text_decoder.dart';
import '../../domain/library.dart';
import '../../domain/lyric_aligner.dart';
import '../../domain/lyric_source.dart';
import '../../domain/online_music.dart';
import '../../festival/festival_clock.dart';
import '../../festival/midnight_plan.dart';
import '../../festival/new_year.dart';
import '../../i18n/tr.dart';
import '../../player_controller.dart';
import '../../search_controller.dart' as online;
import '../neko_theme.dart';
import '../widgets/artwork.dart';
import '../widgets/horizontal_shelf.dart';

/// 如「刘德华《恭喜发财》」。
String midnightVideoName(MidnightVideo video) =>
    tr('{artist}《{title}》', {'artist': video.artist, 'title': video.title});

/// 「23:59:34 开始，零点正好唱到「恭喜」」；不知道是哪一句就不提。
String midnightStartLabel(DateTime start, String line) {
  String two(int value) => '$value'.padLeft(2, '0');
  final time = '${two(start.hour)}:${two(start.minute)}:${two(start.second)}';
  return line.isEmpty
      ? tr('{time} 开始，和零点正好对上', {'time': time})
      : tr('{time} 开始，零点正好唱到「{line}」', {'time': time, 'line': line});
}

/// 推荐的视频在零点唱的那一句。换成别的视频时服务器没说是哪句，就不提。
String midnightVideoLine(MidnightVideo video) => video.bvid == MidnightVideo.builtIn.bvid ? '恭喜' : '';

/// 踩点跨年：选一首歌，再选一句正好在零点唱到的歌词。没选就是 null。
Future<MidnightPlan?> showMidnightSongDialog(
  BuildContext context, {
  required FestivalClock clock,
  required PlayerController player,
}) => showDialog<MidnightPlan>(
  context: context,
  builder: (context) => Dialog(
    clipBehavior: Clip.antiAlias,
    child: SizedBox(width: 480, height: 640, child: _Picker(clock: clock, player: player)),
  ),
);

/// 一首歌的歌词，按用户调过的提前或延后算；取不到就是空的。
Future<List<LyricLine>> lyricsOf(PlayerController player, Track track) async {
  if (player.current?.path == track.path && player.lyrics.isNotEmpty) return player.lyrics;
  try {
    final song = track.online;
    final String content;
    if (song != null) {
      content = await player.onlineSource?.lyrics(song) ?? '';
    } else {
      final audio = await player.findFile(track);
      final file = File(paths.setExtension(audio ?? track.path, '.lrc'));
      content = await file.exists() ? await decodeText(await file.readAsBytes()) : '';
    }
    final lines = SongLyric.decode(content).lines;
    return shiftLyrics(lines, player.lyricFixes.offset(song?.key ?? track.path, lines));
  } catch (_) {
    return const [];
  }
}

class _Picker extends StatefulWidget {
  const _Picker({required this.clock, required this.player});
  final FestivalClock clock;
  final PlayerController player;

  @override
  State<_Picker> createState() => _PickerState();
}

class _PickerState extends State<_Picker> {
  final words = TextEditingController();
  late final online.SearchController? search = switch (widget.player.onlineSource) {
    final MusicCatalog catalog => online.SearchController(catalog),
    _ => null,
  };

  /// 空的是收藏，不然是歌单的编号。
  String playlist = '';
  Track? track;

  PlayerController get player => widget.player;

  @override
  void dispose() {
    words.dispose();
    search?.dispose();
    super.dispose();
  }

  /// 输入框里有字就在自己的歌里找，没有就按上面选的歌单列。不在这台电脑上的到零点放不出来，不列。
  List<Track> get songs {
    final wanted = words.text.trim().toLowerCase();
    if (wanted.isNotEmpty) {
      return [
        for (final track in player.tracks)
          if ('${track.title} ${track.artist}'.toLowerCase().contains(wanted) && !player.isMissing(track)) track,
      ];
    }
    final chosen = player.playlists.where((item) => item.id == playlist).firstOrNull;
    return [
      for (final track in chosen == null ? player.tracks : player.playlistTracks(chosen))
        if ((chosen != null || player.favorites.contains(track.path)) && !player.isMissing(track)) track,
    ];
  }

  void findOnline() {
    final wanted = words.text.trim();
    if (wanted.isNotEmpty) search?.search(wanted);
  }

  @override
  Widget build(BuildContext context) {
    if (track case final track?) {
      return _LinePage(
        clock: widget.clock,
        player: player,
        track: track,
        onBack: () => setState(() => this.track = null),
      );
    }
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Header(title: tr('踩点跨年'), onClose: () => Navigator.pop(context)),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: NekoSpace.xl),
          child: Text(tr('选一首歌，让它正好在零点唱到你挑的那一句。到时候让软件开着就行。'), style: text.bodySmall),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(NekoSpace.xl, NekoSpace.lg, NekoSpace.xl, NekoSpace.sm),
          child: TextField(
            controller: words,
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              hintText: tr('搜索歌名或歌手'),
              prefixIcon: const Icon(Icons.search_rounded),
            ),
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => findOnline(),
          ),
        ),
        Expanded(
          child: ListenableBuilder(
            listenable: Listenable.merge([player, search]),
            builder: (context, _) => list(context),
          ),
        ),
      ],
    );
  }

  Widget list(BuildContext context) {
    final searching = words.text.trim().isNotEmpty;
    final mine = songs;
    final search = this.search;
    final asked = searching && search != null && search.keyword == words.text.trim();
    final found = asked ? search.songs : const <OnlineSong>[];
    final top = <Widget>[
      if (!searching) ...[
        if (widget.clock.video case final video?)
          ListTile(
            contentPadding: _rows,
            leading: const Artwork(size: 40, icon: Icons.smart_display_rounded),
            title: Text(midnightVideoName(video), maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(tr('推荐的视频')),
            onTap: () => Navigator.pop(context, MidnightPlan(year: _year(widget.clock))),
          ),
        if (player.current case final track?) row(track, note: tr('正在放的这首')),
        if (player.playlists.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(NekoSpace.xl, NekoSpace.sm, NekoSpace.xl, NekoSpace.xs),
            child: HorizontalShelf(
              height: 40,
              spacing: NekoSpace.sm,
              itemCount: player.playlists.length + 1,
              itemBuilder: (context, index) {
                final item = index == 0 ? null : player.playlists[index - 1];
                return ChoiceChip(
                  label: Text(item?.name ?? tr('收藏')),
                  selected: playlist == (item?.id ?? ''),
                  onSelected: (_) => setState(() => playlist = item?.id ?? ''),
                );
              },
            ),
          )
        else
          _Section(tr('收藏')),
        if (mine.isEmpty) _Note(tr('这里还没有歌，可以在上面搜索。')),
      ],
    ];
    final bottom = <Widget>[
      if (searching && search != null) ...[
        _Section(tr('在线搜索')),
        if (!asked)
          ListTile(
            contentPadding: _rows,
            leading: const Icon(Icons.travel_explore_rounded),
            title: Text(tr('搜索「{words}」', {'words': words.text.trim()})),
            onTap: findOnline,
          )
        else if (search.loading)
          const Padding(
            padding: EdgeInsets.all(NekoSpace.xl),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (found.isEmpty)
          _Note(search.error ?? tr('没有找到，换个词试试。')),
        for (final song in found) row(Track.fromOnline(song)),
      ] else if (searching && mine.isEmpty)
        _Note(tr('没有找到，换个词试试。')),
    ];
    return ListView.builder(
      padding: const EdgeInsets.only(bottom: NekoSpace.lg),
      itemCount: top.length + mine.length + bottom.length,
      itemBuilder: (context, index) => index < top.length
          ? top[index]
          : index < top.length + mine.length
          ? row(mine[index - top.length])
          : bottom[index - top.length - mine.length],
    );
  }

  static const _rows = EdgeInsets.symmetric(horizontal: NekoSpace.xl);

  Widget row(Track track, {String? note}) => ListTile(
    contentPadding: _rows,
    leading: Artwork(size: 40, track: track),
    title: Text(track.title, maxLines: 1, overflow: TextOverflow.ellipsis),
    subtitle: Text(
      [?note, if (track.artist.isNotEmpty) track.artist].join(' · '),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    ),
    onTap: () => setState(() => this.track = track),
  );
}

int _year(FestivalClock clock) => NewYear.nearest(clock.local);

class _Header extends StatelessWidget {
  const _Header({required this.title, required this.onClose, this.onBack});
  final String title;
  final VoidCallback onClose;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(NekoSpace.sm),
    child: Row(
      children: [
        if (onBack != null) ...[
          BackButton(onPressed: onBack),
          const SizedBox(width: NekoSpace.xs),
        ] else
          const SizedBox(width: NekoSpace.lg),
        Expanded(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
        CloseButton(onPressed: onClose),
      ],
    ),
  );
}

class _Section extends StatelessWidget {
  const _Section(this.title);
  final String title;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(NekoSpace.xl, NekoSpace.md, NekoSpace.xl, NekoSpace.xs),
    child: Text(title, style: Theme.of(context).textTheme.titleSmall),
  );
}

class _Note extends StatelessWidget {
  const _Note(this.message);
  final String message;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: NekoSpace.xl, vertical: NekoSpace.md),
    child: Text(message, style: Theme.of(context).textTheme.bodySmall),
  );
}

/// 选零点那一刻放到哪一句；没有歌词就在进度条上选。
class _LinePage extends StatefulWidget {
  const _LinePage({required this.clock, required this.player, required this.track, required this.onBack});
  final FestivalClock clock;
  final PlayerController player;
  final Track track;
  final VoidCallback onBack;

  @override
  State<_LinePage> createState() => _LinePageState();
}

class _LinePageState extends State<_LinePage> {
  static const _row = 52.0;

  /// 不知道多长的歌，先按这么长给进度条。
  static const _guess = Duration(minutes: 5);

  List<LyricLine>? lines;
  int chosen = 0;
  late Duration at = length * .5;
  ScrollController? scroll;

  Duration get length {
    final known = widget.player.current?.path == widget.track.path ? widget.player.duration : Duration.zero;
    return known > Duration.zero ? known : _guess;
  }

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    scroll?.dispose();
    super.dispose();
  }

  Future<void> load() async {
    final all = await lyricsOf(widget.player, widget.track);
    if (!mounted) return;
    final row = MediaQuery.textScalerOf(context).scale(_row);
    setState(() {
      final sung = lines = [
        for (final line in all)
          if (line.text.trim().isNotEmpty) line,
      ];
      // 多半想踩在后半段的副歌上
      chosen = (sung.length * .6).floor();
      scroll = ScrollController(initialScrollOffset: (chosen - 3).clamp(0, sung.length) * row);
    });
  }

  String two(int value) => '$value'.padLeft(2, '0');
  String label(Duration time) => '${two(time.inMinutes)}:${two(time.inSeconds % 60)}';

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final colors = Theme.of(context).colorScheme;
    final lines = this.lines;
    final lyric = lines != null && lines.isNotEmpty;
    final line = lyric ? lines[chosen] : null;
    final point = line?.time ?? at;
    final plan = MidnightPlan(
      year: _year(widget.clock),
      track: widget.track,
      at: point,
      line: line?.text.trim() ?? '',
    );
    final start = DateTime.utc(plan.year).subtract(point * (1 / widget.player.rate));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Header(title: widget.track.title, onBack: widget.onBack, onClose: () => Navigator.pop(context)),
        Padding(
          padding: const EdgeInsets.fromLTRB(NekoSpace.xl, 0, NekoSpace.xl, NekoSpace.sm),
          child: Text(
            lines != null && !lyric ? tr('这首歌没有歌词，拖到想在零点听到的地方。') : tr('点一句，零点正好唱到它。'),
            style: text.bodySmall,
          ),
        ),
        Expanded(
          child: lines == null
              ? const Center(child: CircularProgressIndicator())
              : !lyric
              ? Padding(
                  padding: const EdgeInsets.symmetric(horizontal: NekoSpace.xl),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(label(at), style: text.displaySmall),
                      Slider(
                        value: at.inMilliseconds.clamp(0, length.inMilliseconds).toDouble(),
                        max: length.inMilliseconds.toDouble(),
                        onChanged: (value) => setState(() => at = Duration(milliseconds: value.round())),
                      ),
                    ],
                  ),
                )
              : ListView.builder(
                  controller: scroll,
                  itemExtent: MediaQuery.textScalerOf(context).scale(_row),
                  itemCount: lines.length,
                  itemBuilder: (context, index) => ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: NekoSpace.xl),
                    selected: index == chosen,
                    title: Text(lines[index].text.trim(), maxLines: 1, overflow: TextOverflow.ellipsis),
                    trailing: Text(
                      label(lines[index].time),
                      style: text.bodySmall?.copyWith(color: index == chosen ? colors.primary : null),
                    ),
                    onTap: () => setState(() => chosen = index),
                  ),
                ),
        ),
        const Divider(),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: NekoSpace.xl, vertical: NekoSpace.lg),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  lines == null ? '' : midnightStartLabel(start, plan.line),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: text.bodySmall,
                ),
              ),
              const SizedBox(width: NekoSpace.md),
              FilledButton(
                onPressed: lines == null ? null : () => Navigator.pop(context, plan),
                child: Text(tr('就这样')),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
