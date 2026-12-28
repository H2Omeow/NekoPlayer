import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as paths;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../desktop_integration.dart' show VideoRemote;
import '../diagnostics/crash_log.dart';
import '../domain/library.dart';
import '../player_controller.dart';
import '../ui/video/video_session.dart';
import '../video/video_settings.dart';
import 'play_recorder.dart';
import 'stats_data.dart';
import 'stats_report.dart';
import 'stats_store.dart';

/// 记录的来历，页面最下面如实说明。
typedef StatsOrigin = ({DateTime? since, int songsBefore, int videosBefore, bool recording});

/// 现在放的是什么。
typedef NowPlaying = ({StatItem? item, bool playing, double rate, Duration length, Duration position});

/// 听歌、看视频的记录：跟着播放器记，也给统计页算数。
class StatsCenter extends ChangeNotifier {
  StatsCenter(this.store, this._preferences);

  final StatsStore store;
  final SharedPreferencesAsync _preferences;

  static const _enabledKey = 'nekoplayer.flutter.stats.enabled';
  static const _songsKey = 'nekoplayer.flutter.stats.songs-before';
  static const _videosKey = 'nekoplayer.flutter.stats.videos-before';

  /// 只有一份；没启动（测试里）是 null，什么都不记。
  static StatsCenter? current;

  bool _enabled = true;
  bool get enabled => _enabled;
  final _following = <void Function()>{};

  static Future<StatsCenter> open(PlayerController player) async {
    final center = StatsCenter(
      StatsStore(Directory(paths.join((await getApplicationSupportDirectory()).path, 'stats'))),
      SharedPreferencesAsync(),
    );
    current = center;
    try {
      center._enabled = await center._preferences.getBool(_enabledKey) ?? true;
      if (await center._preferences.getInt(_songsKey) == null) await center._importOld(player.history.length);
    } catch (error, stack) {
      CrashLog.error('stats', 'start failed', error: error, stack: stack);
    }
    center.followMusic(player);
    return center;
  }

  Future<void> setEnabled(bool value) async {
    _enabled = value;
    for (final refresh in _following) {
      refresh();
    }
    notifyListeners();
    await _preferences.setBool(_enabledKey, value);
  }

  Future<StatsOrigin> origin() async => (
    since: await store.since(),
    songsBefore: await _preferences.getInt(_songsKey) ?? 0,
    videosBefore: await _preferences.getInt(_videosKey) ?? 0,
    recording: _enabled,
  );

  Future<void> clear() async {
    await store.clear();
    await _preferences.setInt(_songsKey, 0);
    await _preferences.setInt(_videosKey, 0);
  }

  /// 以前的看视频历史有最后观看的时间和位置，把看到的位置当作时长算进来；播放历史里的歌没有时间，只记有多少首。
  Future<void> _importOld(int songs) async {
    await store.begin();
    final seen = [
      for (final entry in (await VideoSettingsStore.open()).watchHistory)
        if (entry.updatedAt > 0 && entry.positionMs >= PlayRecorder.least.inMilliseconds) entry,
    ]..sort((a, b) => a.updatedAt.compareTo(b.updatedAt));
    // 先记下来再写：中途被关掉宁可少几条，也不要下次再加一遍
    await _preferences.setInt(_videosKey, seen.length);
    await _preferences.setInt(_songsKey, songs);
    for (final entry in seen) {
      await store.add(
        video(entry.bvid, entry.title, entry.upName, entry.cover),
        DateTime.fromMillisecondsSinceEpoch(entry.updatedAt - entry.positionMs),
        entry.positionMs ~/ 1000,
        1,
        entry.durationSec > 0 && entry.positionMs >= entry.durationSec * 900 ? 1 : 0,
      );
    }
  }

  // ==================== 记录 ====================

  static StatItem song(Track track, {StatKind kind = StatKind.music}) => StatItem(
    key: kind.prefix + track.path,
    name: track.title,
    artist: track.artist,
    album: track.online?.album ?? track.local?.album ?? '',
    cover: track.online?.artwork ?? '',
    source: track.online?.provider.name ?? 'local',
    track: track.toJson(),
  );

  static StatItem video(String bvid, String title, String up, String cover) =>
      StatItem(key: '${StatKind.video.prefix}$bvid', name: title, artist: up, cover: cover, source: 'bilibili');

