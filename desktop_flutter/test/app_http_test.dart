import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/data/app_http.dart';

void main() {
  test('requests carry the app name instead of the default Dart one', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final seen = <String?>[];
    server.listen((request) {
      seen.add(request.headers.value(HttpHeaders.userAgentHeader));
      request.response.close();
    });
    final address = Uri.parse('http://127.0.0.1:${server.port}/');
    await HttpOverrides.runWithHttpOverrides(() async {
      final client = HttpClient();
      await (await (await client.getUrl(address)).close()).drain<void>();
      final own = await client.getUrl(address);
      own.headers.set(HttpHeaders.userAgentHeader, 'Mozilla/5.0');
      await (await own.close()).drain<void>();
      client.close();
    }, AppHttpOverrides());
    expect(seen, [matches(RegExp(r'^NekoPlayer/\d+\.\d+\.\d+(-fix(\.\d+)?)?$')), 'Mozilla/5.0']);
  });

  test('only NetEase covers without a size are shrunk', () {
    String sized(String url) => sizedArtwork(Uri.parse(url), 160);
    expect(sized('https://p1.music.126.net/a==/1.jpg'), 'https://p1.music.126.net/a==/1.jpg?param=160y160');
    expect(sized('https://p2.music.126.net/a==/1.jpg?param=300y300'), 'https://p2.music.126.net/a==/1.jpg?param=300y300');
    expect(sized('https://imge.kugou.com/1.jpg'), 'https://imge.kugou.com/1.jpg');
  });
}
