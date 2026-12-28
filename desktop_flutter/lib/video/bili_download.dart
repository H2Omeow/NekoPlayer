import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as paths;
import 'package:shared_preferences/shared_preferences.dart';

import '../data/audio_downloader.dart';
import '../domain/online_music.dart';
import '../i18n/tr.dart';
import 'bili_client.dart';
import 'bili_playback.dart';
import 'bili_subtitles.dart';
import 'danmaku_ass.dart';
import 'mp4_merge.dart';
import 'subtitle_srt.dart';

/// 下载视频时要哪几样。
class BiliDownloadChoice {
  const BiliDownloadChoice({
    this.video = true,
    this.audio = true,
    this.subtitles = true,
    this.danmaku = false,
    this.merge = true,
  });

  final bool video;
  final bool audio;

  /// B 站给的字幕；视频没有字幕就跳过。
  final bool subtitles;
  final bool danmaku;

  /// 画面和声音合成一个文件；只要其中一样时没有意义。
  final bool merge;

  bool get empty => !video && !audio && !subtitles && !danmaku;
  bool get merging => video && audio && merge;

  BiliDownloadChoice copyWith({bool? video, bool? audio, bool? subtitles, bool? danmaku, bool? merge}) => BiliDownloadChoice(
    video: video ?? this.video,
    audio: audio ?? this.audio,
    subtitles: subtitles ?? this.subtitles,
    danmaku: danmaku ?? this.danmaku,
    merge: merge ?? this.merge,
  );

  static const _key = 'nekoplayer.flutter.video-download.v1';

  /// 用户记为默认的选择。
  static Future<BiliDownloadChoice> loadDefault() async {
    try {
      final saved = jsonDecode(await SharedPreferencesAsync().getString(_key) ?? '');
      if (saved is Map) {
        return BiliDownloadChoice(
          video: saved['video'] != false,
          audio: saved['audio'] != false,
          subtitles: saved['subtitles'] != false,
          danmaku: saved['danmaku'] == true,
          merge: saved['merge'] != false,
        );
      }
    } catch (_) {
      // 没存过或读不出来，用自带的默认
    }
    return const BiliDownloadChoice();
  }

  Future<void> saveAsDefault() => SharedPreferencesAsync().setString(
    _key,
    jsonEncode({'video': video, 'audio': audio, 'subtitles': subtitles, 'danmaku': danmaku, 'merge': merge}),
  );
}

enum BiliDownloadPhase { queued, downloading, merging, completed, failed }

class BiliDownloadTask {
  BiliDownloadTask({
    required this.id,
    required this.video,
    required this.cid,
    required this.title,
    required this.durationSec,
    required this.quality,
    required this.choice,
    required this.directory,
  });

  final String id;
  final BiliVideo video;
  final int cid;

  /// 多 P 视频带上分 P 名。
  final String title;
  final int durationSec;
  final int quality;
  final BiliDownloadChoice choice;
  final String directory;

  BiliDownloadPhase phase = BiliDownloadPhase.queued;

  /// 实际下到的清晰度，可能比想要的低。
  String qualityLabel = '';
  int received = 0;
  int? total;

  /// 失败的原因；视频下好了、只差字幕时也写在这里。
  String? error;

  /// 已经存好的文件。
  final files = <String>[];

  bool get active => phase == BiliDownloadPhase.downloading || phase == BiliDownloadPhase.merging;
}

/// 一次下载一个 B 站视频。失败或取消后重试会接着下，不从头来；记录只在这次打开软件期间保留。
class BiliDownloads extends ChangeNotifier {
  BiliDownloads(this.client, {AudioDownloader? downloader})
    : _downloader = downloader ?? AudioDownloader(limit: 32 * 1024 * 1024 * 1024);

  final BiliClient client;
  final AudioDownloader _downloader;
  final _tasks = <BiliDownloadTask>[];
  List<BiliDownloadTask> get tasks => List.unmodifiable(_tasks);
  DownloadCancellation? _cancellation;
  bool _running = false;
  bool _disposed = false;
  final _swept = <String>{};

