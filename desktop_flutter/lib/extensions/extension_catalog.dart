import 'dart:io' show Platform;
import 'dart:math';

import '../asr/asr_models.dart';
import '../domain/cpu_architecture.dart';

/// 扩展里的一个文件。
class ExtensionFile {
  const ExtensionFile({
    required this.name,
    required this.size,
    required this.sha256,
    required this.asset,
    required this.packedSize,
    this.url,
  });

  /// 可以带一层文件夹，用 `/` 隔开。
  final String name;
  final int size;
  final String sha256;

  /// 本项目发布里压缩过的那份叫什么、多大。
  final String asset;
  final int packedSize;

  /// 国内能直接下的原样文件；没有就只从本项目的发布里下。
  final String? url;
}

/// 一个扩展要下载哪些东西。内容变了就换 [id]，不会和旧文件混在一起。
class ExtensionSpec {
  const ExtensionSpec({required this.id, required this.files, String? release}) : release = release ?? id;

  /// 也是文件夹名。
  final String id;

  /// 文件在哪个发布里，标签前面加 `ext-`。
  final String release;
  final List<ExtensionFile> files;

  /// 下载前至少要空出多少字节：解压时最大的那个要同时放着两份，再留一点余地。
  int get room => ((size + files.map((file) => file.packedSize).reduce(max)) / 1e8 + 1).ceil() * 100000000;

  int get size => files.fold(0, (sum, file) => sum + file.size);
}

/// 生成字幕和歌词要用的识别库和模型；这台电脑没有现成的识别库时是 null。
ExtensionSpec? asrExtension({bool? windows, CpuArchitecture? architecture}) {
  final libraries = asrLibraries(windows: windows, architecture: architecture);
  return libraries.isEmpty ? null : ExtensionSpec(id: 'asr-1', files: [...asrModel, ...libraries]);
}

/// 除了标准版还能另外下载的模型。它们占的内存太多，32 位的程序放不下。
Map<AsrModel, ExtensionSpec> asrMoreModels({bool? windows, CpuArchitecture? architecture}) {
  final cpu = architecture ?? CpuArchitecture.current;
  if (asrLibraries(windows: windows, architecture: cpu).isEmpty) return const {};
  if (cpu != CpuArchitecture.x64 && cpu != CpuArchitecture.arm64) return const {};
  return {
    for (final MapEntry(key: model, value: files) in _asrMore.entries)
      model: ExtensionSpec(id: 'asr-1-${model.name}', release: 'asr-1', files: files),
  };
}

/// 要按这个顺序加载：后一个用到前一个。
List<ExtensionFile> asrLibraries({bool? windows, CpuArchitecture? architecture}) =>
    _asrLibraries['${windows ?? Platform.isWindows ? 'windows' : 'linux'}-${(architecture ?? CpuArchitecture.current).name}'] ?? const [];

// 下面这些和 tools/extensions/asr-1.json 一致，测试里会核对
const asrModel = [
  ExtensionFile(
    name: 'model.int8.onnx',
    size: 239233841,
    sha256: 'c71f0ce00bec95b07744e116345e33d8cbbe08cef896382cf907bf4b51a2cd51',
    asset: 'model.int8.onnx.gz',
    packedSize: 160105624,
    url: 'https://modelscope.cn/models/pengzhendong/sherpa-onnx-sense-voice-zh-en-ja-ko-yue/resolve/master/model.int8.onnx',
  ),
  ExtensionFile(
    name: 'tokens.txt',
    size: 315894,
    sha256: 'f449eb28dc567533d7fa59be34e2abca8784f771850c78a47fb731a31429a1dc',
    asset: 'tokens.txt.gz',
    packedSize: 134499,
    url: 'https://modelscope.cn/models/pengzhendong/sherpa-onnx-sense-voice-zh-en-ja-ko-yue/resolve/master/tokens.txt',
  ),
  ExtensionFile(
    name: 'silero_vad.onnx',
    size: 1807522,
    sha256: 'a35ebf52fd3ce5f1469b2a36158dba761bc47b973ea3382b3186ca15b1f5af28',
    asset: 'silero_vad.onnx.gz',
    packedSize: 1513828,
    url: 'https://modelscope.cn/models/pengzhendong/silero-vad/resolve/master/v4/silero_vad.onnx',
  ),
];

