import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:image/image.dart' as pictures;
import 'package:nekoplayer_desktop/cloud/cloud_files_client.dart';
import 'package:nekoplayer_desktop/cloud/cloud_public.dart';
import 'package:nekoplayer_desktop/data/account_store.dart';
import 'package:nekoplayer_desktop/data/site_client.dart';
import 'package:nekoplayer_desktop/wallpaper/wallpaper.dart';
import 'package:nekoplayer_desktop/wallpaper/wallpaper_cache.dart';
import 'package:nekoplayer_desktop/wallpaper/wallpaper_library.dart';
import 'package:nekoplayer_desktop/wallpaper/wallpaper_probe.dart';

import 'cloud_fakes.dart';
import 'fakes.dart';

/// 一张纯色渐变图。
Uint8List picture(int width, int height, {int tone = 0}) {
  final image = pictures.Image(width: width, height: height);
  for (final pixel in image) {
    pixel
      ..r = (pixel.x * 255 ~/ width + tone) % 256
      ..g = 90
      ..b = pixel.y * 255 ~/ height;
  }
  return pictures.encodeJpg(image);
}

Map<String, Object> siteRow(String id, {int category = 0, bool tall = false}) => {
  'id': id,
  'name': id,
  'category': category,
  'width': tall ? 1080 : 1920,
  'height': tall ? 1920 : 1080,
  'url': '/cloud/wallpapers/site/$id/view.jpg',
  'thumb': '/cloud/wallpapers/site/$id/thumb.jpg',
};

class WallpaperAccounts extends AccountStore {
  String token = 'token';
  @override
  String get siteToken => token;
  void sign(String next) {
    token = next;
    notifyListeners();
  }
}

/// 云端的壁纸和上传都是假的。
class WallpaperCloud extends FakeCloudClient {
  List<CloudWallpaper> saved = [];

  /// 正在分享的云端编号。
  final sharing = <String>{};
  CloudWallpaper? registered;
  int? thumbBytes;
  bool failRegister = false;
  SharedCloudFile? sharedFile;

  @override
  Future<List<CloudWallpaper>> wallpapers() async => [
    for (final item in saved)
      CloudWallpaper(
        id: item.id,
        fileId: item.fileId,
        name: item.name,
        size: item.size,
        video: item.video,
        width: item.width,
        height: item.height,
        thumb: item.thumb,
        shared: sharing.contains(item.id),
      ),
  ];
  @override
  Future<({String fileId, String url})> uploadUrl(String name, int size, String category) async {
    calls.add('upload $name $category');
    return (fileId: 'p_1', url: 'https://example.test/put');
  }

  @override
  Future<String> putBytes(String url, List<int> bytes) async => 'etag';
  @override
  Future<String> completeUpload(String fileId) async => 'f_1';
  @override
  Future<CloudWallpaper> addWallpaper(CloudWallpaper info, List<int>? thumb) async {
    calls.add('register ${info.fileId}');
    if (failRegister) throw const CloudException(0, '连不上云存储，请检查网络');
    registered = info;
    thumbBytes = thumb?.length;
    final made = CloudWallpaper(id: 'w1', fileId: info.fileId, width: info.width, height: info.height, video: info.video);
    saved.add(made);
    return made;
  }

  @override
  Future<void> removeWallpaper(String id) async {
    calls.add('remove $id');
    saved.removeWhere((item) => item.id == id);
  }

  @override
  Future<WallpaperShare> shareWallpaper(String id, [CategoryChoice? label]) async {
    calls.add('share $id');
    sharing.add(id);
    chosen = label ?? chosen;
    final known = labels.where((item) => '${item.id}' == chosen.id).firstOrNull;
    return (
      url: 'https://player.nekoh2o.top/c/Token1234567',
      label: known?.name ?? '',
      labelId: known?.id ?? 0,
      newLabel: chosen.fresh ? NewCategory(chosen.newName) : null,
    );
  }

