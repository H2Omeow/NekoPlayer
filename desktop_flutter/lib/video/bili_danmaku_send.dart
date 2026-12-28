import '../i18n/tr.dart';
import 'bili_client.dart';

/// 普通弹幕最多这么多字。
const danmakuMaxLength = 100;

/// 大会员渐变彩色在接口里的编号。
const _colorfulVip = 60001;

/// B 站网页上的常用色。
const danmakuColors = [
  0xFFFFFF, 0xFE0302, 0xFF7204, 0xFFAA02, 0xFFD302, 0xFFFF00, 0xA0EE00, //
  0x00CD00, 0x019899, 0x4266BE, 0x89D5FF, 0xCC0273, 0x222222, 0x9B9B9B,
];

/// 发弹幕的选项。[mode]：1 滚动，4 底部，5 顶部；[size]：18 小，25 标准，36 大。
class DanmakuStyle {
  const DanmakuStyle({this.color = 0xFFFFFF, this.mode = 1, this.size = 25, this.gradient = false});

  final int color;
  final int mode;
  final int size;

  /// 大会员专属渐变彩色。
  final bool gradient;

  DanmakuStyle copyWith({int? color, int? mode, int? size, bool? gradient}) => DanmakuStyle(
    color: color ?? this.color,
    mode: mode ?? this.mode,
    size: size ?? this.size,
    gradient: gradient ?? this.gradient,
  );

  Map<String, dynamic> toJson() => {'color': color, 'mode': mode, 'size': size, 'gradient': gradient};

  factory DanmakuStyle.fromJson(Map<dynamic, dynamic> json) {
    final mode = asInt(json['mode']), size = asInt(json['size']);
    return DanmakuStyle(
      color: json['color'] is num ? asInt(json['color']) & 0xFFFFFF : 0xFFFFFF,
      mode: const {1, 4, 5}.contains(mode) ? mode : 1,
      size: const {18, 25, 36}.contains(size) ? size : 25,
      gradient: json['gradient'] == true,
    );
  }
}

/// 能不能在这个视频里发高级弹幕。
class AdvancedPermission {
  const AdvancedPermission({this.coins = 0, this.requested = false, this.granted = false, this.open = false});

  /// 申请要花多少硬币。
  final int coins;

  /// 申请过。
  final bool requested;

  /// UP 主同意了。
  final bool granted;

  /// UP 主接受申请。
  final bool open;
}

extension BiliDanmakuSend on BiliClient {
  /// 发一条弹幕，返回它的编号。
  Future<int> sendDanmaku({
    required int cid,
    required int aid,
    required String content,
    required int progressMs,
    DanmakuStyle style = const DanmakuStyle(),
    int? mode,
  }) async {
    final url = await signUrl('https://api.bilibili.com/x/v2/dm/post?web_location=1315873');
    try {
      final data = await postAction(url, {
        'type': '1',
        'oid': '$cid',
        'aid': '$aid',
        'msg': content,
        'progress': '$progressMs',
        'mode': '${mode ?? style.mode}',
        'fontsize': '${style.size}',
        'color': '${style.color}',
        'pool': '0',
        'rnd': '${DateTime.now().microsecondsSinceEpoch}',
        if (style.gradient) 'colorful': '$_colorfulVip',
      });
      return asInt(data['dmid']);
    } on BiliException catch (error) {
      throw BiliException(danmakuError(error.code) ?? error.message, error.code);
    }
  }

  Future<AdvancedPermission> advancedPermission(int cid) async {
    final body = await getJson('https://api.bilibili.com/x/dm/adv/state?cid=$cid&mode=sp');
    if (asInt(body['code']) == -101) throw BiliException(tr('请先登录 B 站账号'), -101);
    final data = body['data'] is Map ? body['data'] as Map : const {};
    final requested = data['hasBuy'] == true;
    return AdvancedPermission(
      coins: asInt(data['coins']),
      requested: requested,
      granted: requested && asInt(data['confirm']) == 1,
      open: data['accept'] == true,
    );
  }

  /// 花硬币申请；调用前必须让用户确认过数量。
  Future<void> requestAdvancedPermission(int cid) async {
    try {
      await postAction('https://api.bilibili.com/x/dm/adv/buy', {'cid': '$cid', 'mode': 'sp'});
    } on BiliException catch (error) {
      throw BiliException(switch (error.code) {
        -107 => tr('硬币不够'),
        36007 => tr('UP 主没有开放高级弹幕申请'),
        36009 => tr('已经申请过了，等 UP 主同意'),
        36010 => tr('已经有权限了'),
        _ => error.message,
      }, error.code);
    }
  }
}

/// 接口只给编号或很短的话，换成看得懂的；不认识的返回 null。
String? danmakuError(int code) => switch (code) {
  36701 => tr('弹幕里有 B 站不让发的内容，改一改再发'),
  36702 => tr('弹幕太长了，最多 {count} 个字', {'count': danmakuMaxLength}),
  36703 => tr('发得太快了，歇几秒再发'),
  36704 => tr('视频还没通过审核，暂时不能发弹幕'),
  36705 => tr('B 站账号等级不够，还不能发弹幕'),
  36706 => tr('B 站账号等级不够，还不能发顶部弹幕，换成滚动试试'),
  36707 => tr('B 站账号等级不够，还不能发底部弹幕，换成滚动试试'),
  36708 => tr('B 站账号等级不够，还不能发彩色弹幕，换成白色试试'),
  36709 => tr('还没有在这个视频发高级弹幕的权限'),
  36710 => tr('你的账号不能用这种样式，换成滚动、白色、标准字号试试'),
  36711 => tr('这个视频关闭了弹幕'),
  36712 => tr('1 级账号一条弹幕最多 20 个字'),
  36713 => tr('购买这个视频以后才能发弹幕'),
  36714 => tr('这个时间点不能发弹幕'),
  36715 => tr('今天发的弹幕太多了，明天再来'),
  36718 => tr('渐变彩色弹幕只有大会员能发'),
  -102 => tr('你的 B 站账号被封禁，暂时不能发'),
  _ => null,
};
