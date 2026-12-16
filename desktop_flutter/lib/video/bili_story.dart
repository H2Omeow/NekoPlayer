import 'dart:math' as math;

import 'bili_client.dart';

/// 互动视频。选项和剧情图来自接口，变量由本机维护：每选一次先执行选项上的动作，
/// 再按条件决定下一个节点里哪些选项看得见。
class StoryVariable {
  const StoryVariable({required this.id, required this.value, this.random = false, this.shown = false, this.name = ''});

  final String id;
  final num value;

  /// 随机变量：每次进入新节点重新取 1–100。
  final bool random;
  final bool shown;
  final String name;
}

class StoryChoice {
  const StoryChoice({
    required this.edgeId,
    required this.cid,
    required this.text,
    this.condition = '',
    this.action = '',
    this.isDefault = false,
    this.x = 0,
    this.y = 0,
    this.align = 0,
  });

  final int edgeId;
  final int cid;
  final String text;
  final String condition;
  final String action;
  final bool isDefault;

  /// 在画面上的位置，单位是 [StoryNode.width] × [StoryNode.height] 里的像素。
  final double x;
  final double y;

  /// 文字相对坐标点的方向：1 上、2 右、3 下、4 左；0 居中。
  final int align;
}

class StoryQuestion {
  const StoryQuestion({
    required this.choices,
    this.type = 1,
    this.startBeforeEndMs = 0,
    this.countdownMs = -1,
    this.pauseVideo = false,
    this.title = '',
  });

  final int type;

  /// 离片尾还有这么多毫秒时出现。
  final int startBeforeEndMs;

  /// 限时选择；不大于 0 表示一直等。
  final int countdownMs;
  final bool pauseVideo;
  final String title;
  final List<StoryChoice> choices;

  /// 没有要给人看的选项：片尾直接走默认分支。
  bool get silent => type == 0 || choices.every((choice) => choice.text.trim().isEmpty);

  /// 选项是否按坐标放在画面上。
  bool get positioned => type == 2 && choices.any((choice) => choice.x > 0 || choice.y > 0);
}

class StoryNode {
  const StoryNode({
    required this.edgeId,
    this.title = '',
    this.isLeaf = false,
    this.variables = const [],
    this.question,
    this.width = 0,
    this.height = 0,
  });

  final int edgeId;
  final String title;
  final bool isLeaf;
  final List<StoryVariable> variables;
  final StoryQuestion? question;
  final int width;
  final int height;

  bool get ending => isLeaf || question == null || question!.choices.isEmpty;
}

StoryNode parseStoryNode(Map data) {
  final edges = data['edges'] is Map ? data['edges'] as Map : const {};
  final dimension = edges['dimension'] is Map ? edges['dimension'] as Map : const {};
  final questions = edges['questions'] is List ? (edges['questions'] as List).whereType<Map>() : const <Map>[];
  final question = questions.firstOrNull;
  final variables = data['hidden_vars'];
  double number(Object? value) => value is num ? value.toDouble() : double.tryParse('$value') ?? 0;
  return StoryNode(
    edgeId: asInt(data['edge_id']),
    title: asText(data['title']),
    isLeaf: asInt(data['is_leaf']) == 1,
    variables: [
      if (variables is List)
        for (final item in variables.whereType<Map>())
          if (asText(item['id_v2']).isNotEmpty)
            StoryVariable(
              id: _variableName(asText(item['id_v2'])),
              value: number(item['value']),
              random: asInt(item['type']) == 2,
              shown: asInt(item['is_show']) == 1,
              name: asText(item['name']),
            ),
    ],
    width: asInt(dimension['width']),
    height: asInt(dimension['height']),
    question: question == null
        ? null
        : StoryQuestion(
            type: asInt(question['type']),
            startBeforeEndMs: asInt(question['start_time_r']),
            countdownMs: question['duration'] is num ? asInt(question['duration']) : -1,
            pauseVideo: asInt(question['pause_video']) == 1,
            title: asText(question['title']),
            choices: [
              if (question['choices'] is List)
                for (final choice in (question['choices'] as List).whereType<Map>())
                  if (asInt(choice['cid']) > 0)
                    StoryChoice(
                      edgeId: asInt(choice['id']),
                      cid: asInt(choice['cid']),
                      text: asText(choice['option']),
                      condition: asText(choice['condition']),
                      action: asText(choice['native_action']),
                      isDefault: asInt(choice['is_default']) == 1,
                      x: number(choice['x']),
                      y: number(choice['y']),
                      align: asInt(choice['text_align']),
                    ),
            ],
          ),
  );
}

String _variableName(String raw) => raw.startsWith(r'$') ? raw.substring(1) : raw;

class _Step {
  const _Step(this.node, this.cid, this.values);

  final StoryNode node;
  final int cid;
  final Map<String, num> values;
}

/// 正在进行的一轮互动视频：当前节点、变量，以及退回上一个选择用的足迹。
class StoryRun {
  StoryRun(this.node, this.cid, {math.Random? random}) : _random = random ?? math.Random() {
    _enter(node);
  }

  final math.Random _random;
  final _trail = <_Step>[];
  final _meta = <String, StoryVariable>{};
  StoryNode node;
  int cid;
  Map<String, num> values = {};

  bool get canGoBack => _trail.isNotEmpty;

  /// 当前节点里条件成立的选项。条件全都不成立时（剧情图写错了）退回全部选项，免得卡死。
  List<StoryChoice> get choices {
    final all = node.question?.choices ?? const <StoryChoice>[];
    final open = [
      for (final choice in all)
        if (storyCondition(choice.condition, values)) choice,
    ];
    return open.isEmpty ? all : open;
  }