const _asrMore = {
  AsrModel.nano: [
    ExtensionFile(
      name: 'encoder_adaptor.int8.onnx',
      size: 238277200,
      sha256: 'd0246c823f2c34133ae0efee395d8a189c8f92643e3432f866939ee34d34492c',
      asset: 'nano-encoder_adaptor.int8.onnx.gz',
      packedSize: 207226345,
      url: 'https://modelscope.cn/models/zengshuishui/FunASR-nano-onnx/resolve/master/encoder_adaptor.int8.onnx',
    ),
    ExtensionFile(
      name: 'llm.int8.onnx',
      size: 600339316,
      sha256: '7f0c5a508b41474b1b1ec1cdbdefafd2cf8b3642c6915a0a425265b7b7d2c960',
      asset: 'nano-llm.int8.onnx.gz',
      packedSize: 532592243,
      url: 'https://modelscope.cn/models/zengshuishui/FunASR-nano-onnx/resolve/master/llm_int8_compat/llm.int8.onnx',
    ),
    ExtensionFile(
      name: 'embedding.int8.onnx',
      size: 155583106,
      sha256: 'a05d2816e284fcca29a5dccb2c14b9edeb638fd983a84cd4a447248889b6a408',
      asset: 'nano-embedding.int8.onnx.gz',
      packedSize: 64763803,
      url: 'https://modelscope.cn/models/zengshuishui/FunASR-nano-onnx/resolve/master/embedding.int8.onnx',
    ),
    ExtensionFile(
      name: 'tokenizer/tokenizer.json',
      size: 11422654,
      sha256: 'aeb13307a71acd8fe81861d94ad54ab689df773318809eed3cbe794b4492dae4',
      asset: 'nano-tokenizer.json.gz',
      packedSize: 2059770,
      url: 'https://modelscope.cn/models/zengshuishui/FunASR-nano-onnx/resolve/master/Qwen3-0.6B/tokenizer.json',
    ),
    ExtensionFile(
      name: 'tokenizer/vocab.json',
      size: 2776833,
      sha256: 'ca10d7e9fb3ed18575dd1e277a2579c16d108e32f27439684afa0e10b1440910',
      asset: 'nano-vocab.json.gz',
      packedSize: 1070343,
      url: 'https://modelscope.cn/models/zengshuishui/FunASR-nano-onnx/resolve/master/Qwen3-0.6B/vocab.json',
    ),
    ExtensionFile(
      name: 'tokenizer/merges.txt',
      size: 1671853,
      sha256: '8831e4f1a044471340f7c0a83d7bd71306a5b867e95fd870f74d0c5308a904d5',
      asset: 'nano-merges.txt.gz',
      packedSize: 704552,
      url: 'https://modelscope.cn/models/zengshuishui/FunASR-nano-onnx/resolve/master/Qwen3-0.6B/merges.txt',
    ),
  ],
  AsrModel.qwen: [
    ExtensionFile(
      name: 'conv_frontend.onnx',
      size: 44148281,
      sha256: 'd22dc4423e0940e49884e903d2ea2f7e5567c14fc1aed97e4e26d6b8f208ef9e',
      asset: 'qwen-conv_frontend.onnx.gz',
      packedSize: 19859206,
      url: 'https://modelscope.cn/models/zengshuishui/Qwen3-ASR-onnx/resolve/master/model_0.6B/conv_frontend.onnx',
    ),
    ExtensionFile(
      name: 'encoder.int8.onnx',
      size: 182491662,
      sha256: '60748d3e6744a57c9c91e1b17424a6c2990567e8adceb0783940c03ed98fa9d9',
      asset: 'qwen-encoder.int8.onnx.gz',
      packedSize: 160127763,
      url: 'https://modelscope.cn/models/zengshuishui/Qwen3-ASR-onnx/resolve/master/model_0.6B/encoder.int8.onnx',
    ),
    ExtensionFile(
      name: 'decoder.int8.onnx',
      size: 755914231,
      sha256: '4f6885be5959ae26af3089d38ee7972c5fafbeeb1cf8d5e76eab6d8b61ca5771',
      asset: 'qwen-decoder.int8.onnx.gz',
      packedSize: 661967235,
      url: 'https://modelscope.cn/models/zengshuishui/Qwen3-ASR-onnx/resolve/master/model_0.6B/decoder.int8.onnx',
    ),
    ExtensionFile(
      name: 'tokenizer/vocab.json',
      size: 2776833,
      sha256: 'ca10d7e9fb3ed18575dd1e277a2579c16d108e32f27439684afa0e10b1440910',
      asset: 'qwen-vocab.json.gz',
      packedSize: 1070343,
      url: 'https://modelscope.cn/models/zengshuishui/Qwen3-ASR-onnx/resolve/master/tokenizer/vocab.json',
    ),
    ExtensionFile(
      name: 'tokenizer/merges.txt',
      size: 1671853,
      sha256: '8831e4f1a044471340f7c0a83d7bd71306a5b867e95fd870f74d0c5308a904d5',
      asset: 'qwen-merges.txt.gz',
      packedSize: 704552,
      url: 'https://modelscope.cn/models/zengshuishui/Qwen3-ASR-onnx/resolve/master/tokenizer/merges.txt',
    ),
    ExtensionFile(
      name: 'tokenizer/tokenizer_config.json',
      size: 12487,
      sha256: '4942d005604266809309cabc9f4e9cb89ce855d59b14681fdc0e1cc62ea26c4c',
      asset: 'qwen-tokenizer_config.json.gz',
      packedSize: 916,
      url: 'https://modelscope.cn/models/zengshuishui/Qwen3-ASR-onnx/resolve/master/tokenizer/tokenizer_config.json',
    ),
  ],
};

