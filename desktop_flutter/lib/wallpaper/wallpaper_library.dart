import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as paths;
import 'package:shared_preferences/shared_preferences.dart';

import '../cloud/cloud_files_client.dart';
import '../cloud/cloud_public.dart';
import '../cloud/cloud_transfers.dart';
import '../data/account_store.dart';
import '../data/library_store.dart';
import '../data/site_client.dart';
import '../domain/online_music.dart';
import '../i18n/tr.dart';
import 'wallpaper.dart';
import 'wallpaper_cache.dart';
import 'wallpaper_fetch.dart';
import 'wallpaper_probe.dart';

/// 什么时候自动换一张。
enum WallpaperChange { off, open, daily }

/// 视频壁纸的设置。
class WallpaperVideoOptions {
  const WallpaperVideoOptions({this.play = true, this.fps = 24, this.height = 720});

  static const fpsChoices = [15, 24, 30];
  static const heightChoices = [540, 720, 1080];

  /// 关掉时只显示一帧静止的画面。
  final bool play;
  final int fps;
  final int height;

  WallpaperVideoOptions copyWith({bool? play, int? fps, int? height}) =>
      WallpaperVideoOptions(play: play ?? this.play, fps: fps ?? this.fps, height: height ?? this.height);

  @override
  bool operator ==(Object other) =>
      other is WallpaperVideoOptions && other.play == play && other.fps == fps && other.height == height;
  @override
  int get hashCode => Object.hash(play, fps, height);
}

/// 壁纸库：本站的、自己的、随机换、横竖各一张。文件都交给 [cache]。
class WallpaperLibrary extends ChangeNotifier {
  WallpaperLibrary({
    WallpaperCache? cache,
    LibraryStore? store,
    SiteClient? site,
    WallpaperFetch? fetch,
    Future<void> Function(String url, File target)? fetchThumb,
    WallpaperProbe? probe,
    Random? random,
    DateTime Function()? now,
    required this.enabled,
    required this.onShow,
  }) : cache = cache ?? WallpaperCache(),
       _store = store ?? const _PreferencesStore(),
       _site = site ?? SiteClient(),
       _probe = probe ?? probeWallpaper,
       _fetchThumb = fetchThumb ?? fetchSiteFile,
       _random = random ?? Random(),
       _now = now ?? DateTime.now {
    _fetch = fetch ?? wallpaperFetcher(() => _cloud);
    this.cache.addListener(_cacheChanged);
  }

  static const rangeAll = 'all';
  static const rangeMine = 'mine';

  /// 同一个范围在本机攒够这么多张，就轮着用，每天最多再下一张新的。
  static const enough = 8;

  final WallpaperCache cache;
  final LibraryStore _store;
  final SiteClient _site;
  final WallpaperProbe _probe;
  final Random _random;
  final DateTime Function() _now;
  late final WallpaperFetch _fetch;
  final Future<void> Function(String url, File target) _fetchThumb;

  /// 壁纸背景开着没有。
  final bool Function() enabled;

  /// 要显示的图换了；[video] 是要放的视频，没有就是 null。[still] 是 null 时是纯色。
  /// [on] 有值时，壁纸背景要跟着打开或关上。
  final void Function(String? still, String? video, {bool? on}) onShow;

  /// 我的壁纸库，新加的在前。
  List<Wallpaper> mine = const [];
  WallpaperCatalog catalog = WallpaperCatalog.empty;

  /// [rangeAll]、[rangeMine]，或者 `c` 加分类编号。
  String range = rangeAll;
  WallpaperChange change = WallpaperChange.off;
  WallpaperVideoOptions video = const WallpaperVideoOptions();
  WallpaperSide side = WallpaperSide.wide;

  final _current = <WallpaperSide, String>{};
  final _changedAt = <WallpaperSide, DateTime>{};

  /// 上次是随机换的。另一个方向还没有图时，只有这样才自动去取一张。
  bool _lucky = false;

  /// 今天在哪些范围里下过新图。
  String _day = '';
  final _fetched = <String>{};

  /// 这次打开以后已经自动换过的方向。
  final _refreshed = <WallpaperSide>{};

  /// 记着在用、文件却被系统清掉了的，要再下一次。
  final _lost = <WallpaperSide, String>{};

  bool ready = false;
  bool catalogLoading = false;
  String? catalogError;

