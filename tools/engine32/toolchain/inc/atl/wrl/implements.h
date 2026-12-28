// 32 位移植用的最小 WRL implements 替代实现：RuntimeClass（仅 ClassicCom）和 Make。
#pragma once
#include <wrl/client.h>

#include <new>
#include <utility>

namespace Microsoft {
namespace WRL {

enum RuntimeClassType : unsigned int {
  WinRt = 1,
  ClassicCom = 2,
  WinRtClassicComMix = 3,
  InhibitWeakReference = 4,
};

template <unsigned int flags>
struct RuntimeClassFlags {
  static const unsigned int value = flags;
};

template <class Flags, class First, class... Rest>
class RuntimeClass : public First, public Rest... {
 public:
  RuntimeClass() = default;
  RuntimeClass(const RuntimeClass&) = delete;
  RuntimeClass& operator=(const RuntimeClass&) = delete;
  HRESULT RuntimeClassInitialize() { return S_OK; }

  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID iid, void** out) override {
    if (!out) {
      return E_POINTER;
    }
    *out = nullptr;
    if (::IsEqualGUID(iid, IID_IUnknown) || ::IsEqualGUID(iid, __uuidof(First))) {
      *out = static_cast<First*>(this);
    } else {
      (void)std::initializer_list<int>{(::IsEqualGUID(iid, __uuidof(Rest)) ? (*out = static_cast<Rest*>(this), 0) : 0)...};
    }
    if (!*out) {
      return E_NOINTERFACE;
    }
    AddRef();
    return S_OK;
  }
  ULONG STDMETHODCALLTYPE AddRef() override { return ::InterlockedIncrement(&references_); }
  ULONG STDMETHODCALLTYPE Release() override {
    ULONG count = ::InterlockedDecrement(&references_);
    if (count == 0) {
      delete this;
    }
    return count;
  }

 protected:
  virtual ~RuntimeClass() = default;

 private:
  LONG references_ = 1;
};

template <class T, class... Args>
ComPtr<T> Make(Args&&... args) {
  ComPtr<T> result;
  result.Attach(new (std::nothrow) T(std::forward<Args>(args)...));
  return result;
}

}  // namespace WRL
}  // namespace Microsoft
