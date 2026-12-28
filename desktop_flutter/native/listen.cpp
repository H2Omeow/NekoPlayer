// 听歌识曲用的录音：麦克风，或者这台电脑正在放的声音。
// 每秒 16000 个采样，单声道，只放在内存里，读走就没了。
#include "miniaudio.h"

#include <algorithm>
#include <atomic>
#include <cstdint>
#include <cstring>
#include <memory>
#include <vector>

#ifdef _WIN32
#define NEKO_EXPORT extern "C" __declspec(dllexport)
#else
#define NEKO_EXPORT extern "C" __attribute__((visibility("default")))
#endif

namespace {
constexpr uint64_t kCapacity = 16000 * 30;

struct Listener {
  ma_context context{};
  ma_device device{};
  std::vector<int16_t> ring = std::vector<int16_t>(kCapacity);
  std::atomic<uint64_t> read{0};
  std::atomic<uint64_t> write{0};
};

// 没人来读就不再往里放，不会盖掉还没读的。
void heard(ma_device* device, void*, const void* input, ma_uint32 frames) {
  auto* listener = static_cast<Listener*>(device->pUserData);
  const auto* samples = static_cast<const int16_t*>(input);
  if (samples == nullptr) return;
  const uint64_t write = listener->write.load(std::memory_order_relaxed);
  const uint64_t room = kCapacity - (write - listener->read.load(std::memory_order_acquire));
  const auto count = std::min<uint64_t>(frames, room);
  for (uint64_t index = 0; index < count; index++) listener->ring[(write + index) % kCapacity] = samples[index];
  listener->write.store(write + count, std::memory_order_release);
}
}

// source：0 是麦克风，1 是这台电脑正在放的声音。打不开返回空。会等声音设备准备好，别在界面线程里叫。
NEKO_EXPORT void* neko_listen_open(int source) {
  try {
    auto listener = std::make_unique<Listener>();
    const bool playing = source == 1;
    ma_device_config config = ma_device_config_init(ma_device_type_capture);
#ifdef _WIN32
    if (playing) config.deviceType = ma_device_type_loopback;
    const ma_backend* backends = nullptr;
    const ma_uint32 count = 0;
#else
    // 只有 PulseAudio（PipeWire 也带这套接口）能录正在放的声音，ALSA 不行。
    const ma_backend pulse = ma_backend_pulseaudio;
    const ma_backend* backends = playing ? &pulse : nullptr;
    const ma_uint32 count = playing ? 1 : 0;
    ma_device_id monitor{};
    if (playing) {
      std::strncpy(monitor.pulse, "@DEFAULT_MONITOR@", sizeof(monitor.pulse) - 1);
      config.capture.pDeviceID = &monitor;
    }
#endif
    config.capture.format = ma_format_s16;
    config.capture.channels = 1;
    config.sampleRate = 16000;
    config.periodSizeInMilliseconds = 50;
    config.dataCallback = heard;
    config.pUserData = listener.get();
    if (ma_context_init(backends, count, nullptr, &listener->context) != MA_SUCCESS) return nullptr;
    if (ma_device_init(&listener->context, &config, &listener->device) != MA_SUCCESS) {
      ma_context_uninit(&listener->context);
      return nullptr;
    }
    if (ma_device_start(&listener->device) != MA_SUCCESS) {
      ma_device_uninit(&listener->device);
      ma_context_uninit(&listener->context);
      return nullptr;
    }
    return listener.release();
  } catch (...) { return nullptr; }
}

// 取走新录到的，返回取了多少个；设备已经断开返回 -1。
NEKO_EXPORT int neko_listen_read(void* handle, int16_t* output, int capacity) {
  if (handle == nullptr || output == nullptr || capacity < 0) return -1;
  auto* listener = static_cast<Listener*>(handle);
  const uint64_t read = listener->read.load(std::memory_order_relaxed);
  const uint64_t waiting = listener->write.load(std::memory_order_acquire) - read;
  if (waiting == 0 && !ma_device_is_started(&listener->device)) return -1;
  const auto count = std::min<uint64_t>(waiting, static_cast<uint64_t>(capacity));
  for (uint64_t index = 0; index < count; index++) output[index] = listener->ring[(read + index) % kCapacity];
  listener->read.store(read + count, std::memory_order_release);
  return static_cast<int>(count);
}

// 也会等录音线程停下来，别在界面线程里叫。
NEKO_EXPORT void neko_listen_close(void* handle) {
  if (handle == nullptr) return;
  std::unique_ptr<Listener> listener(static_cast<Listener*>(handle));
  ma_device_uninit(&listener->device);
  ma_context_uninit(&listener->context);
}
