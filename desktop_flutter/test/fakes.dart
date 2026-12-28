import 'dart:async';
import 'dart:io';

import 'package:nekoplayer_desktop/data/library_store.dart';
import 'package:nekoplayer_desktop/domain/library.dart';
import 'package:nekoplayer_desktop/domain/online_music.dart';
import 'package:nekoplayer_desktop/playback/playback_engine.dart';
import 'package:nekoplayer_desktop/playback/queued_engine.dart';
import 'package:nekoplayer_desktop/storage/storage_rules.dart';
import 'package:nekoplayer_desktop/storage/storage_shelves.dart';

class MemoryStore implements LibraryStore {
  String? value;
  bool failWrite = false;
  int writes = 0;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String value) async {
    if (failWrite) throw StateError('disk full');
    writes++;
    this.value = value;
  }
}

/// 把东西放在内存里的架子，[stuck] 里的删不掉。
class MemoryShelf extends StorageShelf {
  MemoryShelf(this.kind, this.rows);
  @override
  final StorageKind kind;
  List<StorageItem> rows;
  final stuck = <String>{};
  int counted = 0;

  /// 不为 null 时「保留」由架子自己记，记在这里。
  Map<String, bool>? marks;

  @override
  Future<List<StorageItem>> list() async {
    counted++;
    final marks = this.marks;
    if (marks == null) return rows;
    return [
      for (final row in rows) row.marked(kept: marks[row.id] ?? false, uses: row.uses, used: row.used),
    ];
  }

  @override
  bool keep(StorageItem item, bool kept) {
    marks?[item.id] = kept;
    return marks != null;
  }

  @override
  Future<void> remove(List<StorageItem> items) async {
    final ids = {for (final item in items) item.id}.difference(stuck);
    rows = rows.where((row) => !ids.contains(row.id)).toList();
    if (stuck.isNotEmpty) throw const FileSystemException('busy');
  }
}

class FakeEngine extends PlaybackEngine {
  @override
  bool playing = false;
  @override
  bool buffering = false;
  @override
  Duration position = Duration.zero;
  @override
  Duration duration = const Duration(minutes: 3);
  @override
  Duration buffered = Duration.zero;
  @override
  int? bufferSpeed;
  @override
  int index = 0;
  @override
  String? currentPath;
  @override
  String? error;
  double volume = 75;
  double rate = 1;
  RepeatMode repeat = RepeatMode.sequential;
  bool failOpen = false;

  void emit() => notifyListeners();

  @override
  Future<void> open(List<Track> tracks, int index, {bool play = true, Duration start = Duration.zero, bool skip = false}) async {
    if (failOpen) throw StateError('audio output unavailable');
    position = start;
    this.index = index;
    currentPath = tracks[index].path;
    playing = play;
    notifyListeners();
  }

  @override
  Future<void> replaceQueue(List<Track> tracks, int index) async {
    if (currentPath != tracks[index].path) {
      throw StateError('current track changed');
    }
    this.index = index;
    notifyListeners();
  }

  @override
  Future<void> clearQueue() async {
    playing = false;
    index = 0;
    currentPath = null;
    position = Duration.zero;
    notifyListeners();
  }

  @override
  Future<void> toggle() async {
    playing = !playing;
    notifyListeners();
  }

  @override
  Future<void> pause() async {
    playing = false;
    notifyListeners();
  }

  @override
  Future<void> next() async {}
  @override
  Future<void> previous() async {}
  @override
  Future<void> seek(Duration position) async {
    this.position = position;
    notifyListeners();
  }

  @override
  Future<void> setVolume(double value) async {
    volume = value;
  }

  @override
  Future<void> setRate(double value) async {
    rate = value;
  }

  @override
  Future<void> setRepeatMode(RepeatMode mode) async {
    repeat = mode;
  }
}

class QueueSource implements OnlineAudioSource {
  final requests = <String>[];

  /// 下架了的歌，再试也没用。
  final gone = <String>{};
  bool offline = false;

  @override
  Future<ResolvedAudio> resolve(OnlineSong song, {String preferred = 'exhigh'}) async {
    requests.add(song.id);
    if (offline) throw const MusicSearchException('连不上');
    if (gone.contains(song.id)) throw const AudioUnavailableException('下架了');
    return ResolvedAudio(
      Uri.https('audio.example', '/${song.id}/${requests.length}'),
      preferred,
      headers: {'Referer': 'https://example.test/'},
    );
  }

  @override
  Future<String> lyrics(OnlineSong song) async => '';
}

/// 只记下打开了什么的内核。
class TestEngine extends QueuedEngine {
  TestEngine({super.source, super.random});

  final loads = <ResolvedAudio>[];
  final broken = <String>{};
  Completer<void>? slow;
  Object? reason;
  bool hasSong = false;
  bool running = false;
  Duration at = Duration.zero;

  String songOf(ResolvedAudio audio) => audio.uri.pathSegments.first;
  String get heard => running ? songOf(loads.last) : '';

  @override
  Future<void> load(ResolvedAudio audio, Opening opening) async {
    if (slow case final slow?) await opening.until(slow.future);
    hasSong = running = false;
    if (broken.contains(songOf(audio))) throw const MusicSearchException('坏了');
    loads.add(audio);
    hasSong = true;
    at = opening.start;
    running = opening.play;
  }

  @override
  Future<void> unload() async => hasSong = running = false;
  @override
  bool get loaded => hasSong;
  @override
  bool get corePlaying => running;
  @override
  bool get coreBuffering => false;
  @override
  Duration get corePosition => at;
  @override
  Duration get coreDuration => const Duration(minutes: 3);
  @override
  Duration get coreBuffered => at;
  @override
  String get troubleMessage => '不知道为什么';
  @override
  Future<Object?> whyStopped() async => reason;
  @override
  Future<void> setPlaying(bool play) async {
    running = play;
    notifyListeners();
  }

  @override
  Future<void> seekTo(Duration position) async => at = position;
  @override
  Future<void> setVolume(double value) async {}
  @override
  Future<void> setRate(double value) async {}

  /// 内核说放完了，还没轮到处理。
  void announceEnd() => ended();

  /// 这首自己停下来了，等换歌做完。
  Future<void> finish({Object? reason, Duration? at}) async {
    this.reason = reason;
    this.at = at ?? coreDuration;
    running = false;
    ended();
    await settled;
    this.reason = null;
  }
}

/// 编号从 0 开始的在线歌曲。
List<Track> songs(int count) => [
  for (var index = 0; index < count; index++)
    Track.fromOnline(
      OnlineSong(provider: MusicProvider.netease, id: '$index', title: '歌曲$index', artist: 'Neko'),
    ),
];
