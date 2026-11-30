module;
#include <windows.h>
#include <unknwn.h>
#include <winrt/base_macros.h>
#undef GetCurrentTime
export module Simple.HandwrittenMainPage;
#ifndef WINRT_IMPORT_MODULE
#define WINRT_IMPORT_MODULE
#endif
import std;
import winrt_base;
import winrt.Windows.Foundation;
import winrt.Windows.Foundation.Collections;
import winrt.Microsoft.UI.Xaml;
import winrt.Microsoft.UI.Xaml.Controls;
import winrt.Microsoft.UI.Xaml.Controls.Primitives;
import winrt.Microsoft.UI.Xaml.Data;
import winrt.Microsoft.UI.Xaml.Documents;
import winrt.Microsoft.UI.Xaml.Input;
import winrt.Microsoft.UI.Xaml.Interop;
import winrt.Microsoft.UI.Xaml.Markup;
import winrt.Simple;
import winrt.Simple.Models;
export import Simple.Application_Xaml;

extern "C++"
{
#include "MainPage.h"
}
export extern "C++" namespace winrt::Simple::implementation
{
    struct MainPage;
}
