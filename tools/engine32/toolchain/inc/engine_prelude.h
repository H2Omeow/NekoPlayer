// 仅用于 llvm-mingw 编译 Flutter 引擎：先包含 Windows 头文件，再取消与引擎代码重名的宏。
#pragma once
#define RPC_USE_NATIVE_WCHAR
#include <winsock2.h>
#include <ws2tcpip.h>
#include <mswsock.h>
#include <windows.h>
#include <objbase.h>
#include <shlobj.h>
#include <shellapi.h>
#include <wincrypt.h>
#include <winternl.h>
#include <intrin.h>
#undef interface
#undef X509_NAME
#undef X509_EXTENSIONS
#undef PKCS7_SIGNER_INFO
#undef OCSP_REQUEST
#undef OCSP_RESPONSE
#undef _ReturnAddress
#define _ReturnAddress() __builtin_return_address(0)
// MSVC 的标准库会间接带入这些头文件，引擎代码依赖了这一点。
#include <algorithm>
#include <functional>
#include <iterator>
#include <memory>
#include <string>
#include <thread>
#include <vector>
// mingw-w64 的导入库里有这个函数，但头文件没有声明。
extern "C" __declspec(dllimport) int __stdcall VariantCompare(const VARIANT&, const VARIANT&);

// mingw-w64 的 UI Automation 头文件缺这几个枚举（数值取自微软文档）。
#include <uiautomation.h>
enum TextDecorationLineStyle {
  TextDecorationLineStyle_None = 0,
  TextDecorationLineStyle_Single = 1,
  TextDecorationLineStyle_WordsOnly = 2,
  TextDecorationLineStyle_Double = 3,
  TextDecorationLineStyle_Dot = 4,
  TextDecorationLineStyle_Dash = 5,
  TextDecorationLineStyle_DashDot = 6,
  TextDecorationLineStyle_DashDotDot = 7,
  TextDecorationLineStyle_Wavy = 8,
  TextDecorationLineStyle_Other = -1,
};
enum BulletStyle {
  BulletStyle_None = 0,
  BulletStyle_HollowRoundBullet = 1,
  BulletStyle_FilledRoundBullet = 2,
  BulletStyle_HollowSquareBullet = 3,
  BulletStyle_FilledSquareBullet = 4,
  BulletStyle_DashBullet = 5,
  BulletStyle_Other = -1,
};
enum HorizontalTextAlignment {
  HorizontalTextAlignment_Left = 0,
  HorizontalTextAlignment_Centered = 1,
  HorizontalTextAlignment_Right = 2,
  HorizontalTextAlignment_Justified = 3,
};
enum FlowDirections {
  FlowDirections_Default = 0,
  FlowDirections_RightToLeft = 0x1,
  FlowDirections_BottomToTop = 0x2,
  FlowDirections_Vertical = 0x4,
};
DEFINE_ENUM_FLAG_OPERATORS(FlowDirections)
DEFINE_ENUM_FLAG_OPERATORS(ProviderOptions)
#ifndef UIA_ScrollPatternNoScroll
#define UIA_ScrollPatternNoScroll (-1)
#endif
// Skia 和 display_list 有同名成员函数；引擎不调用 Win32 的 DrawText。
#undef DrawText