  /// 正在下载的那一张和进度，进度不知道时是 null。
  Wallpaper? loading;
  double? progress;
  bool get busy => _busy;
  bool _busy = false;
  String? error;
  int _turn = 0;
  bool _disposed = false;
  Future<void> _writes = Future.value();
  Future<void>? _starting;

  /// 这个方向现在用的；没有时返回 null。
  Wallpaper? current(WallpaperSide side) => cache[_current[side] ?? '']?.wallpaper;

  /// 真正显示的：这个方向没有就用另一个方向的。
  Wallpaper? get showing => current(side) ?? current(side == WallpaperSide.wide ? WallpaperSide.tall : WallpaperSide.wide);

  bool inMine(String id) => mine.any((item) => item.id == id);

  // ---------- 读写 ----------

  /// [previous] 是以前版本设置里记着的那张图。
  Future<void> start({String? previous}) => _starting ??= _start(previous);

  Future<void> _start(String? previous) async {
    try {
      await cache.load();
      final raw = await _store.read();
      if (raw != null) {
        _restore(jsonDecode(raw) as Map<String, dynamic>);
      } else if (previous != null) {
        await _adoptPrevious(File(previous));
      }
      _lost.addAll(_current);
      _lost.removeWhere((_, id) => cache.has(id));
      _current.removeWhere((side, _) => _lost.containsKey(side));
      ready = true;
      _apply();
    } on Object {
      // 目录用不了、记录坏了、以前的图读不了：还按设置里的那张显示，重新选就好
      ready = true;
    }
    if (_disposed) return;
    notifyListeners();
    _schedule();
    // 不能等它：它会反过来等这里
    unawaited(_auto());
  }

  /// 每天换一张时，软件一直开着也要换。
  Timer? _daily;
  void _schedule() {
    if (change != WallpaperChange.daily) {
      _daily?.cancel();
      _daily = null;
    } else {
      _daily ??= Timer.periodic(const Duration(hours: 1), (_) => unawaited(_auto()));
    }
  }

  void _restore(Map<String, dynamic> body) {
    mine = [
      for (final row in (body['mine'] as List? ?? const []))
        ?Wallpaper.parse(row),
    ];
    range = body['range'] as String? ?? rangeAll;
    change = WallpaperChange.values.asNameMap()[body['change']] ?? WallpaperChange.off;
    if (body['video'] case final Map<String, dynamic> saved) {
      video = WallpaperVideoOptions(
        play: saved['play'] != false,
        fps: WallpaperVideoOptions.fpsChoices.contains(saved['fps']) ? saved['fps'] as int : 24,
        height: WallpaperVideoOptions.heightChoices.contains(saved['height']) ? saved['height'] as int : 720,
      );
    }
    for (final side in WallpaperSide.values) {
      if (body['current'] case final Map<String, dynamic> saved when saved[side.name] is String) {
        _current[side] = saved[side.name] as String;
      }
      if (body['changedAt'] case final Map<String, dynamic> saved when saved[side.name] is int) {
        _changedAt[side] = DateTime.fromMillisecondsSinceEpoch(saved[side.name] as int);
      }
    }
    _lucky = body['lucky'] == true;
    _day = body['day'] as String? ?? '';
    _fetched.addAll((body['fetched'] as List? ?? const []).whereType<String>());
    if (body['catalog'] case final Map<String, dynamic> saved) catalog = WallpaperCatalog.parse(saved);
  }

  void _save() {
    if (!ready || _disposed) return;
    final text = jsonEncode({
      'mine': [for (final item in mine) item.toJson()],
      'range': range,
      'change': change.name,
      'video': {'play': video.play, 'fps': video.fps, 'height': video.height},
      'current': {for (final entry in _current.entries) entry.key.name: entry.value},
      'changedAt': {for (final entry in _changedAt.entries) entry.key.name: entry.value.millisecondsSinceEpoch},
      'lucky': _lucky,
      'day': _day,
      'fetched': _fetched.toList(),
      if (catalog.items.isNotEmpty) 'catalog': catalog.toJson(),
    });
    _writes = _writes.then((_) => _store.write(text)).catchError((Object _) {});
  }

  void _update() {
    if (_disposed) return;
    _save();
    notifyListeners();
  }

