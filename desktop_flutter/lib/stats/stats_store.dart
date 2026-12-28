import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as paths;

import '../diagnostics/crash_log.dart';
import 'stats_data.dart';

/// 听歌和看视频的记录，只存在这台电脑上。
///
/// 最近两个月一条一条地记在 `2026-12.log` 里，每次只在末尾加一行：写得少，断电最多坏最后一行，读的时候跳过去。
/// 再早的月份按天汇总成 `2026-10.json`，一年也就一两兆。同一个月两个都在时以汇总的为准（汇总完还没来得及删原来的）。
/// 安卓端的 StatsStore.kt 是同一种格式，只是「点一下接着放」存的东西不一样。
class StatsStore {
  StatsStore(this.directory, {DateTime Function()? now}) : _now = now ?? DateTime.now;

  final Directory directory;
  final DateTime Function() _now;

  /// 这个月已经写过的名字，不再重复写。
  final _named = <String, String>{};
  String _openMonth = '';

  /// 读写都排队，一个做完再做下一个。
  Future<void> _tail = Future.value();

  Future<T> _queue<T>(Future<T> Function() work) {
    final result = _tail.then((_) => work());
    _tail = result.then<void>((_) {}, onError: (_) {});
    return result;
  }

  File _file(String name) => File(paths.join(directory.path, name));

  /// 等前面的都写完。
  Future<void> get settled => _tail;

  /// 从什么时候开始记的；还没有记录是 null。
  Future<DateTime?> since() => _queue(() async {
    try {
      return DateTime.fromMillisecondsSinceEpoch(int.parse((await _file('since').readAsString()).trim()));
    } catch (_) {
      return null;
    }
  });

  /// 从现在开始记。
  Future<void> begin() => _queue(_begin);

  Future<void> _begin() async {
    await directory.create(recursive: true);
    final file = _file('since');
    if (!await file.exists()) await file.writeAsString('${_now().millisecondsSinceEpoch}');
  }

  Future<void> add(StatItem item, DateTime start, int seconds, int plays, int finished) => _queue(() async {
    final month = _monthOf(StatDates.of(start));
    // 时间被调回了很久以前：那个月已经汇总过，不再动它
    if (await _file('$month.json').exists()) return;
    await _begin();
    final file = _file('$month.log');
    if (month != _openMonth) {
      _named.clear();
      if (await file.exists()) {
        final data = StatsData();
        readLog(await file.readAsBytes(), data);
        for (final item in data.items.values) {
          _named[item.key] = jsonEncode(item);
        }
      }
      _openMonth = month;
      try {
        await _compact();
      } catch (error, stack) {
        CrashLog.error('stats', 'compact failed', error: error, stack: stack);
      }
    }
    final text = StringBuffer();
    // 上次没写完整的一行后面要另起一行
    if (!await _endsCleanly(file)) text.write('\n');
    final described = jsonEncode(item);
    if (_named[item.key] != described) {
      text.writeln(described);
      _named[item.key] = described;
    }
    text.writeln(
      jsonEncode({
        't': start.millisecondsSinceEpoch ~/ 1000,
        'd': seconds,
        'k': item.key,
        if (plays != 0) 'p': plays,
        if (finished != 0) 'f': finished,
      }),
    );
    await file.writeAsString(text.toString(), mode: FileMode.append);
  });

  /// [from] 到 [to] 这些天的记录，两头都算；[work] 在后台把它算成要的样子。
  Future<R> read<R>(R Function(StatsData data) work, {int from = 0, int to = 99999999}) {
    final path = directory.path;
    return _queue(() => _inBackground(path, from, to, work));
  }

  // 单独一个函数，免得把整个对象一起带到后台去
  static Future<R> _inBackground<R>(String path, int from, int to, R Function(StatsData data) work) =>
      Isolate.run(() => work(readAll(path, from: from, to: to)));

  /// 最早有记录的那天。
  Future<int?> oldest() {
    final path = directory.path;
    return _queue(() => _oldest(path));
  }

  static Future<int?> _oldest(String path) => Isolate.run(() {
    for (final month in _months(path)) {
      final from = int.parse(month.replaceAll('-', '')) * 100;
      final days = readAll(path, from: from, to: from + 31).days.keys;
      if (days.isNotEmpty) return days.reduce((a, b) => a < b ? a : b);
    }
    return null;
  });

  Future<void> clear() => _queue(() async {
    _named.clear();
    _openMonth = '';
    if (await directory.exists()) await directory.delete(recursive: true);
  });

