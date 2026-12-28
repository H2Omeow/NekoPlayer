import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as paths;

import '../cloud/cloud_thumb_cache.dart';
import '../cloud/cloud_transfers.dart';
import '../data/account_store.dart';
import '../data/audio_cache.dart';
import '../data/portable.dart';
import '../diagnostics/crash_log.dart';
import '../diagnostics/diagnostics_store.dart';
import '../domain/online_music.dart';
import '../download_controller.dart';
import '../i18n/tr.dart';
import '../player_controller.dart';
import '../site_controller.dart';
import '../update/update_controller.dart';
import '../video/bili_client.dart';
import '../video/bili_download.dart';
import '../wallpaper/wallpaper_cache.dart';
import 'storage_book.dart';
import 'storage_rules.dart';

/// 一类东西：有哪些、怎么删。
abstract class StorageShelf {
  StorageKind get kind;
  Future<List<StorageItem>> list();

  /// 有删不掉的也把别的删完，最后再抛出来。
  Future<void> remove(List<StorageItem> items);

  /// 自己有地方记「保留」的，记下来并返回 true；[list] 里要把它带出来。
  bool keep(StorageItem item, bool kept) => false;
}

/// 逐个删，删不掉的留到最后一起报。
Future<void> _each<T>(Iterable<T> items, Future<void> Function(T item) work) async {
  Object? failure;
  for (final item in items) {
    try {
      await work(item);
    } catch (error) {
      failure = error;
    }
  }
  if (failure != null) throw failure;
}

Future<FileStat?> _fileStat(String path) async {
  if (await FileSystemEntity.type(path, followLinks: false) != FileSystemEntityType.file) return null;
  final stat = await FileStat.stat(path);
  return stat.type == FileSystemEntityType.file ? stat : null;
}

/// 一个文件夹里的文件，[deep] 时连同里面的文件夹；[skip] 里的位置不算。看不了的跳过。
Future<List<File>> _filesIn(Directory directory, {Set<String> skip = const {}, bool deep = true}) async {
  final files = <File>[];
  try {
    await for (final entry in directory.list(followLinks: false)) {
      if (skip.contains(entry.path)) continue;
      if (entry is File) files.add(entry);
      if (deep && entry is Directory) files.addAll(await _filesIn(entry, skip: skip));
    }
  } on FileSystemException {
    // 没有这个文件夹，或者没权限看
  }
  return files;
}

Future<({int size, int modified})> _measure(Iterable<File> files) async {
  var size = 0, modified = 0;
  for (final file in files) {
    final stat = await FileStat.stat(file.path);
    if (stat.type == FileSystemEntityType.notFound) continue;
    size += stat.size;
    modified = max(modified, stat.modified.millisecondsSinceEpoch);
  }
  return (size: size, modified: modified);
}

class MusicShelf extends StorageShelf {
  MusicShelf({required this.cache, required this.player});
  final AudioCache cache;
  final PlayerController player;

  @override
  StorageKind get kind => StorageKind.music;

  bool _playing(CachedAudio entry) =>
      !player.sessionPending &&
      (player.current?.online?.key == entry.song.key ||
          playingCacheFile(player, cache) == entry.file);

  /// 现在放的正是哪个缓存文件。
  static String? playingCacheFile(PlayerController player, AudioCache cache) {
    final uri = player.sessionPending ? null : player.engine.currentAudio?.uri;
    if (uri == null || uri.scheme != 'file') return null;
    final path = uri.toFilePath();
    return paths.equals(paths.dirname(path), cache.directory.path) ? paths.basename(path) : null;
  }

  @override
  Future<List<StorageItem>> list() async => [
    for (final entry in List.of(cache.entries))
      StorageItem(
        kind: kind,
        id: entry.file,
        title: entry.song.title,
        detail: [entry.song.artist, describeAudioQuality(entry.quality)].where((part) => part.isNotEmpty).join(' · '),
        size: entry.size + ((await _fileStat(_lyrics(entry)))?.size ?? 0),
        used: entry.created,
        inUse: _playing(entry),
        image: entry.song.artwork,
        song: entry.song,
        source: entry,
      ),
  ];

  String _lyrics(CachedAudio entry) => paths.join(cache.directory.path, paths.setExtension(entry.file, '.lrc'));

  @override
  Future<void> remove(List<StorageItem> items) => cache.remove({
    // 列出来以后可能又开始放了
    for (final item in items)
      if (item.source case final CachedAudio entry when !_playing(entry)) entry.file,
  });
}

