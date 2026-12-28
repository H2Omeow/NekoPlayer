#!/usr/bin/env python3
"""把官方包里的识别库和模型压成要放到发布 ext-asr-1 里的 .gz，并写出两端共用的清单 asr-1.json。

用法：python3 -I tools/extensions/build_asr.py [官方包解开的目录] [输出目录]
高精度版和千问版的官方包（发布 asr-models 里的 .tar.bz2）解开在 <目录>/nano/ 和 <目录>/qwen/。
      python3 -I tools/extensions/build_asr.py --jar [官方包解开的目录]   只重做 app/libs/sherpa-onnx-config.jar
库和模型保持官方原样；时间戳固定，同样的输入总得到同样的结果。

官方包是 sherpa-onnx v2.0.4（Apache-2.0，https://github.com/k2-fsa/sherpa-onnx），aar 解开在 <目录>/x/aar/。

安卓的 classes.jar 不能原样用：OfflineRecognizer、OfflineStream、Vad 一加载就去安装包里找识别库，
而我们的库是后来下载的，一定找不到。所以 jar 里只留 JAR_CLASSES 列的配置类和结果类（字节原样，没有改动），
那三个类在 app/src/main/java/com/k2fsa/sherpa/onnx/SherpaOnnx.kt 里照官方的接口重写，去掉了自动加载。
"""
import gzip
import hashlib
import json
import os
import sys
import zipfile
from concurrent.futures import ProcessPoolExecutor

ARGS = [a for a in sys.argv[1:] if a != '--jar']
ROOT = ARGS[0] if ARGS else '/var/tmp/neko-asr'
OUT = ARGS[1] if len(ARGS) > 1 else os.path.join(ROOT, 'out')
HERE = os.path.dirname(os.path.abspath(__file__))
APP = os.path.join(HERE, '..', '..', 'app')
# 安卓端读的是 assets 里那份，内容一样
MANIFESTS = [os.path.join(HERE, 'asr-1.json'), os.path.join(APP, 'src/main/assets/extensions/asr-1.json')]

JAR_CLASSES = """
FeatureConfig HomophoneReplacerConfig KaldiModelConfig OfflineCanaryModelConfig OfflineCohereTranscribeModelConfig
OfflineCtcFstDecoderConfig OfflineDolphinModelConfig OfflineFireRedAsrCtcModelConfig OfflineFireRedAsrModelConfig
OfflineFunAsrNanoModelConfig OfflineMedAsrCtcModelConfig OfflineModelConfig OfflineMoonshineModelConfig
OfflineNemoEncDecCtcModelConfig OfflineOmnilingualAsrCtcModelConfig OfflineParaformerModelConfig
OfflineQwen3AsrModelConfig OfflineRecognizerConfig OfflineRecognizerResult OfflineSenseVoiceModelConfig
OfflineTransducerModelConfig OfflineW2vBertCtcModelConfig OfflineWenetCtcModelConfig OfflineWhisperModelConfig
OfflineZipformerCtcModelConfig QnnConfig SileroVadModelConfig SpeechSegment TenVadModelConfig VadModelConfig
""".split()

# 每个平台的库按加载顺序写：onnxruntime 在前
LIBS = {
    'android-arm64-v8a': ('aar/jni/arm64-v8a', ['libsherpa-onnx-jni.so']),
    'android-armeabi-v7a': ('aar/jni/armeabi-v7a', ['libsherpa-onnx-jni.so']),
    'android-x86': ('aar/jni/x86', ['libonnxruntime.so', 'libsherpa-onnx-jni.so']),
    'android-x86_64': ('aar/jni/x86_64', ['libsherpa-onnx-jni.so']),
    'windows-x64': ('windows-x64/lib', ['onnxruntime.dll', 'sherpa-onnx-c-api.dll']),
    'windows-x86': ('windows-x86/lib', ['onnxruntime.dll', 'sherpa-onnx-c-api.dll']),
    'windows-arm64': ('windows-arm64/lib', ['onnxruntime.dll', 'sherpa-onnx-c-api.dll']),
    'linux-x64': ('linux-x64/lib', ['libonnxruntime.so', 'libsherpa-onnx-c-api.so']),
    'linux-arm64': ('linux-arm64/lib', ['libonnxruntime.so', 'libsherpa-onnx-c-api.so']),
}

