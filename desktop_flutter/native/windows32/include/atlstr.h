// The two ATL string conversions that flutter_secure_storage_windows uses. MinGW has no ATL.
#pragma once
#include <windows.h>

#include <string>

namespace neko_atl {

class CA2W {
 public:
  explicit CA2W(LPCSTR text, UINT code_page = CP_ACP) {
    if (text) {
      const int length = ::MultiByteToWideChar(code_page, 0, text, -1, nullptr, 0);
      if (length > 0) {
        buffer_.resize(length);
        ::MultiByteToWideChar(code_page, 0, text, -1, buffer_.data(), length);
        m_psz = buffer_.data();
      }
    }
  }
  CA2W(const CA2W&) = delete;
  CA2W& operator=(const CA2W&) = delete;
  operator LPWSTR() const { return m_psz; }
  LPWSTR m_psz = nullptr;

 private:
  std::wstring buffer_;
};

class CW2A {
 public:
  explicit CW2A(LPCWSTR text, UINT code_page = CP_ACP) {
    if (text) {
      const int length = ::WideCharToMultiByte(code_page, 0, text, -1, nullptr, 0, nullptr, nullptr);
      if (length > 0) {
        buffer_.resize(length);
        ::WideCharToMultiByte(code_page, 0, text, -1, buffer_.data(), length, nullptr, nullptr);
        m_psz = buffer_.data();
      }
    }
  }
  CW2A(const CW2A&) = delete;
  CW2A& operator=(const CW2A&) = delete;
  operator LPSTR() const { return m_psz; }
  LPSTR m_psz = nullptr;

 private:
  std::string buffer_;
};

}  // namespace neko_atl

using neko_atl::CA2W;
using neko_atl::CW2A;