  StoryChoice? get defaultChoice {
    final open = choices;
    return open.where((choice) => choice.isDefault).firstOrNull ?? open.firstOrNull;
  }

  /// 要显示在画面角落的变量，例如「好感度 3」。
  List<({String name, num value})> get shownValues => [
    for (final variable in _meta.values)
      if (variable.shown && variable.name.isNotEmpty)
        (name: variable.name, value: values[variable.id] ?? variable.value),
  ];

  /// 选中一项：先执行动作再进入 [next]。
  void advance(StoryChoice choice, StoryNode next) {
    _trail.add(_Step(node, cid, Map.of(values)));
    storyAction(choice.action, values);
    cid = choice.cid;
    _enter(next);
  }

  /// 回到上一个选择之前；变量也一起退回去。
  void back() {
    if (_trail.isEmpty) return;
    _restore(_trail.removeLast());
  }

  void restart() {
    if (_trail.isEmpty) {
      values = {};
      _enter(node);
      return;
    }
    final first = _trail.first;
    _trail.clear();
    _restore(first);
  }

  void _restore(_Step step) {
    node = step.node;
    cid = step.cid;
    values = Map.of(step.values);
  }

  void _enter(StoryNode next) {
    node = next;
    for (final variable in next.variables) {
      _meta[variable.id] = variable;
      values.putIfAbsent(variable.id, () => variable.value);
    }
    for (final variable in _meta.values) {
      if (variable.random) values[variable.id] = _random.nextInt(100) + 1;
    }
  }
}

/// 条件表达式，例如 `$a>=1 && $b==0`。空的或写错的当作成立，不能因为它让剧情走不下去。
bool storyCondition(String source, Map<String, num> values) {
  if (source.trim().isEmpty) return true;
  try {
    return _StoryParser(source, values).expression() != 0;
  } on FormatException {
    return true;
  }
}

/// 动作，例如 `$a=$a+1;$b=2`。写错的那一句跳过，其他照做。
void storyAction(String source, Map<String, num> values) {
  for (final statement in source.split(';')) {
    final match = RegExp(r'^\s*\$([A-Za-z0-9_]+)\s*=(?!=)(.+)$', dotAll: true).firstMatch(statement);
    if (match == null) continue;
    try {
      values[match.group(1)!] = _StoryParser(match.group(2)!, values).expression();
    } on FormatException {
      continue;
    }
  }
}

/// 只认四则运算、比较、`&& || !`、括号、数字和 `$变量` 的小解析器。真是 1，假是 0。
class _StoryParser {
  _StoryParser(String source, this.values) : tokens = _tokenize(source);

  final List<String> tokens;
  final Map<String, num> values;
  int at = 0;

  static final _token = RegExp(r'\s*(\$[A-Za-z0-9_]+|\d+(?:\.\d+)?|&&|\|\||[<>=!]=|[-+*/()<>!=])');

  static List<String> _tokenize(String source) {
    final out = <String>[];
    var offset = 0;
    final text = source.trimRight();
    while (offset < text.length) {
      final match = _token.matchAsPrefix(text, offset);
      if (match == null) throw const FormatException('unexpected character');
      out.add(match.group(1)!);
      offset = match.end;
    }
    // 防止极端长的表达式把递归撑爆
    if (out.length > 400) throw const FormatException('expression too long');
    return out;
  }

  num expression() {
    final value = _or();
    if (at != tokens.length) throw const FormatException('trailing tokens');
    return _finite(value);
  }

  num _finite(num value) => value.isFinite ? value : throw const FormatException('not a number');

  bool _take(String token) {
    if (at >= tokens.length || tokens[at] != token) return false;
    at++;
    return true;
  }

  num _bool(bool value) => value ? 1 : 0;

  num _or() {
    var left = _and();
    while (_take('||')) {
      final right = _and();
      left = _bool(left != 0 || right != 0);
    }
    return left;
  }

  num _and() {
    var left = _compare();
    while (_take('&&')) {
      final right = _compare();
      left = _bool(left != 0 && right != 0);
    }
    return left;
  }

  num _compare() {
    var left = _sum();
    while (true) {
      if (_take('>=')) {
        left = _bool(left >= _sum());
      } else if (_take('<=')) {
        left = _bool(left <= _sum());
      } else if (_take('==') || _take('=')) {
        left = _bool(left == _sum());
      } else if (_take('!=')) {
        left = _bool(left != _sum());
      } else if (_take('>')) {
        left = _bool(left > _sum());
      } else if (_take('<')) {
        left = _bool(left < _sum());
      } else {
        return left;
      }
    }
  }

  num _sum() {
    var left = _product();
    while (true) {
      if (_take('+')) {
        left += _product();
      } else if (_take('-')) {
        left -= _product();
      } else {
        return left;
      }
    }
  }

  num _product() {
    var left = _unary();
    while (true) {
      if (_take('*')) {
        left *= _unary();
      } else if (_take('/')) {
        left = _finite(left / _unary());
      } else {
        return left;
      }
    }
  }

  num _unary() {
    if (_take('!')) return _bool(_unary() == 0);
    if (_take('-')) return -_unary();
    if (_take('+')) return _unary();
    if (_take('(')) {
      final value = _or();
      if (!_take(')')) throw const FormatException('missing )');
      return value;
    }
    if (at >= tokens.length) throw const FormatException('unexpected end');
    final token = tokens[at++];
    if (token.startsWith(r'$')) return values[token.substring(1)] ?? 0;
    return num.tryParse(token) ?? (throw const FormatException('unexpected token'));
  }
}