  /// 以前随机到的图认回本站那一张；自己选的图收进壁纸库。
  Future<void> _adoptPrevious(File file) async {
    if (!await file.exists() || await file.length() > maxWallpaperImage) return;
    final random = RegExp(r'^wallpaper-\d+-\d+\.image$').hasMatch(paths.basename(file.path));
    final id = 'site-${sha256.convert(await file.readAsBytes()).toString().substring(0, 16)}';
    final Wallpaper item;
    if (random) {
      final facts = await _probe(file.path, WallpaperKind.image);
      item = (await cache.put(
        Wallpaper(id: id, source: WallpaperSource.site, width: facts.width, height: facts.height),
        file,
      )).wallpaper;
      _lucky = true;
    } else {
      item = await _import(file.path);
    }
    _current[WallpaperSide.wide] = item.id;
  }

  // ---------- 显示 ----------

  void _apply({bool? on}) {
    if (!ready || _disposed) return;
    cache.use(_current.values.toSet());
    final shown = cache[showing?.id ?? ''];
    onShow(shown?.still, shown != null && shown.wallpaper.video ? shown.path : null, on: on);
  }

  /// 用户开关了壁纸背景。关上时不再下载。
  void toggled(bool on) => on ? unawaited(_auto()) : _cancel();

  void _cancel() {
    _turn++;
    if (!_busy) return;
    _busy = false;
    loading = null;
    progress = null;
    if (!_disposed) notifyListeners();
  }

  /// 窗口变了形状。接近正方形时不来回换。
  void reshape(double width, double height) {
    if (width <= 0 || height <= 0) return;
    final ratio = width / height;
    final next = ratio >= 1.1
        ? WallpaperSide.wide
        : ratio <= .9
        ? WallpaperSide.tall
        : side;
    if (next == side) return;
    side = next;
    _apply();
    if (!_disposed) notifyListeners();
    unawaited(_auto());
  }

  /// 该自动换的时候换：每次打开、每天，或者这个方向还没有图。
  Future<void> _auto() async {
    if (!ready || !enabled() || _busy) return;
    final due = switch (change) {
      WallpaperChange.off => _lucky && current(side) == null && _current.isNotEmpty,
      WallpaperChange.open => !_refreshed.contains(side),
      WallpaperChange.daily => _dayOf(_changedAt[side]) != _dayOf(_now()),
    };
    if (due) {
      _refreshed.add(side);
      await next(quiet: true);
      return;
    }
    final id = _lost.remove(side);
    if (id == null) return;
    final lost = [...mine, ...catalog.items].where((item) => item.id == id).firstOrNull;
    if (lost == null) return;
    final wanted = side;
    await _work(quiet: true, () async => _put(await _obtain(lost), {wanted}));
  }

  static String _dayOf(DateTime? time) => time == null ? '' : '${time.year}-${time.month}-${time.day}';

  void _cacheChanged() {
    if (!ready || _disposed) return;
    // 文件被清掉了：只在本机的从库里去掉，云端的下次再下
    mine = [
      for (final item in mine)
        if (item.source != WallpaperSource.local || cache.has(item.id))
          item
        else if (item.inCloud)
          item.copyWith(source: WallpaperSource.cloud),
    ];
    final before = _current.length;
    _current.removeWhere((_, id) => !cache.has(id));
    if (_current.length != before) {
      _apply();
    }
    _update();
  }

  // ---------- 换一张 ----------

  /// 一个范围里、某个方向的全部壁纸。
  List<Wallpaper> candidates([WallpaperSide? wanted, String? within]) {
    final area = within ?? range;
    final all = area == rangeMine
        ? mine
        : area == rangeAll
        ? catalog.items
        : catalog.items.where((item) => 'c${item.category}' == area);
    return all.where((item) => item.side == (wanted ?? side)).toList();
  }

