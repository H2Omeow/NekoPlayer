import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../extensions/app_extension.dart';

/// 能选的识别模型，下载哪个由用户定。
enum AsrModel {
  /// 标准版，SenseVoice。识别库和切段用的模型也在它的扩展里，另外两个还要靠它定时间。
  sense(maxSpeech: 7, memory: 450),

  /// 高精度版，Fun-ASR-Nano。段再长就什么都认不出来。
  nano(maxSpeech: 15, memory: 1800),

  /// 千问版，Qwen3-ASR 0.6B。
  qwen(maxSpeech: 15, memory: 2900);

  const AsrModel({required this.maxSpeech, required this.memory});

  /// 一段最长几秒。标准版再长会整段丢字，唱歌时尤其多。
  final double maxSpeech;

  /// 识别时最多占多少 MB 内存。
  final int memory;
}

/// 各个模型的扩展，以及字幕和歌词各用哪个。
class AsrModels extends ChangeNotifier {
  AsrModels(this.extensions) {
    for (final extension in extensions.values) {
      extension.addListener(notifyListeners);
    }
  }

  static const _key = 'asr_models_v1';

  /// 这台电脑能用的，按介绍的先后排；一定有标准版。
  final Map<AsrModel, AppExtension> extensions;
  final _chosen = <String, AsrModel>{};

  AppExtension get base => extensions[AsrModel.sense]!;

  /// 看看以前下过哪些、选过哪个。
  Future<void> load() async {
    await Future.wait([for (final extension in extensions.values) extension.load()]);
    try {
      final saved = jsonDecode((await SharedPreferences.getInstance()).getString(_key) ?? '{}') as Map;
      for (final use in ['video', 'lyric']) {
        if (AsrModel.values.asNameMap()[saved[use]] case final model?) _chosen[use] = model;
      }
    } catch (_) {
      // 存坏了就当没选过
    }
    notifyListeners();
  }

  /// 现在就能用的。大模型离不开标准版。
  List<AsrModel> get ready => [
    if (base.installed)
      for (final MapEntry(key: model, value: extension) in extensions.entries)
        if (extension.installed) model,
  ];

  /// 这次用哪个：选过而且还在就用它。没选过时，视频说话多，标准版够准又快；歌词用已下载里最准的。
  AsrModel use({required bool video}) {
    final ready = this.ready;
    if (_chosen[video ? 'video' : 'lyric'] case final chosen? when ready.contains(chosen)) return chosen;
    return [if (!video) ...[AsrModel.nano, AsrModel.qwen]].where(ready.contains).firstOrNull ?? AsrModel.sense;
  }

  Future<void> choose(AsrModel model, {required bool video}) async {
    _chosen[video ? 'video' : 'lyric'] = model;
    notifyListeners();
    await (await SharedPreferences.getInstance()).setString(
      _key,
      jsonEncode({for (final MapEntry(:key, :value) in _chosen.entries) key: value.name}),
    );
  }

  /// 开始下载；大模型要用到标准版，没有就一起下。
  void download(AsrModel model) {
    unawaited(base.download());
    if (model != AsrModel.sense) unawaited(extensions[model]!.download());
  }

  @override
  void dispose() {
    for (final extension in extensions.values) {
      extension
        ..removeListener(notifyListeners)
        ..dispose();
    }
    super.dispose();
  }
}