MODELSCOPE = 'https://modelscope.cn/models/pengzhendong/'
SENSE = MODELSCOPE + 'sherpa-onnx-sense-voice-zh-en-ja-ko-yue/resolve/master/'
MODEL = [
    ('model/model.int8.onnx', SENSE + 'model.int8.onnx', 239233841,
     'c71f0ce00bec95b07744e116345e33d8cbbe08cef896382cf907bf4b51a2cd51'),
    ('tokens/tokens.txt', SENSE + 'tokens.txt', 315894,
     'f449eb28dc567533d7fa59be34e2abca8784f771850c78a47fb731a31429a1dc'),
    ('vad/silero_vad.onnx', MODELSCOPE + 'silero-vad/resolve/master/v4/silero_vad.onnx', 1807522,
     'a35ebf52fd3ce5f1469b2a36158dba761bc47b973ea3382b3186ca15b1f5af28'),
]

# 可以另外下载的模型：编号 → [(扩展里叫什么, 官方包里的位置, 直链, 大小, 哈希)]。
# 直链是把模型转成这种格式的人自己的仓库，官方包就是从那里来的；内容一样，分词文件在里面的位置不同
ZENG = 'https://modelscope.cn/models/zengshuishui/'
NANO = ZENG + 'FunASR-nano-onnx/resolve/master/'
QWEN = ZENG + 'Qwen3-ASR-onnx/resolve/master/'
VOCAB = (2776833, 'ca10d7e9fb3ed18575dd1e277a2579c16d108e32f27439684afa0e10b1440910')
MERGES = (1671853, '8831e4f1a044471340f7c0a83d7bd71306a5b867e95fd870f74d0c5308a904d5')
MORE = {
    'nano': [
        ('encoder_adaptor.int8.onnx', 'encoder_adaptor.int8.onnx', NANO + 'encoder_adaptor.int8.onnx', 238277200,
         'd0246c823f2c34133ae0efee395d8a189c8f92643e3432f866939ee34d34492c'),
        ('llm.int8.onnx', 'llm.int8.onnx', NANO + 'llm_int8_compat/llm.int8.onnx', 600339316,
         '7f0c5a508b41474b1b1ec1cdbdefafd2cf8b3642c6915a0a425265b7b7d2c960'),
        ('embedding.int8.onnx', 'embedding.int8.onnx', NANO + 'embedding.int8.onnx', 155583106,
         'a05d2816e284fcca29a5dccb2c14b9edeb638fd983a84cd4a447248889b6a408'),
        ('tokenizer/tokenizer.json', 'Qwen3-0.6B/tokenizer.json', NANO + 'Qwen3-0.6B/tokenizer.json', 11422654,
         'aeb13307a71acd8fe81861d94ad54ab689df773318809eed3cbe794b4492dae4'),
        ('tokenizer/vocab.json', 'Qwen3-0.6B/vocab.json', NANO + 'Qwen3-0.6B/vocab.json', *VOCAB),
        ('tokenizer/merges.txt', 'Qwen3-0.6B/merges.txt', NANO + 'Qwen3-0.6B/merges.txt', *MERGES),
    ],
    'qwen': [
        ('conv_frontend.onnx', 'conv_frontend.onnx', QWEN + 'model_0.6B/conv_frontend.onnx', 44148281,
         'd22dc4423e0940e49884e903d2ea2f7e5567c14fc1aed97e4e26d6b8f208ef9e'),
        ('encoder.int8.onnx', 'encoder.int8.onnx', QWEN + 'model_0.6B/encoder.int8.onnx', 182491662,
         '60748d3e6744a57c9c91e1b17424a6c2990567e8adceb0783940c03ed98fa9d9'),
        ('decoder.int8.onnx', 'decoder.int8.onnx', QWEN + 'model_0.6B/decoder.int8.onnx', 755914231,
         '4f6885be5959ae26af3089d38ee7972c5fafbeeb1cf8d5e76eab6d8b61ca5771'),
        ('tokenizer/vocab.json', 'tokenizer/vocab.json', QWEN + 'tokenizer/vocab.json', *VOCAB),
        ('tokenizer/merges.txt', 'tokenizer/merges.txt', QWEN + 'tokenizer/merges.txt', *MERGES),
        ('tokenizer/tokenizer_config.json', 'tokenizer/tokenizer_config.json', QWEN + 'tokenizer/tokenizer_config.json', 12487,
         '4942d005604266809309cabc9f4e9cb89ce855d59b14681fdc0e1cc62ea26c4c'),
    ],
}