  /// 在选好的范围里换一张。先用本机有的，省流量和额度。
  Future<void> next({bool quiet = false}) => _work(quiet: quiet, () async {
    final side = this.side;
    if (range != rangeMine) await _ensureCatalog();
    var pool = candidates(side);
    // 分类被删了、或者这个方向一张都没有
    if (pool.isEmpty && range == rangeMine) throw MusicSearchException(tr('我的壁纸库里还没有{side}壁纸。', {'side': side.label}));
    if (pool.isEmpty && range != rangeAll) pool = candidates(side, rangeAll);
    if (pool.isEmpty) throw MusicSearchException(tr('本站暂时没有{side}壁纸。', {'side': side.label}));
    final stored = pool.where((item) => cache.has(item.id)).length;
    if (pool.length > 1) pool = pool.where((item) => item.id != _current[side]).toList();
    pool.shuffle(_random);

    final here = pool.where((item) => cache.has(item.id)).toList();
    final fresh = pool.where((item) => !cache.has(item.id)).toList();
    final today = _dayOf(_now());
    if (_day != today) {
      _day = today;
      _fetched.clear();
    }
    final key = '$range|${side.name}';
    Wallpaper? chosen;
    Object? failure;
    if (fresh.isNotEmpty && (stored < enough || !_fetched.contains(key))) {
      for (final item in fresh.take(3)) {
        try {
          chosen = await _obtain(item);
          _fetched.add(key);
          break;
        } on WallpaperCancelled {
          rethrow;
        } on Object catch (error) {
          failure = error;
          // 没网、额度用完了，换一张也一样
          if (error is! MusicSearchException) break;
        }
      }
    }
    chosen ??= here.firstOrNull;
    if (chosen == null) throw failure!;
    _lucky = true;
    _put(chosen, {side}, on: quiet ? null : true);
  });

  /// 就用这张。现在的方向一定换上；图本身是另一个方向的，那边也用它。
  Future<bool> use(Wallpaper wallpaper) => _work(() async {
    final ready = await _obtain(wallpaper);
    // 特意选了一张，就不要再自动换掉
    change = WallpaperChange.off;
    _lucky = false;
    _put(ready, {side, ready.side}, on: true);
  });

  void _put(Wallpaper wallpaper, Set<WallpaperSide> sides, {bool? on}) {
    for (final side in sides) {
      _current[side] = wallpaper.id;
      _changedAt[side] = _now();
    }
    _apply(on: on);
  }

  /// 变回纯色，图还留在本机。
  void stop() {
    _cancel();
    _current.clear();
    _apply(on: false);
    _update();
  }

  void configure({String? range, WallpaperChange? change, WallpaperVideoOptions? video}) {
    this.range = range ?? this.range;
    this.change = change ?? this.change;
    this.video = video ?? this.video;
    // 改成每次打开：这次已经打开了，下次再换
    if (change == WallpaperChange.open) _refreshed.addAll(WallpaperSide.values);
    if (change == WallpaperChange.daily) {
      for (final side in _current.keys) {
        _changedAt[side] ??= _now();
      }
    }
    _schedule();
    _update();
  }

  /// 一次只做一件；后来的顶掉前面的。返回做成没有。
  Future<bool> _work(Future<void> Function() job, {bool quiet = false}) async {
    final turn = ++_turn;
    final began = side;
    _busy = true;
    error = null;
    notifyListeners();
    try {
      await start();
      await job();
      return turn == _turn;
    } on WallpaperCancelled {
      return false;
    } on Object catch (failure) {
      if (turn == _turn && !quiet) error = wallpaperError(failure);
      return false;
    } finally {
      if (turn == _turn) {
        _busy = false;
        loading = null;
        progress = null;
        if (!_disposed) _update();
        // 下载时窗口变了形状，那边也看看要不要换
        if (side != began) unawaited(_auto());
      }
    }
  }

  /// 本机有就直接用，没有就下下来。
  Future<Wallpaper> _obtain(Wallpaper wallpaper) async {
    final turn = _turn;
    if (cache[wallpaper.id] case final entry?) return entry.wallpaper;
    bool cancelled() => _disposed || turn != _turn;
    loading = wallpaper;
    progress = null;
    notifyListeners();
    final part = cache.partFile(wallpaper);
    try {
      await _fetch(
        wallpaper,
        part,
        cancelled: cancelled,
        onBytes: (bytes) {
          if (cancelled() || wallpaper.size <= 0) return;
          final value = (bytes / wallpaper.size).clamp(0.0, 1.0);
          if (progress != null && value - progress! < .02) return;
          progress = value;
          notifyListeners();
        },
      );
      if (cancelled()) throw const WallpaperCancelled();
      final facts = wallpaper.video ? await _probe(part.path, wallpaper.kind) : null;
      final entry = await cache.put(wallpaper, part, poster: facts?.poster);
      if (cancelled()) throw const WallpaperCancelled();
      return entry.wallpaper;
    } on Object {
      // 云端的大文件留着半截，下次接着下
      if (!wallpaper.inCloud && await part.exists()) await part.delete();
      rethrow;
    }
  }

