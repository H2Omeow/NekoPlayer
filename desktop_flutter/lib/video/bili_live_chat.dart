import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import 'bili_client.dart';
import 'bili_live.dart';

// ==================== 数据包 ====================

typedef LiveFrame = ({int op, Uint8List body});

/// 直播弹幕的数据包：16 字节的头（大端：总长 4、头长 2、版本 2、操作 4、序号 4）加正文。
/// 版本 2 的正文是 zlib 压缩的，解开又是一串完整的包。
abstract final class LivePacket {
  static const heartbeat = 2;
  static const heartbeatReply = 3;
  static const message = 5;
  static const auth = 7;
  static const authReply = 8;

  static const _header = 16;

  /// 一个包解开后不会有这么大；超过的当坏数据，不能把内存吃光。
  static const _maxInflated = 8 * 1024 * 1024;

  static Uint8List encode(int op, [List<int> body = const []]) {
    final out = Uint8List(_header + body.length);
    ByteData.sublistView(out)
      ..setUint32(0, out.length)
      ..setUint16(4, _header)
      ..setUint16(6, 1)
      ..setUint32(8, op)
      ..setUint32(12, 1);
    out.setAll(_header, body);
    return out;
  }

  /// 坏掉的包丢掉，前面解出来的照常用。
  static List<LiveFrame> decode(Uint8List bytes) {
    final out = <LiveFrame>[];
    _decode(bytes, out, 0);
    return out;
  }

  static void _decode(Uint8List bytes, List<LiveFrame> out, int depth) {
    final data = ByteData.sublistView(bytes);
    var at = 0;
    while (at + _header <= bytes.length) {
      final total = data.getUint32(at);
      final head = data.getUint16(at + 4);
      final version = data.getUint16(at + 6);
      final op = data.getUint32(at + 8);
      if (head < _header || total < head || total > bytes.length - at) return;
      final body = Uint8List.sublistView(bytes, at + head, at + total);
      if (version == 2) {
        final inflated = depth < 3 ? _inflate(body) : null;
        if (inflated != null) _decode(inflated, out, depth + 1);
      } else if (version != 3) {
        // 版本 3 是另一种压缩，进房时说好了不要
        out.add((op: op, body: body));
      }
      at += total;
    }
  }

  static Uint8List? _inflate(Uint8List body) {
    final sink = _LimitedSink(_maxInflated);
    try {
      final input = zlib.decoder.startChunkedConversion(sink);
      for (var at = 0; at < body.length; at += 16384) {
        input.add(Uint8List.sublistView(body, at, min(at + 16384, body.length)));
      }
      input.close();
      return sink.bytes.takeBytes();
    } on FormatException {
      return null;
    }
  }
}

class _LimitedSink implements Sink<List<int>> {
  _LimitedSink(this.limit);

  final int limit;
  final bytes = BytesBuilder(copy: false);

  @override
  void add(List<int> data) {
    if (bytes.length + data.length > limit) throw const FormatException('too large');
    bytes.add(data);
  }

  @override
  void close() {}
}

// ==================== 消息 ====================

sealed class LiveEvent {
  const LiveEvent();
}

class LiveDanmaku extends LiveEvent {
  const LiveDanmaku({
    required this.name,
    required this.text,
    this.uid = 0,
    this.color = 0xFFFFFF,
    this.mode = 1,
    this.fontSize = 25,
    this.emote = '',
    this.admin = false,
    this.guardLevel = 0,
  });

  final int uid;
  final String name;
  final String text;
  final int color;
  final int mode;
  final int fontSize;

  /// 整条就是一张表情图时的地址。
  final String emote;
  final bool admin;
  final int guardLevel;
}

/// 醒目留言。
class LiveSuperChat extends LiveEvent {
  const LiveSuperChat({
    required this.id,
    required this.name,
    required this.text,
    this.uid = 0,
    this.face = '',
    this.price = 0,
    this.endsAt = 0,
  });

  final int id;
  final int uid;
  final String name;
  final String face;
  final int price;
  final String text;

  /// 到什么时候不再置顶，秒。
  final int endsAt;
}

class LiveSuperChatRemoved extends LiveEvent {
  const LiveSuperChatRemoved(this.ids);
  final List<int> ids;
}

