// 32 位移植用的最小 ATL 替代实现：只包含 Flutter 无障碍代码实际用到的部分。
// llvm-mingw 不带 ATL，用 Visual Studio 编译时不需要这个文件。
#pragma once
#include <windows.h>
#include <objbase.h>
#include <oleauto.h>

#include <climits>
#include <cstddef>
#include <new>

namespace ATL {

struct _ATL_INTMAP_ENTRY;
using _ATL_CREATORARGFUNC = HRESULT(WINAPI*)(void* self, REFIID iid, void** out, DWORD_PTR data);

struct _ATL_INTMAP_ENTRY {
  const IID* piid;
  DWORD_PTR dw;
  _ATL_CREATORARGFUNC pFunc;  // nullptr 结尾，1 表示直接按偏移取接口
};

class CAtlModule;
inline CAtlModule* _pAtlModule = nullptr;

class CAtlModule {
 public:
  CAtlModule() { _pAtlModule = this; }  // 与 ATL 相同：创建后自动登记
  virtual ~CAtlModule() = default;
  virtual LONG Lock() noexcept { return ::InterlockedIncrement(&locks_); }
  virtual LONG Unlock() noexcept { return ::InterlockedDecrement(&locks_); }
  virtual LONG GetLockCount() noexcept { return locks_; }

 private:
  LONG locks_ = 0;
};

class CComModule : public CAtlModule {};

class CComMultiThreadModel {
 public:
  static ULONG WINAPI Increment(LONG* value) noexcept { return ::InterlockedIncrement(value); }
  static ULONG WINAPI Decrement(LONG* value) noexcept { return ::InterlockedDecrement(value); }
};

class CComObjectRootBase {
 public:
  HRESULT FinalConstruct() { return S_OK; }
  void FinalRelease() {}

  static HRESULT WINAPI InternalQueryInterface(void* self, const _ATL_INTMAP_ENTRY* entries, REFIID iid, void** out) {
    if (!out) {
      return E_POINTER;
    }
    *out = nullptr;
    const auto simple = reinterpret_cast<_ATL_CREATORARGFUNC>(1);
    if (::IsEqualGUID(iid, IID_IUnknown)) {  // 第一项决定对象身份
      auto* unknown = reinterpret_cast<IUnknown*>(reinterpret_cast<DWORD_PTR>(self) + entries->dw);
      unknown->AddRef();
      *out = unknown;
      return S_OK;
    }
    for (; entries->pFunc; ++entries) {
      if (entries->pFunc == simple) {
        if (::IsEqualGUID(*entries->piid, iid)) {
          auto* found = reinterpret_cast<IUnknown*>(reinterpret_cast<DWORD_PTR>(self) + entries->dw);
          found->AddRef();
          *out = found;
          return S_OK;
        }
      } else if (!entries->piid || ::IsEqualGUID(*entries->piid, iid)) {
        HRESULT hr = entries->pFunc(self, iid, out, entries->dw);
        if (hr == S_OK || (entries->piid && FAILED(hr))) {
          return hr;
        }
      }
    }
    return E_NOINTERFACE;
  }

  struct ChainData {
    DWORD_PTR offset;
    const _ATL_INTMAP_ENTRY*(WINAPI* entries)();
  };
  static HRESULT WINAPI _Chain(void* self, REFIID iid, void** out, DWORD_PTR data) {
    auto* chain = reinterpret_cast<ChainData*>(data);
    return InternalQueryInterface(reinterpret_cast<void*>(reinterpret_cast<DWORD_PTR>(self) + chain->offset),
                                  chain->entries(), iid, out);
  }