  // ---------- 本站 ----------

  Future<void> _ensureCatalog() async {
    if (catalog.items.isEmpty) return loadCatalog();
    // 有存着的就先用，顺便在后面更新
    unawaited(loadCatalog(quiet: true).catchError((Object _) {}));
  }

  Future<void>? _catalogLoading;
  DateTime? _catalogAt;

  /// 取本站的列表。十分钟内取过就不再取。
  Future<void> loadCatalog({bool quiet = false, bool force = false}) {
    if (!force && _catalogAt != null && _now().difference(_catalogAt!) < const Duration(minutes: 10)) return Future.value();
    return _catalogLoading ??= () async {
      catalogLoading = true;
      catalogError = null;
      if (!quiet && !_disposed) notifyListeners();
      try {
        catalog = await _site.wallpapers();
        _catalogAt = _now();
      } on Object catch (failure) {
        catalogError = wallpaperError(failure);
        if (!quiet && catalog.items.isEmpty) rethrow;
      } finally {
        catalogLoading = false;
        _catalogLoading = null;
        _update();
      }
    }();
  }

  /// 小图文件，拿不到时是 null。
  Future<File?> thumb(Wallpaper wallpaper) => cache.thumb(wallpaper, _fetchThumb);

  // ---------- 我的壁纸库 ----------

  static const imageTypes = ['png', 'jpg', 'jpeg', 'webp'];
  static const videoTypes = ['mp4', 'webm', 'mkv', 'mov'];

  /// 从本机加一张，复制一份进来，原文件不动。
  Future<Wallpaper> importFile(String path) async {
    await start();
    final item = await _import(path);
    _update();
    return item;
  }

  Future<Wallpaper> _import(String path) async {
    final extension = paths.extension(path).replaceFirst('.', '').toLowerCase();
    final isVideo = videoTypes.contains(extension);
    if (!isVideo && !imageTypes.contains(extension)) {
      throw MusicSearchException(tr('只能用 PNG、JPG、WebP 图片，或 MP4、WebM、MKV、MOV 视频。'));
    }
    final kind = isVideo ? WallpaperKind.video : WallpaperKind.image;
    final file = File(path);
    if (!await file.exists()) throw MusicSearchException(tr('文件打不开，它可能被移动或删除了。'));
    final size = await file.length();
    if (size > (isVideo ? maxWallpaperVideo : maxWallpaperImage)) {
      throw MusicSearchException(isVideo ? tr('视频最多 200 MB，请先压缩或剪短。') : tr('图片最多 16 MB，请先缩小。'));
    }
    final id = 'local-${(await sha256.bind(file.openRead()).first).toString().substring(0, 24)}';
    final had = mine.where((item) => item.id == id).firstOrNull;
    if (had != null && cache.has(id)) return had;
    final facts = await _probe(path, kind);
    final copy = cache.partFile(Wallpaper(id: id, source: WallpaperSource.local, kind: kind));
    try {
      await file.copy(copy.path);
    } on FileSystemException {
      if (await copy.exists()) await copy.delete();
      rethrow;
    }
    final entry = await cache.put(
      Wallpaper(
        id: id,
        source: WallpaperSource.local,
        kind: kind,
        name: paths.basenameWithoutExtension(path),
        width: facts.width,
        height: facts.height,
        duration: facts.duration,
      ),
      copy,
      poster: facts.poster,
      thumb: facts.thumb,
    );
    mine = [entry.wallpaper, ...mine.where((item) => item.id != id)];
    return entry.wallpaper;
  }

  /// 把本站的一张收进我的壁纸库。
  void addToMine(Wallpaper wallpaper) {
    if (inMine(wallpaper.id)) return;
    mine = [wallpaper, ...mine];
    _update();
  }

  /// 从我的壁纸库去掉。[cloud] 是云端的也一起删（自己传的会空出空间，别人分享的只去掉自己这条）。
  Future<void> removeFromMine(Wallpaper wallpaper, {bool cloud = false}) async {
    if (cloud && wallpaper.inCloud) await _cloud.removeWallpaper(wallpaper.cloudId);
    mine = mine.where((item) => item.id != wallpaper.id).toList();
    if (wallpaper.source == WallpaperSource.site) return _update();
    await cache.remove(wallpaper.id);
    _update();
  }

  // ---------- 云端 ----------

  CloudTransfers? _transfers;
  AccountStore? _accounts;
  String _token = '';