class LiveGift extends LiveEvent {
  const LiveGift(this.name, this.gift, this.count);
  final String name;
  final String gift;
  final int count;
}

class LiveEnter extends LiveEvent {
  const LiveEnter(this.name);
  final String name;
}

/// 开通大航海。
class LiveGuard extends LiveEvent {
  const LiveGuard(this.name, this.gift);
  final String name;
  final String gift;
}

class LiveWatched extends LiveEvent {
  const LiveWatched(this.text);
  final String text;
}

class LiveOnline extends LiveEvent {
  const LiveOnline(this.count);
  final int count;
}

class LiveLikes extends LiveEvent {
  const LiveLikes(this.count);
  final int count;
}

class LiveRoomChanged extends LiveEvent {
  const LiveRoomChanged(this.title, this.parentArea, this.area);
  final String title;
  final String parentArea;
  final String area;
}

class LiveStarted extends LiveEvent {
  const LiveStarted();
}

/// 下播；[round] 是接着放轮播。
class LiveStopped extends LiveEvent {
  const LiveStopped({required this.round});
  final bool round;
}

/// 超管警告、切断。
class LiveNotice extends LiveEvent {
  const LiveNotice(this.text, {required this.cut});
  final String text;
  final bool cut;
}

LiveSuperChat? parseSuperChat(Object? data) {
  final id = digInt(data, 'id');
  if (id == 0) return null;
  return LiveSuperChat(
    id: id,
    uid: digInt(data, 'uid'),
    name: digText(data, 'user_info.uname'),
    face: normalizeUrl(digText(data, 'user_info.face')),
    price: digInt(data, 'price'),
    text: digText(data, 'message'),
    endsAt: digInt(data, 'end_time'),
  );
}

/// 一条消息；不认识或用不上的返回 null。
LiveEvent? parseLiveMessage(List<int> body) {
  final Object? root;
  try {
    root = jsonDecode(utf8.decode(body, allowMalformed: true));
  } on FormatException {
    return null;
  }
  final data = dig(root, 'data');
  // 有时会在后面多带一截，如 DANMU_MSG:4:0:2:2:2:0
  switch (digText(root, 'cmd').split(':').first) {
    case 'DANMU_MSG':
      return _danmaku(root);
    case 'SUPER_CHAT_MESSAGE':
      return parseSuperChat(data);
    case 'SUPER_CHAT_MESSAGE_DELETE':
      return LiveSuperChatRemoved([for (final id in digList(data, 'ids')) asInt(id)]);
    case 'SEND_GIFT':
      return LiveGift(digText(data, 'uname'), digText(data, 'giftName'), max(1, digInt(data, 'num')));
    case 'SEND_GIFT_V2':
      final gift = _proto(data);
      final info = gift?.message(10);
      final name = info?.text(2) ?? '';
      return name.isEmpty ? null : LiveGift(gift!.text(2), name, max(1, info!.number(3)));
    case 'INTERACT_WORD':
      return digInt(data, 'msg_type') == 1 ? _enter(digText(data, 'uname')) : null;
    case 'INTERACT_WORD_V2':
      final word = _proto(data);
      return word != null && word.number(5) == 1 ? _enter(word.text(2)) : null;
    case 'GUARD_BUY':
      return LiveGuard(digText(data, 'username'), digText(data, 'gift_name'));
    case 'WATCHED_CHANGE':
      return LiveWatched(digText(data, 'text_large'));
    case 'ONLINE_RANK_COUNT':
      final online = digInt(data, 'online_count');
      return LiveOnline(online > 0 ? online : digInt(data, 'count'));
    case 'LIKE_INFO_V3_UPDATE':
      return LiveLikes(digInt(data, 'click_count'));
    case 'ROOM_CHANGE':
      return LiveRoomChanged(digText(data, 'title'), digText(data, 'parent_area_name'), digText(data, 'area_name'));
    case 'LIVE':
      return const LiveStarted();
    case 'PREPARING':
      return LiveStopped(round: digInt(root, 'round') == 1);
    case 'WARNING':
      return LiveNotice(digText(root, 'msg'), cut: false);
    case 'CUT_OFF':
      return LiveNotice(digText(root, 'msg'), cut: true);
  }
  return null;
}

LiveEnter? _enter(String name) => name.isEmpty ? null : LiveEnter(name);

