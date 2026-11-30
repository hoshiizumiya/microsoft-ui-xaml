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
import Simple.Application_Xaml.App;
import Simple.Application_Xaml.Controls.PanelPage;
import Simple.Application_Xaml.EmptyPage;
import Simple.Application_Xaml.MainPage;
import Simple.Application_Xaml.Views.PanelPage;
#include "MainPage.h"
#include "EmptyPage.h"
#include "App.h"
#include "Views/PanelPage.h"
#include "Controls/PanelPage.h"
import Simple.Application_Xaml;
static_assert(sizeof(winrt::Simple::implementation::MainPage) > 0);
static_assert(std::is_base_of_v<winrt::Simple::implementation::MainPageT<winrt::Simple::implementation::MainPage>, winrt::Simple::implementation::MainPage>);
static_assert(sizeof(winrt::Simple::implementation::EmptyPage) > 0);
static_assert(sizeof(winrt::Simple::Views::implementation::PanelPage) > 0);
static_assert(sizeof(winrt::Simple::Controls::implementation::PanelPage) > 0);