 protected:
  LONG m_dwRef = 0;
};

template <class ThreadModel>
class CComObjectRootEx : public CComObjectRootBase {
 public:
  ULONG InternalAddRef() { return ThreadModel::Increment(&m_dwRef); }
  ULONG InternalRelease() { return ThreadModel::Decrement(&m_dwRef); }
};

constexpr DWORD_PTR kClassPacking = 8;

template <class Base, class Derived>
struct ComChainData {
  static inline CComObjectRootBase::ChainData data = {
      reinterpret_cast<DWORD_PTR>(static_cast<Base*>(reinterpret_cast<Derived*>(kClassPacking))) - kClassPacking,
      Base::_GetEntries};
};

template <class Base>
class CComObject : public Base {
 public:
  using _BaseClass = Base;
  explicit CComObject(void* = nullptr) {
    if (_pAtlModule) {
      _pAtlModule->Lock();
    }
  }
  virtual ~CComObject() {
    this->m_dwRef = -(LONG_MAX / 2);
    this->FinalRelease();
    if (_pAtlModule) {
      _pAtlModule->Unlock();
    }
  }
  ULONG STDMETHODCALLTYPE AddRef() override { return this->InternalAddRef(); }
  ULONG STDMETHODCALLTYPE Release() override {
    ULONG count = this->InternalRelease();
    if (count == 0) {
      delete this;
    }
    return count;
  }
  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID iid, void** out) override {
    return this->_InternalQueryInterface(iid, out);
  }
  template <class Q>
  HRESULT STDMETHODCALLTYPE QueryInterface(Q** out) {
    return QueryInterface(__uuidof(Q), reinterpret_cast<void**>(out));
  }
  static HRESULT WINAPI CreateInstance(CComObject<Base>** out) {
    if (!out) {
      return E_POINTER;
    }
    *out = nullptr;
    auto* object = new (std::nothrow) CComObject<Base>();
    if (!object) {
      return E_OUTOFMEMORY;
    }
    object->InternalAddRef();  // 防止 FinalConstruct 里的 AddRef/Release 提前销毁对象
    HRESULT hr = object->FinalConstruct();
    object->InternalRelease();
    if (FAILED(hr)) {
      delete object;
      return hr;
    }
    *out = object;
    return S_OK;
  }
};

// 没有注册类型库，IDispatch 的后期绑定一律报“不支持”，与原来 ATL 找不到类型库时的行为一致。
template <class T>
class IDispatchImpl : public T {
 public:
  HRESULT STDMETHODCALLTYPE GetTypeInfoCount(UINT* count) override {
    if (!count) {
      return E_INVALIDARG;
    }
    *count = 0;
    return S_OK;
  }
  HRESULT STDMETHODCALLTYPE GetTypeInfo(UINT, LCID, ITypeInfo** info) override {
    if (info) {
      *info = nullptr;
    }
    return E_NOTIMPL;
  }
  HRESULT STDMETHODCALLTYPE GetIDsOfNames(REFIID, LPOLESTR*, UINT, LCID, DISPID*) override { return E_NOTIMPL; }
  HRESULT STDMETHODCALLTYPE Invoke(DISPID, REFIID, LCID, WORD, DISPPARAMS*, VARIANT*, EXCEPINFO*, UINT*) override {
    return E_NOTIMPL;
  }
};

}  // namespace ATL

#define _ATL_SIMPLEMAPENTRY reinterpret_cast<ATL::_ATL_CREATORARGFUNC>(1)

#define BEGIN_COM_MAP(x)                                                                         \
 public:                                                                                         \
  using _ComMapClass = x;                                                                        \
  IUnknown* GetUnknown() noexcept {                                                              \
    return reinterpret_cast<IUnknown*>(reinterpret_cast<DWORD_PTR>(this) + _GetEntries()->dw);   \
  }                                                                                              \
  HRESULT _InternalQueryInterface(REFIID iid, void** out) noexcept {                             \
    return ATL::CComObjectRootBase::InternalQueryInterface(this, _GetEntries(), iid, out);       \
  }                                                                                              \
  static const ATL::_ATL_INTMAP_ENTRY* WINAPI _GetEntries() noexcept {                           \
    static const ATL::_ATL_INTMAP_ENTRY entries[] = {

#define COM_INTERFACE_ENTRY(x)                                                                               \
  {&__uuidof(x),                                                                                             \
   reinterpret_cast<DWORD_PTR>(static_cast<x*>(reinterpret_cast<_ComMapClass*>(ATL::kClassPacking))) -       \
       ATL::kClassPacking,                                                                                   \
   _ATL_SIMPLEMAPENTRY},

#define COM_INTERFACE_ENTRY_CHAIN(x) \
  {nullptr, reinterpret_cast<DWORD_PTR>(&ATL::ComChainData<x, _ComMapClass>::data), ATL::CComObjectRootBase::_Chain},

#define END_COM_MAP()                                                                   \
  { nullptr, 0, nullptr }                                                               \
  }                                                                                     \
  ;                                                                                     \
  return entries;                                                                       \
  }                                                                                     \
  virtual ULONG STDMETHODCALLTYPE AddRef() = 0;                                         \
  virtual ULONG STDMETHODCALLTYPE Release() = 0;                                        \
  virtual HRESULT STDMETHODCALLTYPE QueryInterface(REFIID, void**) = 0;

#ifndef _ATL_NO_AUTOMATIC_NAMESPACE
using namespace ATL;
#endif