  bool get signedIn => _token.isNotEmpty;

  /// 登录以后才能用云端那部分。
  void connect(AccountStore accounts, {CloudTransfers? transfers}) {
    _accounts?.removeListener(_accountChanged);
    _accounts = accounts..addListener(_accountChanged);
    _transfers = transfers ?? CloudTransfers.of(accounts);
    _token = accounts.siteToken;
  }

  void _accountChanged() {
    final token = _accounts!.siteToken;
    if (token == _token) return;
    _token = token;
    unawaited((token.isEmpty ? forgetCloud() : syncCloud()).catchError((Object _) {}));
  }

  CloudFilesClient get _cloud {
    if (!signedIn) throw const CloudException(401, '请先登录 NekoPlayer 账号');
    return _transfers!.client;
  }

  static Wallpaper _fromCloud(CloudWallpaper item) => Wallpaper(
    id: 'cloud-${item.id}',
    source: WallpaperSource.cloud,
    kind: item.video ? WallpaperKind.video : WallpaperKind.image,
    name: paths.basenameWithoutExtension(item.name),
    width: item.width,
    height: item.height,
    duration: item.duration,
    size: item.size,
    thumb: Wallpaper.sitePath(item.thumb),
    cloudId: item.id,
    fileId: item.fileId,
    shared: item.shared,
    label: item.label,
    labelId: item.labelId,
    newLabel: item.newLabel,
  );

  /// 和云端对一遍。没登录、没网时保持原样。
  Future<void> syncCloud() async {
    await start();
    final remote = {for (final item in await _cloud.wallpapers()) item.id: item};
    final next = <Wallpaper>[];
    for (final item in mine) {
      if (!item.inCloud) {
        next.add(item);
        continue;
      }
      final found = remote.remove(item.cloudId);
      if (found != null) {
        final same = item.copyWith(
          fileId: found.fileId,
          shared: found.shared,
          thumb: item.source == WallpaperSource.local ? '' : null,
        ).labeled(found.label, found.labelId, found.newLabel);
        next.add(same);
      } else if (await cache.adopt(item.id) case final kept?) {
        // 云端没了（别的设备删的、分享的人删的），本机这份还能用
        next.add(kept);
      }
    }
    mine = [for (final item in remote.values) _fromCloud(item), ...next];
    // 正在用的那张可能挪了地方
    _apply();
    _update();
  }

  /// 退出登录：云端的不再列出来，本机的留下。正用着的那张接着用，免得一退出背景就没了。
  Future<void> forgetCloud() async {
    await start();
    final next = <Wallpaper>[];
    for (final item in mine) {
      if (!item.inCloud) {
        next.add(item);
      } else if (item.source == WallpaperSource.local) {
        final own = item.copyWith(cloudId: '', fileId: '', shared: false).labeled('', 0, null);
        cache.describe(own);
        next.add(own);
      } else if (!_current.containsValue(item.id)) {
        await cache.remove(item.id);
      }
    }
    mine = next;
    _update();
  }

  /// 存到云端，走云存储的上传队列，占自己的空间。
  Future<void> upload(Wallpaper wallpaper) async {
    _cloud; // 没登录就在这里停下
    final entry = cache[wallpaper.id];
    if (entry == null || wallpaper.inCloud) return;
    final thumb = await this.thumb(wallpaper);
    final bytes = thumb == null ? null : await thumb.readAsBytes();
    final name = '${wallpaper.title}.${await _extension(entry)}';
    final done = Completer<void>();
    final transfers = _transfers!;
    final task = await transfers.upload(
      entry.path,
      name,
      then: (fileId) async {
        final saved = await _cloud.addWallpaper(
          CloudWallpaper(
            fileId: fileId,
            video: wallpaper.video,
            width: wallpaper.width,
            height: wallpaper.height,
            duration: wallpaper.duration,
          ),
          bytes != null && bytes.length <= maxWallpaperThumb ? bytes : null,
        );
        final own = (cache[wallpaper.id]?.wallpaper ?? wallpaper).copyWith(cloudId: saved.id, fileId: saved.fileId);
        cache.describe(own);
        mine = [for (final item in mine) item.id == own.id ? own : item];
        _update();
      },
    );
    void watch() {
      if (done.isCompleted) return;
      switch (task.phase) {
        case TransferPhase.done:
          done.complete();
        case TransferPhase.failed || TransferPhase.quota:
          done.completeError(MusicSearchException(task.error ?? tr('连接中断，请重试')));
        case TransferPhase.paused:
          done.completeError(const WallpaperCancelled());
        case TransferPhase.queued || TransferPhase.running:
          break;
      }
    }

    transfers.addListener(watch);
    try {
      watch();
      await done.future;
    } finally {
      transfers.removeListener(watch);
    }
  }