  void add(BiliDownloadTask task) {
    _tasks.add(task);
    _notify();
    if (_swept.add(task.directory)) unawaited(_sweep(task.directory));
    unawaited(_drain());
  }

  /// 上次没下完就退出留下的临时文件：任务不记下来，接不上了，隔天就清掉。
  Future<void> _sweep(String directory) async {
    final stale = RegExp(r'^\.nekoplayer-\d+-[0-9a-f]+-(video|audio|merged)[^/\\]*\.part$');
    try {
      await for (final file in Directory(directory).list(followLinks: false)) {
        final name = paths.basename(file.path);
        if (file is! File || !stale.hasMatch(name)) continue;
        if (_tasks.any((task) => name.startsWith('.nekoplayer-${task.id}-'))) continue;
        if (DateTime.now().difference((await file.stat()).modified) > const Duration(days: 1)) await file.delete();
      }
    } on FileSystemException {
      // 清不掉不影响下载
    }
  }

  void retry(BiliDownloadTask task) {
    if (task.phase != BiliDownloadPhase.failed) return;
    task
      ..phase = BiliDownloadPhase.queued
      ..error = null;
    _notify();
    unawaited(_drain());
  }

  /// 取消或移除记录；已经存好的文件留着。
  Future<void> remove(BiliDownloadTask task) async {
    _tasks.remove(task);
    if (task.active) {
      _cancellation?.cancel();
    } else {
      await _cleanUp(task);
    }
    _notify();
  }

  Future<void> _drain() async {
    if (_running) return;
    _running = true;
    while (!_disposed) {
      final task = _tasks.where((task) => task.phase == BiliDownloadPhase.queued).firstOrNull;
      if (task == null) break;
      final cancellation = _cancellation = DownloadCancellation();
      task.phase = BiliDownloadPhase.downloading;
      _notify();
      try {
        await _run(task, cancellation);
        task.phase = BiliDownloadPhase.completed;
      } on DownloadCancelled {
        // 只有移除时才会取消
        task.phase = BiliDownloadPhase.failed;
      } catch (failure) {
        task.phase = BiliDownloadPhase.failed;
        task.error = switch (failure) {
          MusicSearchException(:final message) => message,
          BiliException(:final message) => message,
          Mp4Exception() => tr('画面和声音没能合并，可以关掉「合并成一个文件」再下载。'),
          FileSystemException() => tr('写不进文件，请检查磁盘空间和文件夹权限。'),
          _ => tr('下载失败，请检查网络后重试，会接着下。'),
        };
      }
      if (!_tasks.contains(task) || task.phase == BiliDownloadPhase.completed) await _cleanUp(task);
      _notify();
    }
    _cancellation = null;
    _running = false;
  }

  File _part(BiliDownloadTask task, String kind) => File(paths.join(task.directory, '.nekoplayer-${task.id}-$kind.part'));

  Future<void> _cleanUp(BiliDownloadTask task) async {
    try {
      await for (final file in Directory(task.directory).list(followLinks: false)) {
        if (file is File && paths.basename(file.path).startsWith('.nekoplayer-${task.id}-')) await file.delete();
      }
    } on FileSystemException {
      // 删不掉的临时文件不影响结果
    }
  }

  Future<void> _run(BiliDownloadTask task, DownloadCancellation cancellation) async {
    final choice = task.choice;
    task.files.clear();
    if (choice.video || choice.audio) {
      final source = await client.playUrl(task.video.bvid, task.cid, qn: task.quality);
      task.qualityLabel = source.label;
      final separate = source.dash && source.audioUrls.isNotEmpty;
      cancellation.check();
      if (!source.dash) {
        // 整个视频只有一个文件，声音已经在里面
        await _keep(task, await _fetch(task, 'video', source.videoUrls, cancellation), 'mp4');
      } else {
        final video = choice.video ? await _fetch(task, 'video-${source.quality}', source.videoUrls, cancellation) : null;
        final audio = choice.audio && separate ? await _fetch(task, 'audio', source.audioUrls, cancellation) : null;
        if (video == null && audio == null) throw MusicSearchException(tr('这个视频没有声音'));
        if (video != null && audio != null && choice.merge) {
          task.phase = BiliDownloadPhase.merging;
          _notify();
          final merged = _part(task, 'merged');
          await mergeMp4(video, audio, merged);
          cancellation.check();
          await _keep(task, merged, 'mp4');
          await video.delete();
          await audio.delete();
        } else {
          // 分开存时都叫同一个名字会分不清
          if (video != null) await _keep(task, video, 'mp4', suffix: choice.audio && audio != null ? tr('（无声）') : '');
          if (audio != null) await _keep(task, audio, 'm4a');
        }
      }
    }
    if (choice.danmaku) {
      final comments = await client.allDanmaku(task.cid, task.video.aid, task.durationSec);
      cancellation.check();
      final file = _part(task, 'merged');
      await file.writeAsString(danmakuToAss(comments, title: task.title));
      await _keep(task, file, 'ass');
    }
    if (choice.subtitles) await _subtitles(task, cancellation);
  }

