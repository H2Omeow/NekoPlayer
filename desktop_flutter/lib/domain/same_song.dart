final _brackets = RegExp(r'[(（][^()（）]*[)）]|[\[【][^\[\]【】]*[\]】]');
final _marks = RegExp(r'[^\p{L}\p{N}]', unicode: true);
const _versions = [
  'live', '现场', 'remix', 'dj', '伴奏', 'instrumental', 'cover', '翻唱', '翻自', 'demo', //
  '旧版', '加速', '降调', '慢速', '纯音乐', '钢琴', 'acoustic',
];

String _plain(String text) => text.toLowerCase().replaceAll(_marks, '');

/// 括号里写的是哪个版本；时间对不上的版本不能共用歌词。
String _version(String title) {
  final notes = _brackets.allMatches(title).map((match) => match[0]!.toLowerCase()).join(' ');
  return _versions.where(notes.contains).join('|');
}

/// 两个平台上的是不是同一首歌、同一个版本。安卓端 `SameSong.kt` 是一样的规则。
bool sameSong(String title, String artist, String otherTitle, String otherArtist) {
  final name = _plain(title.replaceAll(_brackets, ''));
  if (name.isEmpty || name != _plain(otherTitle.replaceAll(_brackets, ''))) return false;
  if (_version(title) != _version(otherTitle)) return false;
  final left = _plain(artist), right = _plain(otherArtist);
  return left.isNotEmpty && right.isNotEmpty && (left.contains(right) || right.contains(left));
}