const _asrLibraries = {
  'windows-x64': [
    ExtensionFile(
      name: 'onnxruntime.dll',
      size: 17799168,
      sha256: '7f66f939a881baf4f46a2216496798edf4a1429878b646d12674aa62f27d8a25',
      asset: 'windows-x64-onnxruntime.dll.gz',
      packedSize: 6366294,
    ),
    ExtensionFile(
      name: 'sherpa-onnx-c-api.dll',
      size: 5258240,
      sha256: '7040c4df0b2ef8aceed05e63e5ed97fc23377122b84a6b86798695f879dac57e',
      asset: 'windows-x64-sherpa-onnx-c-api.dll.gz',
      packedSize: 2117051,
    ),
  ],
  'windows-x86': [
    ExtensionFile(
      name: 'onnxruntime.dll',
      size: 15285760,
      sha256: 'f97ee62a7b275bd660d5247d8921755f7bc31cccf8f6c4675d1e185fde8440f9',
      asset: 'windows-x86-onnxruntime.dll.gz',
      packedSize: 5610462,
    ),
    ExtensionFile(
      name: 'sherpa-onnx-c-api.dll',
      size: 4460544,
      sha256: '951b81116c9cdf11942782143167864a91d5f8ca54707617eb23e77a888837fe',
      asset: 'windows-x86-sherpa-onnx-c-api.dll.gz',
      packedSize: 1809347,
    ),
  ],
  'windows-arm64': [
    ExtensionFile(
      name: 'onnxruntime.dll',
      size: 17635328,
      sha256: '968d081836cad9af537105f59e34d4997bca2ce6d78ff39d3e47660620e8a642',
      asset: 'windows-arm64-onnxruntime.dll.gz',
      packedSize: 6051500,
    ),
    ExtensionFile(
      name: 'sherpa-onnx-c-api.dll',
      size: 5242880,
      sha256: 'ca9e7546596a632e7a7f87f021db08a36bfcd015cf0a368117d2024e225b1c67',
      asset: 'windows-arm64-sherpa-onnx-c-api.dll.gz',
      packedSize: 2001005,
    ),
  ],
  'linux-x64': [
    ExtensionFile(
      name: 'libonnxruntime.so',
      size: 27026609,
      sha256: '4b3607aebd1784b26b6f9b20e4bd974c7ab8287043e4d095cb7d2cb40b5e566e',
      asset: 'linux-x64-libonnxruntime.so.gz',
      packedSize: 8489620,
    ),
    ExtensionFile(
      name: 'libsherpa-onnx-c-api.so',
      size: 7299880,
      sha256: 'a01f09f095921f3c920d4ab9034d91a8517970741eac6e818fbb8385ce921a3f',
      asset: 'linux-x64-libsherpa-onnx-c-api.so.gz',
      packedSize: 2526507,
    ),
  ],
  'linux-arm64': [
    ExtensionFile(
      name: 'libonnxruntime.so',
      size: 34606912,
      sha256: 'cfc800d4438f15e8d9017521326776ca7117d8783cb847ccccc2fc61ac4d540f',
      asset: 'linux-arm64-libonnxruntime.so.gz',
      packedSize: 11347547,
    ),
    ExtensionFile(
      name: 'libsherpa-onnx-c-api.so',
      size: 7431768,
      sha256: '4bf81b30ff6d09d789bda03adb2aee16a00bcf80af258ff1715cb1d5557d7be0',
      asset: 'linux-arm64-libsherpa-onnx-c-api.so.gz',
      packedSize: 2675144,
    ),
  ],
};
