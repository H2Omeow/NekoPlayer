// MinGW's _COM_SMARTPTR_TYPEDEF defines a helper function, so repeating it for one interface is an
// error. With Visual Studio it is a plain typedef, which file_selector_windows relies on.
#pragma once
#include_next <comdef.h>
#ifdef __cplusplus
#undef _COM_SMARTPTR_TYPEDEF
#define _COM_SMARTPTR_TYPEDEF(Interface, aIID) typedef _com_ptr_t<_com_IIID<Interface, &aIID>> Interface##Ptr
#endif