  VoidCallback followMusic(PlayerController player) {
    Track? last;
    StatItem? item;
    return follow(player.engine, () {
      final engine = player.engine;
      final track = player.sessionPending ? null : player.current;
      if (!identical(track, last)) {
        last = track;
        item = track == null ? null : song(track);
      }
      return (
        item: item,
        playing: engine.playing && !engine.buffering && !engine.loading,
        rate: player.rate,
        length: engine.duration,
        position: engine.position,
      );
    });
  }

  VoidCallback followVideo(VideoSession session) {
    String? id;
    StatItem? item;
    return follow(Listenable.merge([session, session.positionTick]), () {
      final now = session.detail?.video;
      if (now?.bvid != id) {
        id = now?.bvid;
        item = now == null ? null : video(now.bvid, now.title, now.upName, now.cover);
      }
      return (
        item: item,
        playing: session.playing && !session.buffering && !session.loading,
        rate: session.settings.rate,
        length: session.duration,
        position: session.position,
      );
    });
  }

  /// MV 和本地视频。[track] 是本地视频。
  VoidCallback followRemote(VideoRemote remote, {Track? track}) {
    final item = track != null
        ? song(track, kind: StatKind.video)
        : StatItem(key: '${StatKind.video.prefix}mv:${remote.id}', name: remote.title, artist: remote.artist, source: 'mv');
    return follow(
      remote.progress,
      () => (item: item, playing: remote.playing, rate: remote.rate, length: remote.duration, position: remote.position),
    );
  }

  /// 跟着一个播放器记，直到叫返回的那个函数。
  VoidCallback follow(Listenable source, NowPlaying Function() read) {
    final watch = Stopwatch()..start();
    final recorder = PlayRecorder(save: _save, clock: () => watch.elapsed);
    Timer? timer;
    (String?, bool, double, Duration)? seen;
    var position = Duration.zero;

    void refresh() {
      final now = read();
      final item = _enabled ? now.item : null;
      // 单曲循环没有通知，看进度从末尾回到了开头
      final again = seen?.$1 == item?.key && position > const Duration(seconds: 5) && now.position < const Duration(seconds: 3) &&
          now.length > Duration.zero && position >= now.length - const Duration(seconds: 3);
      position = now.position;
      if (again) recorder.ended();
      final state = (item?.key, now.playing, now.rate, now.length);
      if (state == seen) return;
      seen = state;
      recorder.update(item, playing: now.playing, speed: now.rate, length: now.length);
      if (now.playing == (timer != null)) return;
      timer?.cancel();
      timer = now.playing ? Timer.periodic(PlayRecorder.tickEvery, (_) => recorder.tick()) : null;
    }

    void stop() {
      source.removeListener(refresh);
      _following.remove(refresh);
      timer?.cancel();
      recorder.update(null, playing: false);
      _stops.remove(stop);
    }

    source.addListener(refresh);
    _following.add(refresh);
    _stops.add(stop);
    refresh();
    return stop;
  }

  final _stops = <VoidCallback>{};

  /// 退出前把正在放的这一段也记下来。
  Future<void> finish() async {
    for (final stop in _stops.toList()) {
      stop();
    }
    await store.settled;
  }

  void _save(StatItem item, DateTime start, int seconds, int plays, int finished) {
    unawaited(
      store.add(item, start, seconds, plays, finished).catchError((Object error, StackTrace stack) {
        CrashLog.error('stats', 'save failed', error: error, stack: stack);
      }),
    );
  }

  // ==================== 统计 ====================

  /// 算一页；[first] 是最早有记录的那天。
  Future<({StatsReport report, int first})> report(StatKind kind, StatSpan span, int back, int today) => _report(store, kind, span, back, today);

  // 后台算的部分只能带着数字过去，所以单独放
  static Future<({StatsReport report, int first})> _report(StatsStore store, StatKind kind, StatSpan span, int back, int today) async {
    final first = await store.oldest() ?? today;
    final range = StatRange.of(span, back, today, first: first);
    final from = range.before(today)?.from ?? range.from;
    return (report: await store.read((data) => statsReport(data, kind, range, today), from: from, to: range.to), first: first);
  }

  @override
  void dispose() {
    for (final stop in _stops.toList()) {
      stop();
    }
    if (current == this) current = null;
    super.dispose();
  }
}
