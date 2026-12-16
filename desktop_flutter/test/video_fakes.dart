import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:nekoplayer_desktop/ui/video/video_surface.dart';
import 'package:nekoplayer_desktop/video/bili_client.dart';

/// 不碰 libmpv 的播放器：记录收到的命令，进度由测试用 [emit] 推。
class FakeVideoPlayer extends PlatformPlayer {
  FakeVideoPlayer() : super(configuration: const PlayerConfiguration());

  final seeks = <Duration>[];
  final volumes = <double>[];
  final rates = <double>[];
  int opened = 0;
  int toggled = 0;
  bool isPlaying = false;

  void emit({Duration? position, Duration? duration, Duration? buffer, bool? playing}) {
    if (duration != null) durationController.add(duration);
    if (position != null) positionController.add(position);
    if (buffer != null) bufferController.add(buffer);
    if (playing != null) {
      isPlaying = playing;
      playingController.add(playing);
    }
  }

  @override
  Future<void> open(Playable playable, {bool play = true}) async => opened++;

  @override
  Future<void> playOrPause() async {
    toggled++;
    emit(playing: !isPlaying);
  }

  @override
  Future<void> seek(Duration duration) async => seeks.add(duration);

  @override
  Future<void> setVolume(double volume) async => volumes.add(volume);

  @override
  Future<void> setRate(double rate) async => rates.add(rate);
}

/// 画面占位：记录被创建了几次，全屏、滚动、改窗口大小时都不应该重建。
class FakeVideoView extends StatefulWidget {
  const FakeVideoView({super.key});

  static int created = 0;

  @override
  State<FakeVideoView> createState() => _FakeVideoViewState();
}

class _FakeVideoViewState extends State<FakeVideoView> {
  @override
  void initState() {
    super.initState();
    FakeVideoView.created++;
  }

  @override
  Widget build(BuildContext context) => const DecoratedBox(
    decoration: BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFF24466B), Color(0xFF6F5B8C), Color(0xFFD08C73)],
      ),
    ),
    child: SizedBox.expand(),
  );
}

VideoSurfaceFactory fakeSurface(FakeVideoPlayer player) =>
    ({required VoidCallback onOutputError}) => VideoSurface(
      player: Player(platformPlayer: player),
      ready: Future<void>.value(),
      view: const FakeVideoView(),
    );

const sampleVideo = BiliVideo(
  bvid: 'BV1sample0001',
  aid: 1,
  title: '【4K 修复】把家里的旧电脑改造成音乐服务器：从选硬件、装系统到无损播放的完整记录，附全部配置文件与踩坑清单',
  cover: 'https://example.test/cover/0',
  upName: '猫耳机研究所',
  upFace: 'https://example.test/face/0',
  durationSec: 754,
  views: 1284300,
  danmakuCount: 8421,
  pubdate: 1730000000,
);

List<BiliVideo> sampleVideos(int count) => [
  for (var index = 0; index < count; index++)
    BiliVideo(
      bvid: 'BV1related${index.toString().padLeft(3, '0')}',
      aid: 100 + index,
      title: const [
        '为什么老唱片听起来更「暖」？一次讲清楚模拟与数字的差别',
        '十分钟学会给播放器写插件',
        '【合集】2025 年度动画歌曲混剪｜踩点到最后一秒，建议戴上耳机观看',
        '小房间声学处理实测：花 200 块能改善多少',
        '猫听到自己的录音会有什么反应？',
      ][index % 5],
      cover: 'https://example.test/cover/${index + 1}',
      upName: const ['阿黄的录音棚', '代码与猫', '混剪组 Neko', '声学小课堂', '橘座日常'][index % 5],
      durationSec: 95 + index * 137,
      views: 3200 * (index + 1) * (index + 3),
      danmakuCount: 45 * (index + 2),
      pubdate: 1728000000 + index * 86400,
    ),
];

/// 假的 B 站接口：全部返回固定数据，从不联网。
class FakeBiliClient extends BiliClient {
  FakeBiliClient({this.danmakuItems = const [], this.relatedVideos});

  final List<BiliDanmaku> danmakuItems;
  final List<BiliVideo>? relatedVideos;

  @override
  Future<BiliDetail> detail(String bvid) async => const BiliDetail(
    video: sampleVideo,
    cid: 9,
    desc:
        '这期把一台 2014 年的旧主机改成了 24 小时运行的音乐服务器。\n\n'
        '00:00 为什么不直接买 NAS\n'
        '01:12 硬件清单与功耗实测\n'
        '03:40 装系统和挂载硬盘\n'
        '06:05 无损播放链路怎么检查\n'
        '09:30 踩过的坑\n\n'
        '配置文件在评论区置顶，拿走不谢。有问题可以直接留言，我会尽量回复。',
    tname: '数码',
    ownerMid: 42,
    ownerFace: 'https://example.test/face/0',
    views: 1284300,
    danmakuCount: 8421,
    replyCount: 3120,
    likeCount: 96400,
    coinCount: 41200,
    favCount: 58800,
    shareCount: 7310,
  );

  @override
  Future<List<BiliVideo>> related(String bvid) async {
    if (relatedFails) throw const BiliException('请求被拦截', -412);
    return relatedVideos ?? sampleVideos(24);
  }

  @override
  Future<List<BiliVideo>> popular({int page = 1}) async => page == 1 ? sampleVideos(24) : const [];

  @override
  Future<List<BiliVideo>> search(String keyword, {int page = 1, String order = 'totalrank'}) async =>
      page == 1 ? sampleVideos(24) : const [];

  @override
  Future<List<String>> hotSearchWords() async => const [];

  @override
  Future<BiliPlaySource> playUrl(String bvid, int cid, {int qn = 80}) async => const BiliPlaySource(
    url: 'https://example.test/video.m4s',
    quality: 80,
    label: '1080P',
    acceptQuality: [80, 64, 32, 16],
    acceptLabels: ['高清 1080P', '高清 720P', '清晰 480P', '流畅 360P'],
  );

  @override
  Future<List<BiliDanmaku>> allDanmaku(int cid, int aid, int durationSec) async => danmakuItems;

  /// 设为 true 模拟对应的接口失败。
  bool upCardFails = false;
  bool relatedFails = false;

  @override
  Future<BiliUpCard> upCard(int mid) async {
    if (upCardFails) throw const BiliException('请求被拦截', -412);
    return const BiliUpCard(follower: 326000, archiveCount: 184);
  }

  @override
  Future<BiliRelation> relation(int aid) async => const BiliRelation(liked: true);

  @override
  Future<bool> isFollowing(int mid) async => false;

  @override
  Future<({List<BiliComment> items, int next, bool isEnd})> comments(int aid, {int next = 0}) async => (
    items: [
      for (var index = 0; index < 6; index++)
        BiliComment(
          rpid: next * 100 + index,
          uname: const ['耳朵很挑', '旧电脑爱好者', '路过的猫'][index % 3],
          face: 'https://example.test/face/${index + 1}',
          content: const [
            '功耗那段太实用了，正好家里也有一台闲置的。',
            '配置文件已经用上了，十分钟搞定，感谢！',
            '第 6 分钟那个检查方法第一次见，学到了。补充一下：如果声卡不支持独占模式，记得在系统设置里把采样率改成和文件一致，不然还是会被重采样。',
          ][index % 3],
          like: 1200 - index * 173,
          ctime: 1730000000 + index * 5400,
        ),
    ],
    next: next + 1,
    isEnd: false,
  );
}