  static const labels = [(id: 1, name: '甘城猫猫'), (id: 2, name: '明日方舟')];
  CategoryChoice chosen = const CategoryChoice('0');

  @override
  Future<WallpaperLabels> wallpaperLabels() async => (items: labels, quota: const NewCategoryQuota(4));

  @override
  Future<void> unshareWallpaper(String id) async {
    calls.add('unshare $id');
    sharing.remove(id);
  }

  @override
  Future<SharedCloudFile> shared(String token) async => sharedFile ?? await super.shared(token);
  @override
  Future<CloudWallpaper> saveWallpaper(String token) async {
    calls.add('save $token');
    const made = CloudWallpaper(id: 'w9', name: '朋友的壁纸.jpg', width: 1080, height: 1920, size: 900);
    saved.add(made);
    return made;
  }
}

/// 壁纸库和它的全部假外设。文件真的写到临时目录里。
class WallpaperRig {
  WallpaperRig({List<Map<String, Object>>? site, this.maxBytes = 300 * 1024 * 1024}) : site = site ?? [];

  final dir = Directory.systemTemp.createTempSync('neko-wallpaper');
  final int maxBytes;
  List<Map<String, Object>> site;
  List<Map<String, Object>> categories = [];
  bool offline = false;
  bool enabled = true;
  DateTime now = DateTime(2027, 1, 5, 9);

  /// 下载过的编号，按顺序。
  final fetched = <String>[];

  /// 下载时先等它。
  Future<void> Function()? hold;
  int fileBytes = 1000;
  final files = MemoryStore(), settings = MemoryStore();
  final shown = <(String?, String?)>[];
  final accounts = WallpaperAccounts();
  final cloud = WallpaperCloud();
  late final transfers = fakeTransfers(cloud);

  /// 自己选的文件有多大，按文件名认；没写的都是横的。
  final facts = <String, WallpaperFacts>{};

  WallpaperCache cache() => WallpaperCache(
    store: files,
    maxBytes: maxBytes,
    cacheRoot: () async => Directory('${dir.path}/cache'),
    dataRoot: () async => Directory('${dir.path}/data'),
  );

  WallpaperLibrary library({
    void Function(String? still, String? video, {bool? on})? onShow,
    bool Function()? isEnabled,
    bool signedIn = false,
  }) {
    final made = WallpaperLibrary(
      cache: cache(),
      store: settings,
      random: Random(7),
      now: () => now,
      enabled: isEnabled ?? () => enabled,
      onShow:
          onShow ??
          (still, video, {on}) {
            shown.add((still, video));
            enabled = on ?? enabled;
          },
      site: SiteClient(
        transport: (request) async {
          if (offline) throw const SocketException('offline');
          return {
            'code': 0,
            'data': {'categories': categories, 'items': site},
          };
        },
      ),
      fetch: (wallpaper, target, {required onBytes, required cancelled}) async {
        if (offline) throw const SocketException('offline');
        fetched.add(wallpaper.id);
        await hold?.call();
        await target.writeAsBytes(List.filled(fileBytes, 1));
        onBytes(fileBytes);
      },
      fetchThumb: (url, target) async {
        if (offline) throw const SocketException('offline');
        final tall = url.contains('tall');
        await target.writeAsBytes(picture(tall ? 90 : 160, tall ? 160 : 90, tone: url.hashCode % 200));
      },
      probe: (path, kind) async =>
          facts[path.split('/').last] ??
          WallpaperFacts(
            1920,
            1080,
            duration: kind == WallpaperKind.video ? 65000 : 0,
            poster: kind == WallpaperKind.video ? picture(160, 90) : null,
            thumb: picture(160, 90, tone: path.hashCode % 200),
          ),
    );
    accounts.token = signedIn ? 'token' : '';
    made.connect(accounts, transfers: transfers);
    return made;
  }

  File local(String name, {int bytes = 500, int fill = 3}) =>
      File('${dir.path}/$name')..writeAsBytesSync(List.filled(bytes, fill));

  void clean() => dir.deleteSync(recursive: true);
}
