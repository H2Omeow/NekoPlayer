import 'dart:async';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as paths;
import 'package:url_launcher/url_launcher.dart';

import '../../domain/library.dart';
import '../../i18n/tr.dart';
import '../../local/local_library.dart';
import '../widgets/song_row.dart';
import 'local_media_dialogs.dart';

/// 本地歌曲和视频在各个列表里都有的操作。
class LocalMediaActions {
  const LocalMediaActions({
    required this.library,
    required this.onWatch,
    required this.onListen,
    required this.onSend,
    required this.onFetch,
    required this.onFindMissing,
  });

  final LocalLibrary library;

  /// 看视频，从 start 开始。
  final void Function(Track track, {Duration start}) onWatch;

  /// 视频只放声音。
  final void Function(Track track) onListen;

  /// 传到自己的云存储。
  final void Function(List<Track> tracks) onSend;

  /// 从云存储下载这台电脑上没有的。
  final void Function(List<Track> tracks) onFetch;

  /// 问要不要扫描，把找不到的歌找回来。
  final void Function(List<Track> tracks) onFindMissing;

  List<SongAction> actionsFor(BuildContext context, Track track, {bool videoPage = false}) {
    if (track.online != null) return const [];
    final file = library.fileOf(track);
    final media = track.local;
    return [
      if (media != null && media.video && file != null)
        videoPage
            ? SongAction(tr('只听声音'), Icons.headphones_rounded, () => onListen(track))
            : SongAction(tr('看视频'), Icons.ondemand_video_rounded, () => onWatch(track)),
      SongAction(
        tr('文件信息'),
        Icons.info_outline_rounded,
        () => unawaited(showMediaInfo(context, track, path: file?.path)),
      ),
      if (file != null) ...[
        SongAction(
          library.isSending(file.media.fingerprint)
              ? tr('正在传到云存储')
              : file.media.cloudId.isEmpty
              ? tr('传到云存储')
              : tr('重新传到云存储'),
          Icons.cloud_upload_outlined,
          () => onSend([track]),
          enabled: !library.isSending(file.media.fingerprint),
        ),
        SongAction(
          tr('打开所在文件夹'),
          Icons.folder_open_rounded,
          () => unawaited(launchUrl(Uri.directory(paths.dirname(file.path)))),
        ),
      ] else if (media != null && media.cloudId.isNotEmpty)
        SongAction(
          library.isFetching(media.fingerprint) ? tr('正在从云存储下载') : tr('从云存储下载'),
          Icons.cloud_download_outlined,
          () => onFetch([track]),
          enabled: !library.isFetching(media.fingerprint),
        ),
    ];
  }
}