LiveDanmaku? _danmaku(Object? root) {
  final text = digText(root, 'info.1');
  if (text.trim().isEmpty || dig(root, 'info.0') is! List) return null;
  final mode = digInt(root, 'info.0.1');
  final size = digInt(root, 'info.0.2');
  return LiveDanmaku(
    uid: digInt(root, 'info.2.0'),
    name: digText(root, 'info.2.1'),
    text: text,
    color: digInt(root, 'info.0.3') & 0xFFFFFF,
    mode: mode >= 1 && mode <= 6 ? mode : 1,
    fontSize: size > 0 ? size : 25,
    emote: normalizeUrl(digText(root, 'info.0.13.url')),
    admin: digInt(root, 'info.2.2') == 1,
    guardLevel: digInt(root, 'info.7'),
  );
}

LiveProto? _proto(Object? data) {
  try {
    return LiveProto.parse(base64.decode(digText(data, 'pb')));
  } on FormatException {
    return null;
  }
}

/// 只取要用的几个字段，每个编号留第一次出现的。
class LiveProto {
  LiveProto._(this._numbers, this._blocks);

  factory LiveProto.parse(Uint8List bytes) {
    final numbers = <int, int>{};
    final blocks = <int, Uint8List>{};
    var at = 0;
    int varint() {
      var value = 0;
      for (var shift = 0; at < bytes.length && shift < 64; shift += 7) {
        final byte = bytes[at++];
        value |= (byte & 0x7F) << shift;
        if (byte & 0x80 == 0) break;
      }
      return value;
    }

    parsing:
    while (at < bytes.length) {
      final tag = varint();
      final field = tag >>> 3;
      switch (tag & 7) {
        case 0:
          final value = varint();
          numbers.putIfAbsent(field, () => value);
        case 1:
          at += 8;
        case 2:
          final size = varint();
          if (size < 0 || size > bytes.length - at) break parsing;
          final block = Uint8List.sublistView(bytes, at, at + size);
          blocks.putIfAbsent(field, () => block);
          at += size;
        case 5:
          at += 4;
        default:
          break parsing;
      }
    }
    return LiveProto._(numbers, blocks);
  }

  final Map<int, int> _numbers;
  final Map<int, Uint8List> _blocks;

  int number(int field) => _numbers[field] ?? 0;
  String text(int field) => utf8.decode(_blocks[field] ?? const [], allowMalformed: true);
  LiveProto? message(int field) => switch (_blocks[field]) {
    final block? => LiveProto.parse(block),
    null => null,
  };
}

// ==================== 长连接 ====================

@immutable
class LiveChatServer {
  const LiveChatServer({required this.token, required this.urls, this.uid = 0, this.buvid = ''});

  final String token;
  final List<String> urls;
  final int uid;
  final String buvid;
}

/// 直播间的消息长连接：进房、心跳、断了自己重连。
/// 攒 [flushEvery] 一批再交给 [onEvents]，弹幕再密界面也只跟着刷新几次。
class LiveChat {
  LiveChat({
    required this.roomId,
    required this.server,
    required this.onConnected,
    required this.onEvents,
    this.connect = _connect,
    this.heartbeat = const Duration(seconds: 30),
    this.silence = const Duration(seconds: 70),
  });

  final int roomId;
  final Future<LiveChatServer> Function() server;
  final ValueChanged<bool> onConnected;
  final ValueChanged<List<LiveEvent>> onEvents;
  final Future<WebSocket> Function(String url) connect;
  final Duration heartbeat;

  /// 心跳都有回应，这么久没声音就是断了。
  final Duration silence;

  static const flushEvery = Duration(milliseconds: 200);
  static const maxPending = 200;

  static Future<WebSocket> _connect(String url) => WebSocket.connect(
    url,
    headers: {'User-Agent': biliUserAgent, 'Origin': 'https://live.bilibili.com'},
  ).timeout(const Duration(seconds: 12));

  final _pending = <LiveEvent>[];
  final _random = Random();
  Timer? _flush;
  WebSocket? _socket;
  Completer<void>? _pause;
  bool _running = false;

  void start() {
    if (_running) return;
    _running = true;
    unawaited(_run());
  }