/// 壁纸库存在本机的，「保留」也记在它那边。
class WallpaperShelf extends StorageShelf {
  WallpaperShelf(this.cache);
  final WallpaperCache cache;

  @override
  StorageKind get kind => StorageKind.wallpaper;

  @override
  Future<List<StorageItem>> list() async => [
    for (final entry in await cache.list())
      StorageItem(
        kind: kind,
        id: entry.id,
        title: entry.name,
        size: entry.bytes,
        used: entry.usedAt.millisecondsSinceEpoch,
        kept: entry.kept,
        inUse: entry.inUse,
        onlyCopy: entry.onlyCopy,
        path: entry.still,
        source: entry,
      ),
  ];

  @override
  Future<void> remove(List<StorageItem> items) => _each(items, (item) async {
    if (cache[item.id]?.inUse != true) await cache.remove(item.id);
  });

  @override
  bool keep(StorageItem item, bool kept) {
    unawaited(cache.setKept(item.id, kept));
    return true;
  }
}

/// 下载的歌、B 站视频、云存储里存到本机的文件。
class DownloadShelf extends StorageShelf {
  DownloadShelf({required this.book, required this.player, this.videos, this.cloud});
  final StorageBook book;
  final PlayerController player;
  final BiliDownloads? videos;
  final CloudTransfers? cloud;

  @override
  StorageKind get kind => StorageKind.download;

  static String songId(DownloadTask task) => 'song:${task.id}';
  static String fileId(String path) => 'file:$path';

  bool _playing(String? path) {
    final current = player.current?.path;
    // Windows 上同一个文件可能写成两种斜杠或大小写
    return path != null && !player.sessionPending && current != null && (current == path || paths.equals(current, path));
  }

  /// 用别的软件打开过也算用过，所以看文件本身的时间。
  static int _used(FileStat stat) => max(stat.accessed.millisecondsSinceEpoch, stat.modified.millisecondsSinceEpoch);

  @override
  Future<List<StorageItem>> list() async {
    await cloud?.load();
    return [
      for (final task in player.downloads?.tasks ?? const <DownloadTask>[]) ?await _song(task),
      ...await _saved(),
      for (final task in cloud?.tasks ?? const <CloudTransfer>[])
        if (!task.upload && task.phase != TransferPhase.done)
          ?await _unfinished('cloud:${task.id}', task.name, [File(task.partialPath)], task, busy: task.active),
      for (final task in videos?.tasks ?? const <BiliDownloadTask>[])
        if (task.phase != BiliDownloadPhase.completed)
          ?await _unfinished(
            'video:${task.id}',
            task.title,
            [
              for (final file in await _filesIn(Directory(task.directory), deep: false))
                if (paths.basename(file.path).startsWith('.nekoplayer-${task.id}-')) file,
            ],
            task,
            busy: task.phase != BiliDownloadPhase.failed,
          ),
    ];
  }

  Future<StorageItem?> _song(DownloadTask task) async {
    if (task.phase != DownloadPhase.completed) {
      return _unfinished(
        songId(task),
        task.song.title,
        [File(task.partialPath)],
        task,
        busy: task.phase == DownloadPhase.downloading || task.phase == DownloadPhase.queued,
        image: task.song.artwork,
      );
    }
    final path = task.path;
    final stat = path == null ? null : await _fileStat(path);
    if (stat == null) return null;
    final lyrics = task.lyricsOwned ? await _fileStat(paths.setExtension(path!, '.lrc')) : null;
    return StorageItem(
      kind: kind,
      id: songId(task),
      title: task.song.title,
      detail: [task.song.artist, describeAudioQuality(task.quality)].where((part) => part.isNotEmpty).join(' · '),
      size: stat.size + (lyrics?.size ?? 0),
      used: _used(stat),
      inUse: _playing(path),
      image: task.song.artwork,
      path: path,
      song: task.song,
      source: task,
    );
  }