  static final _monthFile = RegExp(r'^\d{4}-\d{2}\.(log|json)$');
  static String _monthOf(int date) => '${'${date ~/ 10000}'.padLeft(4, '0')}-${'${date ~/ 100 % 100}'.padLeft(2, '0')}';

  static List<String> _months(String path) {
    final directory = Directory(path);
    if (!directory.existsSync()) return const [];
    final names = {
      for (final entry in directory.listSync())
        if (_monthFile.hasMatch(paths.basename(entry.path))) paths.basename(entry.path).substring(0, 7),
    };
    return names.toList()..sort();
  }

  static StatsData readAll(String path, {int from = 0, int to = 99999999}) {
    final data = StatsData();
    for (final month in _months(path)) {
      final number = int.parse(month.replaceAll('-', ''));
      if (number < from ~/ 100 || number > to ~/ 100) continue;
      final saved = File(paths.join(path, '$month.json'));
      try {
        if (saved.existsSync()) {
          readMonth(saved.readAsStringSync(), data);
        } else {
          readLog(File(paths.join(path, '$month.log')).readAsBytesSync(), data);
        }
      } catch (_) {
        // 这个月读不出来，别的月份照样看
      }
    }
    data.days.removeWhere((date, _) => date < from || date > to);
    return data;
  }

  static void readMonth(String text, StatsData into) {
    final json = jsonDecode(text) as Map<String, dynamic>;
    for (final item in json['items'] as List) {
      final read = StatItem.fromJson(item as Map<String, dynamic>);
      into.items[read.key] = read;
    }
    for (final MapEntry(:key, :value) in (json['days'] as Map<String, dynamic>).entries) {
      final day = into.day(int.parse(key));
      for (final MapEntry(:key, :value) in (value['i'] as Map<String, dynamic>).entries) {
        final numbers = (value as List).cast<int>();
        day.items[key] = Tally(numbers[0], numbers[1], numbers[2]);
      }
      for (final (name, kind) in [('m', StatKind.music), ('v', StatKind.video)]) {
        for (final (hour, seconds) in ((value[name] as List?) ?? const []).take(24).indexed) {
          day.hours[kind]![hour] = seconds as int;
        }
      }
    }
  }

  static void readLog(List<int> bytes, StatsData into) {
    for (final line in const LineSplitter().convert(utf8.decode(bytes, allowMalformed: true))) {
      // 坏掉的行跳过去，别的照样算
      try {
        final json = jsonDecode(line) as Map<String, dynamic>;
        if (json.containsKey('i')) {
          final item = StatItem.fromJson(json);
          into.items[item.key] = item;
        } else {
          final at = DateTime.fromMillisecondsSinceEpoch((json['t'] as int) * 1000);
          into.day(StatDates.of(at)).add(json['k'] as String, at.hour, json['d'] as int, json['p'] as int? ?? 0, json['f'] as int? ?? 0);
        }
      } catch (_) {}
    }
  }

  /// 上个月以前的，一条一条的记录汇总成每天一份。
  Future<void> _compact() async {
    final keep = _monthOf(StatDates.plusMonths(StatDates.of(_now()) ~/ 100 * 100 + 1, -1));
    for (final month in _months(directory.path)) {
      final log = _file('$month.log');
      if (month.compareTo(keep) >= 0 || !await log.exists()) continue;
      final saved = _file('$month.json');
      if (!await saved.exists()) {
        final data = StatsData();
        readLog(await log.readAsBytes(), data);
        final used = {for (final day in data.days.values) ...day.items.keys};
        final fresh = _file('$month.tmp');
        await fresh.writeAsString(
          jsonEncode({
            'items': [
              for (final item in data.items.values)
                if (used.contains(item.key)) item,
            ],
            'days': {
              for (final MapEntry(:key, :value) in data.days.entries)
                '$key': {
                  'i': {
                    for (final MapEntry(:key, :value) in value.items.entries) key: [value.seconds, value.plays, value.finished],
                  },
                  'm': value.hours[StatKind.music],
                  'v': value.hours[StatKind.video],
                },
            },
          }),
          flush: true,
        );
        await fresh.rename(saved.path);
      }
      await log.delete();
    }
  }

  static Future<bool> _endsCleanly(File file) async {
    if (!await file.exists()) return true;
    final open = await file.open();
    try {
      final length = await open.length();
      if (length == 0) return true;
      await open.setPosition(length - 1);
      return await open.readByte() == 10;
    } finally {
      await open.close();
    }
  }
}
