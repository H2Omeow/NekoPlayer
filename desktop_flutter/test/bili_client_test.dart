import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/video/bili_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('wbiQuery', () {
    test('sorts keys and encodes spaces as %20, not +', () {
      final query = wbiQuery({'keyword': 'lofi hip hop', 'page': '1', 'wts': '1700000000'});
      expect(query, 'keyword=lofi%20hip%20hop&page=1&wts=1700000000');
    });

    test("strips !'()* from values before encoding", () {
      final query = wbiQuery({'keyword': "rock'n(roll)!*"});
      expect(query, 'keyword=rocknroll');
    });

    test('percent-encodes non-ASCII as UTF-8', () {
      expect(wbiQuery({'keyword': '音乐'}), 'keyword=%E9%9F%B3%E4%B9%90');
    });
  });

  group('BiliSession.importCookie', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('drops a pasted "Cookie:" header prefix', () async {
      final session = BiliSession.instance;
      await session.importCookie('Cookie: SESSDATA=abc; bili_jct=token; DedeUserID=42');
      expect(session.cookieValue('SESSDATA'), 'abc');
      expect(session.csrf, 'token');
      expect(session.account.mid, 42);
      expect(session.cookieHeader.toLowerCase().contains('cookie:'), isFalse);
    });

    test('accepts newline separated cookies', () async {
      final session = BiliSession.instance;
      await session.importCookie('SESSDATA=abc\nbili_jct=token');
      expect(session.cookieValue('SESSDATA'), 'abc');
      expect(session.csrf, 'token');
    });
  });

  test('BiliException marks login problems', () {
    expect(const BiliException('x', -101).needsLogin, isTrue);
    expect(const BiliException('x', -111).needsLogin, isTrue);
    expect(const BiliException('x', 65006).needsLogin, isFalse);
  });
}