def digest(path):
    h = hashlib.sha256()
    with open(path, 'rb') as f:
        for block in iter(lambda: f.read(1 << 20), b''):
            h.update(block)
    return h.hexdigest(), os.path.getsize(path)


def pack(src, asset, name=''):
    dst = os.path.join(OUT, asset)
    with open(src, 'rb') as i, open(dst + '.part', 'wb') as raw:
        # 文件名和时间都不写进头里，结果才可重复
        with gzip.GzipFile(filename='', mode='wb', compresslevel=9, fileobj=raw, mtime=0) as z:
            for block in iter(lambda: i.read(1 << 20), b''):
                z.write(block)
    os.replace(dst + '.part', dst)
    sha, size = digest(src)
    gz_sha, gz_size = digest(dst)
    print(f'{asset}: {size} -> {gz_size}', flush=True)
    return {'name': name or os.path.basename(src), 'size': size, 'sha256': sha,
            'asset': asset, 'gzSize': gz_size, 'gzSha256': gz_sha}


def main():
    os.makedirs(OUT, exist_ok=True)
    # 发布的附件不能带文件夹，也不能重名，前面加上模型的编号
    jobs = [(rel, os.path.basename(rel) + '.gz', '', url, size, sha) for rel, url, size, sha in MODEL]
    jobs += [(f'{key}/{rel}', f'{key}-{os.path.basename(rel)}.gz', name, url, size, sha)
             for key, files in MORE.items() for name, rel, url, size, sha in files]
    with ProcessPoolExecutor() as pool:
        def packed(rel, asset, name, url, size, sha):
            path = os.path.join(ROOT, rel)
            if digest(path) != (sha, size):
                sys.exit(f'{path} 和约定的哈希对不上')
            return pool.submit(pack, path, asset, name), url
        waiting = [packed(*job) for job in jobs]
        building = {platform: [pool.submit(pack, os.path.join(ROOT, 'x', folder, n), f'{platform}-{n}.gz') for n in names]
                    for platform, (folder, names) in LIBS.items()}
        entries = iter([{**task.result(), 'url': url} for task, url in waiting])
        libs = {platform: [task.result() for task in tasks] for platform, tasks in building.items()}
    model = [next(entries) for _ in MODEL]
    more = {key: [next(entries) for _ in files] for key, files in MORE.items()}
    manifest = {
        'id': 'asr-1',
        'release': 'https://github.com/H2Omeow/NekoPlayer/releases/download/ext-asr-1/',
        'model': model,
        'more': more,
        'libs': libs,
    }
    for path in MANIFESTS:
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, 'w', encoding='utf-8') as f:
            json.dump(manifest, f, ensure_ascii=False, indent=2)
            f.write('\n')


def trim_jar():
    dst = os.path.join(APP, 'libs/sherpa-onnx-config.jar')
    os.makedirs(os.path.dirname(dst), exist_ok=True)
    with zipfile.ZipFile(os.path.join(ROOT, 'x/aar/classes.jar')) as official, zipfile.ZipFile(dst, 'w') as out:
        for name in sorted(JAR_CLASSES):
            entry = zipfile.ZipInfo(f'com/k2fsa/sherpa/onnx/{name}.class', (1980, 1, 1, 0, 0, 0))
            entry.compress_type = zipfile.ZIP_DEFLATED
            out.writestr(entry, official.read(entry.filename))
    print(f'{os.path.normpath(dst)}: {os.path.getsize(dst)}')


if __name__ == '__main__':
    trim_jar()
    if '--jar' not in sys.argv:
        main()