  /// 没有字幕是常事，不算失败；没取到也不连累已经存好的视频，说一声就行。
  Future<void> _subtitles(BiliDownloadTask task, DownloadCancellation cancellation) async {
    final choice = task.choice;
    final only = !choice.video && !choice.audio && !choice.danmaku;
    final texts = <(String, String)>[];
    try {
      final tracks = await biliSubtitles(client, bvid: task.video.bvid, aid: task.video.aid, cid: task.cid);
      for (final track in subtitlesToSave(tracks)) {
        cancellation.check();
        texts.add((subtitleSuffix(track), subtitleSrt(await biliSubtitleCues(client, track))));
      }
    } on DownloadCancelled {
      rethrow;
    } catch (_) {
      if (only) rethrow;
      task.error = tr('字幕没有下载成功，可以播放时在字幕菜单里保存');
    }
    cancellation.check();
    if (only && texts.isEmpty) throw MusicSearchException(tr('这个视频没有字幕'));
    for (final (suffix, text) in texts) {
      final file = _part(task, 'merged');
      await file.writeAsString(text);
      await _keep(task, file, suffix);
    }
  }

  /// 下到临时文件；主地址不通时换备用地址。
  Future<File> _fetch(BiliDownloadTask task, String kind, List<String> urls, DownloadCancellation cancellation) async {
    final done = _part(task, kind);
    if (await done.exists()) return done;
    final partial = _part(task, '$kind.raw');
    Object? failure;
    for (final url in urls) {
      try {
        await _downloader.download(
          audio: ResolvedAudio(Uri.parse(url), '', headers: biliCdnHeaders),
          partial: partial,
          destination: done,
          cancellation: cancellation,
          progress: (received, total) {
            task
              ..received = received
              ..total = total;
            _notify();
          },
        );
        return done;
      } on DownloadCancelled {
        rethrow;
      } on FileSystemException {
        rethrow;
      } catch (error) {
        failure = error;
      }
    }
    throw failure ?? MusicSearchException(tr('下载地址无效。'));
  }

  /// 换成正式的文件名；重名时加编号，不覆盖已有的文件。
  Future<void> _keep(BiliDownloadTask task, File file, String extension, {String suffix = ''}) async {
    final name = videoFileName(task.title, task.video.bvid);
    for (var number = 1; ; number++) {
      final target = File(paths.join(task.directory, '$name$suffix${number == 1 ? '' : ' ($number)'}.$extension'));
      try {
        await target.create(exclusive: true);
      } on PathExistsException {
        continue;
      }
      await file.rename(target.path);
      task.files.add(target.path);
      return;
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _cancellation?.cancel();
    super.dispose();
  }
}

/// 「标题 [BV号]」，去掉文件名里不能用的字符，也不会长到存不下。
String videoFileName(String title, String bvid) {
  var name = title.replaceAll(RegExp(r'[\x00-\x1f<>:"/\\|?*]+'), '_').trim();
  // 大多数文件系统一个名字最多 255 字节，中文一个字占 3 个
  while (utf8.encode(name).length > 180) {
    name = String.fromCharCodes(name.runes.take(name.runes.length - 1));
  }
  name = name.replaceAll(RegExp(r'^\.+'), '').trim();
  return name.isEmpty ? bvid : '$name [$bvid]';
}
