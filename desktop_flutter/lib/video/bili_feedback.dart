import '../i18n/tr.dart';
import 'bili_client.dart';

/// 举报评论的原因，编号是接口定的。
enum ReportReason {
  ad(1, '垃圾广告'),
  porn(2, '色情'),
  vulgar(10, '低俗'),
  attack(7, '人身攻击'),
  flame(4, '引战'),
  spoiler(5, '剧透'),
  spam(3, '刷屏'),
  offTopic(8, '内容不相关'),
  illegal(9, '违法违规'),
  gambling(12, '赌博诈骗'),
  rumor(13, '传播不实信息'),
  privacy(15, '侵犯隐私'),
  minors(17, '青少年不良信息'),
  other(0, '其他');

  const ReportReason(this.code, this.label);

  final int code;
  final String label;
}

extension BiliFeedback on BiliClient {
  /// 举报一条评论；[detail] 只有选「其他」时才用得上。
  Future<void> reportComment(int aid, int rpid, ReportReason reason, {String detail = ''}) async {
    try {
      await postAction('https://api.bilibili.com/x/v2/reply/report', {
        'type': '1',
        'oid': '$aid',
        'rpid': '$rpid',
        'reason': '${reason.code}',
        if (reason == ReportReason.other) 'content': detail,
      });
    } on BiliException catch (error) {
      throw BiliException(switch (error.code) {
        12006 => tr('这条评论已经不在了'),
        12008 => tr('已经举报过这条评论了'),
        12019 => tr('举报得太频繁了，过一会儿再试'),
        12077 => tr('说明太短或太长了，改一改再试'),
        _ => error.message,
      }, error.code);
    }
  }

  /// 告诉 B 站不想看这个视频，[wholeUp] 时是不想看这个 UP 主。
  /// 首页用的是热门列表，没有推荐编号，B 站收下了也不一定影响推荐，所以本机还要自己记。
  Future<void> dislike(BiliVideo video, {required bool wholeUp}) async {
    final aid = video.aid > 0 ? video.aid : (await detail(video.bvid)).video.aid;
    await postAction(await signUrl('https://api.bilibili.com/x/web-interface/feedback/dislike'), {
      'app_id': '100',
      'platform': '5',
      'from_spmid': '',
      'spmid': '333.1007.0.0',
      'feedback_page': '1',
      // 1 是对内容不感兴趣，4 是不想看这个 UP 主
      'reason_id': wholeUp ? '4' : '1',
      'goto': 'av',
      'id': '$aid',
      'mid': '${video.upMid}',
      'track_id': '',
    });
  }
}

/// 网页版的举报页。提交接口要带一个凭空生成的设备编号，那是伪造，所以不在软件里提交。
String videoReportPage(BiliVideo video) =>
    'https://www.bilibili.com/appeal/?${video.aid > 0 ? 'avid=${video.aid}&' : ''}bvid=${video.bvid}';
