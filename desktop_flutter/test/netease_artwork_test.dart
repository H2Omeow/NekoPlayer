import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/data/account_music_repository.dart';
import 'package:nekoplayer_desktop/data/native_music_catalog.dart';
import 'package:nekoplayer_desktop/domain/online_music.dart';

void main() {
  const cdnCover =
      'https://p1.music.126.net/iAwVf8ag_45csIUuh1wSZg==/109951168912558470.jpg';

  test('NetEase search uses an exact string picture ID', () async {
    final catalog = NativeMusicCatalog(
      initializeSessions: false,
      transport: (_) async => {
        'code': 200,
        'result': {
          'songs': [
            {
              'id': 347230,
              'name': 'Track',
              'album': {
                'picUrl': '',
                'picId': 109951168912558464,
                'picId_str': '109951168912558470',
              },
            },
          ],
        },
      },
    );
    final page = await catalog.search(MusicProvider.netease, 'Track', 1);
    expect(page.songs.single.artwork, cdnCover);
  });

  test('NetEase library handles both detail response formats', () {
    String artwork(String field, Map<String, dynamic> album) =>
        AccountMusicRepository.neteaseSong({
          'id': 347230,
          'name': 'Track',
          field: album,
        })!.artwork;

    expect(artwork('al', {'pic_str': '109951168912558470'}), cdnCover);
    expect(artwork('album', {'picId': 0, 'pic': 109951168912558470}), cdnCover);
    expect(
      artwork('album', {
        'picUrl': ' ',
        'blurPicUrl': '//p2.music.126.net/example/cover.jpg?param=300y300',
        'picId': 109951168912558470,
      }),
      'https://p2.music.126.net/example/cover.jpg?param=300y300',
    );
    expect(
      artwork('al', {
        'picUrl': 'http://p2.music.126.net/example/cover.jpg',
        'pic_str': '109951168912558470',
      }),
      'https://p2.music.126.net/example/cover.jpg',
    );
    expect(
      artwork('al', {
        'picUrl': 'file:///cover.jpg',
        'blurPicUrl': 'https://user@p2.music.126.net/cover.jpg',
        'picId': 0,
        'pic_str': '-1',
        'pic': '0x123',
      }),
      isEmpty,
    );
  });
}
