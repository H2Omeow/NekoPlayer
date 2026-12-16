import 'bili_client.dart';

/// 一条搜索推荐。[parts] 是显示用的分段，`hit` 的部分是和输入匹配上的。
class BiliSuggestion {
  const BiliSuggestion({required this.value, required this.parts});

  final String value;
  final List<({String text, bool hit})> parts;
}

class BiliSuggestApi {
  const BiliSuggestApi(this.client);

  final BiliClient client;

  Future<List<BiliSuggestion>> call(String term) async {
    final word = term.trim();
    if (word.isEmpty) return const [];
    return parseSuggestions(
      await client.getJson(
        'https://s.search.bilibili.com/main/suggest?term=${Uri.encodeQueryComponent(word)}&main_ver=v1',
      ),
    );
  }
}

/// 没有推荐时 `result` 会变成空数组或者干脆缺失。
List<BiliSuggestion> parseSuggestions(Map<String, dynamic> body) {
  final result = body['result'];
  final tags = result is Map ? result['tag'] : null;
  if (tags is! List) return const [];
  return [
    for (final tag in tags.whereType<Map>())
      if (asText(tag['value']).isNotEmpty)
        BiliSuggestion(value: asText(tag['value']), parts: suggestionParts(asText(tag['name']), asText(tag['value']))),
  ];
}

/// 把带 `<em>` 标签的推荐词拆成分段；没有标签时整段不高亮。
List<({String text, bool hit})> suggestionParts(String name, String fallback) {
  final parts = <({String text, bool hit})>[];
  void add(String raw, bool hit) {
    final text = cleanTitle(raw);
    if (text.isNotEmpty) parts.add((text: text, hit: hit));
  }

  var start = 0;
  for (final match in RegExp(r'<em[^>]*>(.*?)</em>').allMatches(name)) {
    add(name.substring(start, match.start), false);
    add(match.group(1)!, true);
    start = match.end;
  }
  add(name.substring(start), false);
  return parts.isEmpty ? [(text: fallback, hit: false)] : parts;
}