  void stop() {
    _running = false;
    _flush?.cancel();
    _flush = null;
    _pending.clear();
    if (_pause case final waiting? when !waiting.isCompleted) waiting.complete();
    unawaited(_socket?.close());
    _socket = null;
  }

  /// 等一会儿，[stop] 之后马上醒来。
  Future<void> _wait(Duration time) async {
    final done = _pause = Completer<void>();
    final timer = Timer(time, () {
      if (!done.isCompleted) done.complete();
    });
    await done.future;
    timer.cancel();
  }

  Future<void> _run() async {
    var failures = 0;
    while (_running) {
      LiveChatServer? target;
      try {
        target = await server();
      } catch (_) {
        // 和连不上一样，等会儿再问
      }
      if (target == null || target.urls.isEmpty) failures++;
      for (final url in target?.urls ?? const <String>[]) {
        if (!_running) return;
        final entered = await _stay(url, target!);
        if (!_running) return;
        onConnected(false);
        if (entered) {
          failures = 0;
          // 进去过又断的，重新问一次地址和口令再连
          break;
        }
        failures++;
        await _wait(const Duration(milliseconds: 500));
      }
      if (_running) await _wait(retryDelay(failures) + Duration(milliseconds: _random.nextInt(500)));
    }
  }

  /// 第一次断开马上重连，之后越等越久，最多半分钟。
  static Duration retryDelay(int failures) =>
      failures <= 0 ? const Duration(milliseconds: 500) : Duration(seconds: min(30, 1 << min(failures, 5)));

  /// 连上 [url] 并一直待到断开；返回有没有进过房间。
  Future<bool> _stay(String url, LiveChatServer target) async {
    final WebSocket socket;
    try {
      socket = await connect(url);
    } catch (_) {
      return false;
    }
    if (!_running) {
      unawaited(socket.close());
      return false;
    }
    _socket = socket;
    var entered = false;
    final heard = Stopwatch()..start();
    Timer? beating;
    // 进不去房间的话不用一直等
    final patience = Timer(const Duration(seconds: 15), () {
      if (!entered) unawaited(socket.close());
    });
    void beat() => socket.add(LivePacket.encode(LivePacket.heartbeat));
    try {
      socket.add(LivePacket.encode(LivePacket.auth, utf8.encode(jsonEncode({
        'uid': target.uid,
        'roomid': roomId,
        'protover': 2,
        'platform': 'web',
        'type': 2,
        'key': target.token,
        if (target.buvid.isNotEmpty) 'buvid': target.buvid,
      }))));
      await for (final data in socket) {
        if (!_running) break;
        if (data is! List<int>) continue;
        heard.reset();
        for (final frame in LivePacket.decode(data is Uint8List ? data : Uint8List.fromList(data))) {
          if (frame.op == LivePacket.message) {
            if (parseLiveMessage(frame.body) case final event?) queue(event);
          } else if (frame.op == LivePacket.authReply && !entered) {
            if (!_accepted(frame.body)) return false;
            entered = true;
            onConnected(true);
            beat();
            beating = Timer.periodic(heartbeat, (_) {
              if (heard.elapsed > silence) {
                // 对方已经没了，正常关闭要等它回应，等不到也算断开
                beating?.cancel();
                unawaited(socket.close());
              } else {
                beat();
              }
            });
          }
        }
      }
    } catch (_) {
      // 断开的原因不重要，接着重连
    } finally {
      patience.cancel();
      beating?.cancel();
      if (_socket == socket) _socket = null;
      unawaited(socket.close());
    }
    return entered;
  }

  static bool _accepted(Uint8List body) {
    try {
      return digInt(jsonDecode(utf8.decode(body)), 'code') == 0;
    } on FormatException {
      return false;
    }
  }

  @visibleForTesting
  void queue(LiveEvent event) {
    if (_pending.length >= maxPending) {
      // 挤不下时先丢进场和礼物，弹幕也只留最新的
      var at = _pending.indexWhere((item) => item is LiveEnter || item is LiveGift);
      if (at < 0) at = _pending.indexWhere((item) => item is LiveDanmaku);
      _pending.removeAt(max(0, at));
    }
    _pending.add(event);
    _flush ??= Timer(flushEvery, () {
      _flush = null;
      final batch = List.of(_pending);
      _pending.clear();
      if (_running && batch.isNotEmpty) onEvents(batch);
    });
  }
}