  Future<List<StorageItem>> _saved() async {
    final gone = <String>{};
    final items = <StorageItem>[];
    for (final file in book.saved) {
      final stat = await _fileStat(file.path);
      if (stat == null) {
        // 整个文件夹都不在，多半是移动硬盘没插上，先记着
        if (await Directory(paths.dirname(file.path)).exists()) gone.add(file.path);
        continue;
      }
      items.add(
        StorageItem(
          kind: kind,
          id: fileId(file.path),
          title: paths.basename(file.path),
          detail: paths.dirname(file.path),
          size: stat.size,
          used: max(file.at, _used(stat)),
          inUse: _playing(file.path),
          path: file.path,
          source: file,
        ),
      );
    }
    book.removeSaved(gone);
    return items;
  }

  Future<StorageItem?> _unfinished(
    String id,
    String title,
    List<File> files,
    Object source, {
    required bool busy,
    String? image,
  }) async {
    final (:size, :modified) = await _measure(files);
    if (size == 0) return null;
    return StorageItem(
      kind: kind,
      id: id,
      title: title,
      detail: busy ? '' : tr('没下完'),
      size: size,
      used: modified,
      inUse: busy,
      image: image,
      source: source,
    );
  }

  @override
  Future<void> remove(List<StorageItem> items) => _each(items, (item) async {
    if (_playing(item.path)) return;
    switch (item.source) {
      case final DownloadTask task:
        final downloads = player.downloads!;
        await downloads.remove(task, deleteFiles: true);
        if (downloads.tasks.contains(task)) throw FileSystemException('Not removed', task.path);
      case final SavedFile file:
        if (await _fileStat(file.path) != null) await File(file.path).delete();
        book.removeSaved({file.path});
        for (final task in cloud?.tasks ?? const <CloudTransfer>[]) {
          if (!task.upload && task.phase == TransferPhase.done && task.path == file.path) await cloud!.remove(task);
        }
      case final CloudTransfer task:
        await cloud!.remove(task);
      case final BiliDownloadTask task:
        await videos!.remove(task);
    }
  });
}

/// 软件自己攒下的：安装包、日志、网页缓存和半截文件。
class OtherShelf extends StorageShelf {
  OtherShelf({required this.cacheDirectory, this.logs, this.updates, this.cache, this.webCaches});
  final Future<Directory> Function() cacheDirectory;
  final CrashLog? logs;
  final UpdateController? updates;
  final AudioCache? cache;
  final List<Directory>? webCaches;

  @override
  StorageKind get kind => StorageKind.other;

  @override
  Future<List<StorageItem>> list() async {
    final root = (await cacheDirectory()).path;
    final wallpapers = Directory(paths.join(root, 'nekoplayer-wallpapers'));
    return [
      ?await _item('updates', tr('更新安装包'), tr('装好以后就没用了'), await _filesIn(Directory(paths.join(root, 'updates'))),
          inUse: updates?.task.busy ?? false),
      if (logs case final logs?)
        ?await _item('logs', tr('运行日志'), tr('反馈问题时用得到'), [
          for (final entry in DiagnosticsStore(logs.root).list()) entry.file,
        ]),
      ?await _item('web', tr('动态歌词的网页缓存'), tr('删了会自动重新生成'), [
        for (final directory in webCaches ?? _webCaches(root)) ...await _filesIn(directory),
      ]),
      ?await _item('thumbs', tr('云存储的缩略图'), tr('再看到时会重新加载'), await _filesIn(Directory(paths.join(root, CloudThumbCache.folder)))),
      ?await _item('leftovers', tr('没存完的临时文件'), '', [
        ...?await cache?.leftovers(),
        if (!(updates?.task.busy ?? false))
          for (final file in await _filesIn(wallpapers))
            if (file.path.endsWith('.part')) file,
      ]),
    ];
  }

  static List<Directory> _webCaches(String root) {
    if (!Platform.isWindows) return [Directory(paths.join(root, 'WebKitCache'))];
    final local = windowsLocalFolder();
    return [
      if (local != null)
        for (final name in ['Cache', 'Code Cache', 'GPUCache'])
          Directory(paths.join(local, 'WebView2', 'EBWebView', 'Default', name)),
    ];
  }

  Future<StorageItem?> _item(String id, String title, String detail, List<File> files, {bool inUse = false}) async {
    final (:size, :modified) = await _measure(files);
    if (size == 0) return null;
    return StorageItem(
      kind: kind,
      id: id,
      title: title,
      detail: detail,
      size: size,
      used: modified,
      inUse: inUse,
      source: files,
    );
  }

