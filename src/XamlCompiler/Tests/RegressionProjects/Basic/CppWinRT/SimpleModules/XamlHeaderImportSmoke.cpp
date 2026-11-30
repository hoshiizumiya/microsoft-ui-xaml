#include <windows.h>
#include <unknwn.h>
#include <winrt/base_macros.h>
#undef GetCurrentTime
#ifndef WINRT_IMPORT_MODULE
#define WINRT_IMPORT_MODULE
#endif
import std;
import winrt_base;
import winrt.Simple;
import winrt.Microsoft.UI.Xaml;
import Simple.Application_Xaml.MainPage;
#include "MainPage.h"
import Simple.Application_Xaml;
static_assert(sizeof(winrt::Simple::implementation::MainPage) > 0);
static_assert(std::is_base_of_v<winrt::Simple::implementation::MainPageT<winrt::Simple::implementation::MainPage>, winrt::Simple::implementation::MainPage>);
