import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/deep_links.dart';

void main() {
  test('parses share links from the web and the custom scheme', () {
    final web = AppDeepLink.parse(
      Uri.parse('https://player.nekoh2o.top/s/abcdefghijklmnop1234'),
    );
    expect(web?.shareToken, 'abcdefghijklmnop1234');

    final custom = AppDeepLink.parse(
      Uri.parse('nekoplayer://share?token=abcdefghijklmnop1234'),
    );
    expect(custom?.shareToken, 'abcdefghijklmnop1234');
  });

  test('parses chat and user links', () {
    expect(
      AppDeepLink.parse(Uri.parse('nekoplayer://chat?peer=user-aaaaaa'))?.chatPeer,
      'user-aaaaaa',
    );
    expect(
      AppDeepLink.parse(Uri.parse('nekoplayer://user?id=user-bbbbbb'))?.userId,
      'user-bbbbbb',
    );
  });

  test('rejects foreign hosts, unknown schemes and malformed tokens', () {
    expect(AppDeepLink.parse(Uri.parse('https://evil.test/s/abcdefghijklmnop1234')), isNull);
    expect(AppDeepLink.parse(Uri.parse('https://player.nekoh2o.top/s/short')), isNull);
    expect(AppDeepLink.parse(Uri.parse('nekoplayer://share?token=bad token')), isNull);
    expect(AppDeepLink.parse(Uri.parse('nekoplayer://unknown?id=1')), isNull);
    expect(AppDeepLink.parse(Uri.parse('https://player.nekoh2o.top/user?id=1')), isNull);
  });

  group('第二次启动', () {
    const link = 'nekoplayer://chat?peer=user-aaaaaa';
    late int port;
    var shown = 0;

    setUp(() async {
      shown = 0;
      final free = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      port = free.port;
      await free.close();
    });

    Future<DeepLinkRouter> first([List<String> arguments = const []]) async {
      final router = (await DeepLinkRouter.start(arguments, port: port))!;
      addTearDown(router.dispose);
      return router..onShow = () => shown++;
    }

    test('窗口已经开着：把它显示出来，自己退出', () async {
      final router = await first();
      expect(router.portTaken, isFalse);
      expect(await DeepLinkRouter.start([], port: port), isNull);
      expect(shown, 1);
      expect(router.link, isNull);
    });

    test('带着链接：链接交过去，窗口也显示出来', () async {
      final router = await first();
      expect(await DeepLinkRouter.start([link], port: port), isNull);
      expect(shown, 1);
      expect(router.link?.chatPeer, 'user-aaaaaa');
    });

    test('自己就是第一个：链接留给自己打开', () async {
      final router = await first([link]);
      expect(router.link?.chatPeer, 'user-aaaaaa');
      expect(shown, 0);
    });

    test('旧版本只发来一行链接也认', () async {
      final router = await first();
      final socket = await Socket.connect(InternetAddress.loopbackIPv4, port);
      socket.write(link);
      await socket.flush();
      socket.destroy();
      for (var i = 0; i < 250 && shown == 0; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(router.link?.chatPeer, 'user-aaaaaa');
      expect(shown, 1);
    });

    test('网页发来的请求不理', () async {
      final router = await first();
      final socket = await Socket.connect(InternetAddress.loopbackIPv4, port);
      socket.write('POST / HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\nshow\n$link\n');
      await socket.flush();
      unawaited(socket.close());
      expect(await utf8.decoder.bind(socket).join(), isEmpty);
      expect(router.link, isNull);
      expect(shown, 0);
    });

    test('端口上的东西不按约定回应：不擅自退出，交给用户决定', () async {
      final other = await ServerSocket.bind(InternetAddress.loopbackIPv4, port);
      addTearDown(other.close);
      other.listen((socket) => socket.listen((_) {}, onDone: socket.destroy));
      final router = (await DeepLinkRouter.start([link], port: port))!;
      addTearDown(router.dispose);
      expect(router.portTaken, isTrue);
      expect(router.link?.chatPeer, 'user-aaaaaa');
    });
  });
}