  @override
  Future<void> remove(List<StorageItem> items) => _each(items, (item) async {
    if (item.id == 'updates' && (updates?.task.busy ?? false)) return;
    await _each(item.source! as List<File>, (file) async {
      try {
        await file.delete();
      } on PathNotFoundException {
        // 已经没了
      }
    });
    if (item.id == 'logs') logs?.reset();
  });
}

/// 存在本机的登录。删掉就是退出登录。
class AccountShelf extends StorageShelf {
  AccountShelf({required this.accounts, required this.site, this.bili});
  final AccountStore accounts;
  final SiteController site;

  /// 测试里没有。
  final BiliSession? bili;

  @override
  StorageKind get kind => StorageKind.account;

  @override
  Future<List<StorageItem>> list() async {
    try {
      await bili?.ensureLoaded();
    } catch (_) {
      // 读不出来就当没登录
    }
    final user = site.user;
    return [
      if (accounts.siteToken.isNotEmpty)
        _item('site', tr('NekoPlayer 账号'), '${user?['nickname'] ?? user?['username'] ?? ''}', accounts.siteToken),
      if (accounts.neteaseLoggedIn)
        _item('netease', tr('网易云音乐'), accounts.neteaseNickname ?? '', jsonEncode(accounts.netease)),
      for (final (slot, title) in [(0, tr('酷狗音乐')), (1, tr('酷狗概念版'))])
        if (accounts.kugouLoggedIn(slot) || accounts.kugouTokenOnly(slot))
          _item('kugou$slot', title, accounts.kugouNicknames[slot] ?? '', jsonEncode(accounts.kugou(slot))),
      if (bili case final bili? when bili.account.isLogin)
        _item('bili', tr('哔哩哔哩'), bili.account.name, bili.cookieHeader),
    ];
  }

  StorageItem _item(String id, String title, String name, String content) =>
      StorageItem(kind: kind, id: id, title: title, detail: name, size: utf8.encode(content).length);

  @override
  Future<void> remove(List<StorageItem> items) => _each(items, (item) async {
    switch (item.id) {
      case 'site':
        await site.logout();
        if (accounts.siteToken.isNotEmpty) throw StateError('Still signed in');
      case 'netease':
        await accounts.update(netease: {'deviceId': accounts.neteaseDevice}, replace: true);
      case 'kugou0' || 'kugou1':
        final slot = item.id == 'kugou0' ? 0 : 1;
        await accounts.update(
          kugou: {
            for (final entry in accounts.kugou(slot).entries)
              if (entry.key.startsWith('KUGOU_API_') || entry.key == 'dfid') entry.key: entry.value,
          },
          platform: slot,
          replace: true,
          selectPlatform: false,
        );
      case 'bili':
        await bili!.logout();
    }
  });
}

/// 软件本体和它的数据：只看，不能在这里删。
class AppShelf extends StorageShelf {
  AppShelf({required this.dataDirectory, this.logs, Directory? program}) : program = program ?? _programDirectory();
  final Future<Directory> Function() dataDirectory;
  final CrashLog? logs;

  /// 程序所在的文件夹；认不出来时为 null，只算程序那一个文件。
  final Directory? program;

  static Directory? _programDirectory() {
    final folder = File(Platform.resolvedExecutable).parent;
    // 装在公用文件夹里时旁边全是别的软件，不能一起算
    return Directory(paths.join(folder.path, 'data', 'flutter_assets')).existsSync() ? folder : null;
  }

  @override
  StorageKind get kind => StorageKind.app;

  @override
  Future<List<StorageItem>> list() async {
    final program = await _measure(
      this.program == null ? [File(Platform.resolvedExecutable)] : await _filesIn(this.program!),
    );
    final folder = await dataDirectory();
    final extensions = Directory(paths.join(folder.path, 'extensions'));
    final data = await _measure(await _filesIn(folder, skip: {?logs?.root.path, extensions.path}));
    final added = await _measure(await _filesIn(extensions));
    return [
      StorageItem(kind: kind, id: 'program', title: tr('软件本体'), detail: tr('卸载软件才会删掉'), size: program.size),
      StorageItem(
        kind: kind,
        id: 'data',
        title: tr('收藏、歌单和设置'),
        detail: tr('都是你存的内容，这里不删'),
        size: data.size,
      ),
      if (added.size > 0)
        StorageItem(kind: kind, id: 'extensions', title: tr('扩展功能'), detail: tr('在设置的「扩展功能」里删除'), size: added.size),
    ];
  }

  @override
  Future<void> remove(List<StorageItem> items) async {}
}
