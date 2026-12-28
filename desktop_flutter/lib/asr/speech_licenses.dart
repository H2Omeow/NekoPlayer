import 'package:flutter/foundation.dart';

/// 「生成字幕和歌词」用到的东西的署名，列在许可证页面里。
void registerSpeechLicenses() => LicenseRegistry.addLicense(() async* {
  yield const LicenseEntryWithLineBreaks(
    ['SenseVoice'],
    'SenseVoice\n\nCopyright FunAudioLLM / Tongyi Lab, Alibaba Group\n\n'
    'FunASR Model Open Source License Agreement 1.1\n\n'
    'https://github.com/modelscope/FunASR/blob/main/MODEL_LICENSE',
  );
  yield const LicenseEntryWithLineBreaks(
    ['Fun-ASR-Nano'],
    'Fun-ASR-Nano\n\nCopyright FunAudioLLM / Tongyi Lab, Alibaba Group\n\n'
    'Licensed under the Apache License, Version 2.0\n\nhttps://www.apache.org/licenses/LICENSE-2.0',
  );
  yield const LicenseEntryWithLineBreaks(
    ['Qwen3-ASR'],
    'Qwen3-ASR\n\nCopyright Alibaba Cloud\n\n'
    'Licensed under the Apache License, Version 2.0\n\nhttps://www.apache.org/licenses/LICENSE-2.0',
  );
  yield const LicenseEntryWithLineBreaks(
    ['sherpa-onnx'],
    'sherpa-onnx\n\nCopyright Xiaomi Corporation and the sherpa-onnx authors\n\n'
    'Licensed under the Apache License, Version 2.0\n\nhttps://www.apache.org/licenses/LICENSE-2.0',
  );
  yield const LicenseEntryWithLineBreaks(
    ['ONNX Runtime'],
    'ONNX Runtime\n\nCopyright (c) Microsoft Corporation\n\nMIT License\n\n$_mit',
  );
  yield const LicenseEntryWithLineBreaks(
    ['Silero VAD'],
    'Silero VAD\n\nCopyright (c) 2020-present Silero Team\n\nMIT License\n\n$_mit',
  );
});

const _mit =
    'Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated '
    'documentation files (the "Software"), to deal in the Software without restriction, including without limitation '
    'the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and '
    'to permit persons to whom the Software is furnished to do so, subject to the following conditions:\n\n'
    'The above copyright notice and this permission notice shall be included in all copies or substantial portions of '
    'the Software.\n\n'
    'THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO '
    'THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE '
    'AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF '
    'CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS '
    'IN THE SOFTWARE.';