  /// 正在存到云端的那张传到哪了；没有在传是 null。
  double? uploading(Wallpaper wallpaper) {
    final path = cache[wallpaper.id]?.path;
    for (final task in _transfers?.tasks ?? const <CloudTransfer>[]) {
      if (task.upload && task.path == path && task.active) return task.progress;
    }
    return null;
  }

  /// 云存储和网页要靠后缀认类型。
  static Future<String> _extension(CachedWallpaper entry) async {
    final head = await File(entry.path).openRead(0, 16).expand((chunk) => chunk).toList();
    bool starts(List<int> magic, [int at = 0]) =>
        head.length >= at + magic.length && [for (var i = 0; i < magic.length; i++) head[at + i] == magic[i]].every((same) => same);
    if (entry.wallpaper.video) {
      if (starts([0x1a, 0x45, 0xdf, 0xa3])) return 'mkv';
      return starts('ftypqt'.codeUnits, 4) ? 'mov' : 'mp4';
    }
    if (starts([0x89, 0x50])) return 'png';
    return starts('RIFF'.codeUnits) ? 'webp' : 'jpg';
  }

  /// 分享链接，一直有效，直到 [unshare]。要先存到云端。[label] 是选的分类，空的是不改。
  Future<String> share(Wallpaper wallpaper, [CategoryChoice? label]) async {
    final done = await _cloud.shareWallpaper(wallpaper.cloudId, label);
    _change(wallpaper, (item) => item.copyWith(shared: true).labeled(done.label, done.labelId, done.newLabel));
    return done.url;
  }

  /// 分享时能选的分类；服务器还没有这个功能时是 null。
  Future<WallpaperLabels?> labels() async {
    try {
      return await _cloud.wallpaperLabels();
    } on Object {
      return null;
    }
  }

  /// 取消分享。链接打不开了，已经存过的人不受影响。
  Future<void> unshare(Wallpaper wallpaper) async {
    await _cloud.unshareWallpaper(wallpaper.cloudId);
    // 不分享了，新分类也就不用审了
    _change(wallpaper, (item) => item.copyWith(shared: false).labeled(item.label, item.labelId, null));
  }

  void _change(Wallpaper wallpaper, Wallpaper Function(Wallpaper item) change) {
    mine = [for (final item in mine) item.id == wallpaper.id ? change(item) : item];
    _update();
  }

  /// 看看分享的是什么。
  Future<SharedCloudFile> peek(String token) => _cloud.shared(token);

  /// 把别人分享的壁纸存进来，和原图是同一份，不占空间。
  Future<Wallpaper> save(String token) async {
    await start();
    final saved = await _cloud.saveWallpaper(token);
    final had = mine.where((item) => item.cloudId == saved.id).firstOrNull;
    if (had != null) return had;
    final item = _fromCloud(saved);
    mine = [item, ...mine];
    _update();
    return item;
  }

  @visibleForTesting
  Future<void> get settled => _writes;

  @override
  void dispose() {
    _disposed = true;
    _turn++;
    _daily?.cancel();
    _accounts?.removeListener(_accountChanged);
    cache.removeListener(_cacheChanged);
    cache.dispose();
    super.dispose();
  }
}

/// 给用户看的原因。
String wallpaperError(Object failure) => switch (failure) {
  MusicSearchException() => failure.message,
  CloudException() => tr(failure.message),
  FileSystemException() => tr('没法写入壁纸，请检查磁盘空间和权限。'),
  IOException() || TimeoutException() => tr('壁纸没下完，请检查网络后重试。'),
  _ => tr('壁纸打不开，可能已经损坏。'),
};

class _PreferencesStore implements LibraryStore {
  const _PreferencesStore();
  static const _key = 'nekoplayer.flutter.wallpapers.v1';

  @override
  Future<String?> read() => SharedPreferencesAsync().getString(_key);

  @override
  Future<void> write(String value) => SharedPreferencesAsync().setString(_key, value);
}
