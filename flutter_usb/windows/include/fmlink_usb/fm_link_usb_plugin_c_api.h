#ifndef FLUTTER_PLUGIN_FMLINK_USB_PLUGIN_C_API_H_
#define FLUTTER_PLUGIN_FMLINK_USB_PLUGIN_C_API_H_

#include <flutter_plugin_registrar.h>

#if defined(FLUTTER_PLUGIN_IMPL)
#define FMLINK_USB_EXPORT __declspec(dllexport)
#else
#define FMLINK_USB_EXPORT __declspec(dllimport)
#endif

#ifdef __cplusplus
extern "C" {
#endif

FMLINK_USB_EXPORT void FmLinkUsbPluginCApiRegisterWithRegistrar(
    FlutterDesktopPluginRegistrarRef registrar);

#ifdef __cplusplus
}
#endif

#endif
