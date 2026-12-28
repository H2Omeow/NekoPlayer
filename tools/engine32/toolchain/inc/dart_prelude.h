// 仅用于 llvm-mingw 编译：先包含 Windows 头文件，再取消与 Dart、BoringSSL 重名的宏。
#pragma once
#define RPC_USE_NATIVE_WCHAR
#include <winsock2.h>
#include <ws2tcpip.h>
#include <mswsock.h>
#include <iphlpapi.h>
#include <windows.h>
#include <objbase.h>
#include <shlobj.h>
#include <shellapi.h>
#include <wincrypt.h>
#include <winternl.h>
#include <errno.h>
#undef interface
#undef X509_NAME
#undef X509_EXTENSIONS
#undef PKCS7_SIGNER_INFO
#undef OCSP_REQUEST
#undef OCSP_RESPONSE
#include <intrin.h>
#undef _ReturnAddress
#define _ReturnAddress() __builtin_return_address(0)
