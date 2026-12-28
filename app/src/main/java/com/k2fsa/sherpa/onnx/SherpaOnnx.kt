/*
 * 改自 sherpa-onnx v2.0.4 的 OfflineRecognizer.kt、OfflineStream.kt、Vad.kt（Apache-2.0，
 * Copyright (c) Xiaomi Corporation，https://github.com/k2-fsa/sherpa-onnx）。
 * 改动：去掉了一加载就 System.loadLibrary 的静态块（库是后来下载的，由我们按路径加载）和用不到的方法；创建失败时抛异常。
 *
 * 包名、类名和 external 方法名要和 .so 里的对上，不能改。配置类用官方的，见 tools/extensions/build_asr.py。
 */
package com.k2fsa.sherpa.onnx

class OfflineRecognizer(config: OfflineRecognizerConfig) {
    private var ptr = newFromFile(config).also { check(it != 0L) { "识别模型打不开" } }

    fun createStream() = OfflineStream(createStream(ptr))
    fun decode(stream: OfflineStream) = decode(ptr, stream.ptr)
    fun getResult(stream: OfflineStream): OfflineRecognizerResult = getResult(stream.ptr)

    fun release() {
        if (ptr != 0L) delete(ptr)
        ptr = 0
    }

    private external fun newFromFile(config: OfflineRecognizerConfig): Long
    private external fun delete(ptr: Long)
    private external fun createStream(ptr: Long): Long
    private external fun decode(ptr: Long, streamPtr: Long)
    private external fun getResult(streamPtr: Long): OfflineRecognizerResult
}

class OfflineStream(ptr: Long) {
    var ptr = ptr
        private set

    fun acceptWaveform(samples: FloatArray, sampleRate: Int) = acceptWaveform(ptr, samples, sampleRate)

    fun release() {
        if (ptr != 0L) delete(ptr)
        ptr = 0
    }

    private external fun acceptWaveform(ptr: Long, samples: FloatArray, sampleRate: Int)
    private external fun delete(ptr: Long)
}

class Vad(config: VadModelConfig) {
    private var ptr = newFromFile(config).also { check(it != 0L) { "切段模型打不开" } }

    fun acceptWaveform(samples: FloatArray) = acceptWaveform(ptr, samples)
    fun empty(): Boolean = empty(ptr)
    fun pop() = pop(ptr)
    fun front(): SpeechSegment = front(ptr)
    fun flush() = flush(ptr)

    fun release() {
        if (ptr != 0L) delete(ptr)
        ptr = 0
    }

    private external fun newFromFile(config: VadModelConfig): Long
    private external fun delete(ptr: Long)
    private external fun acceptWaveform(ptr: Long, samples: FloatArray)
    private external fun empty(ptr: Long): Boolean
    private external fun pop(ptr: Long)
    private external fun front(ptr: Long): SpeechSegment
    private external fun flush(ptr: Long)
}
