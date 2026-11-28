#include "flutter_window.h"

#include <shellapi.h>

#include <optional>
#include <string>

#include <screen_retriever/screen_retriever_plugin.h>
#include <window_manager/window_manager_plugin.h>

#include "flutter/generated_plugin_registrant.h"
#include "windows_integration.h"

namespace {

// 桌面歌词子进程仅注册屏幕检索与窗口管理两个轻量插件，
// 跳过 libmpv 音频引擎 / 托盘 / 任务栏 / 拖拽 / 多窗口插件，大幅缩短冷启动耗时。
void RegisterDesktopLyricsPlugins(flutter::PluginRegistry* registry) {
  ScreenRetrieverPluginRegisterWithRegistrar(
      registry->GetRegistrarForPlugin("ScreenRetrieverPlugin"));
  WindowManagerPluginRegisterWithRegistrar(
      registry->GetRegistrarForPlugin("WindowManagerPlugin"));
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project,
                             bool is_desktop_lyrics)
    : project_(project), is_desktop_lyrics_(is_desktop_lyrics) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  if (is_desktop_lyrics_) {
    RegisterDesktopLyricsPlugins(flutter_controller_->engine());
  } else {
    RegisterPlugins(flutter_controller_->engine());
    taskbar_button_created_message_ =
        RegisterWindowMessage(L"TaskbarButtonCreated");
    shell_diagnostics_ =
        std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
            flutter_controller_->engine()->messenger(),
            "still/windows_shell_diagnostics",
            &flutter::StandardMethodCodec::GetInstance());
    shell_diagnostics_->SetMethodCallHandler(
        [this](const auto& call, auto result) {
          if (call.method_name() != "inspect") {
            result->NotImplemented();
            return;
          }
          NOTIFYICONIDENTIFIER identifier{};
          identifier.cbSize = sizeof(identifier);
          identifier.hWnd = GetHandle();
          identifier.uID = 1;
          identifier.guidItem = GUID_NULL;
          RECT icon_rect{};
          const HRESULT tray_result =
              Shell_NotifyIconGetRect(&identifier, &icon_rect);
          flutter::EncodableMap state;
          state[flutter::EncodableValue("visible")] =
              flutter::EncodableValue(IsWindowVisible(GetHandle()) != FALSE);
          state[flutter::EncodableValue("trayRegistered")] =
              flutter::EncodableValue(SUCCEEDED(tray_result));
          state[flutter::EncodableValue("trayHresult")] =
              flutter::EncodableValue(static_cast<int32_t>(tray_result));
          state[flutter::EncodableValue("taskbarButtonCreated")] =
              flutter::EncodableValue(taskbar_button_created_);
          result->Success(flutter::EncodableValue(std::move(state)));
        });
    media_controls_ = std::make_unique<MediaControls>(
        flutter_controller_->engine()->messenger(), GetHandle());
    // 创建 Windows 集成层，统一管理托盘图标和任务栏功能
    windows_integration_ = std::make_unique<WindowsIntegration>(
        flutter_controller_->engine()->messenger(), GetHandle());
  }
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  if (!is_desktop_lyrics_) {
    flutter_controller_->engine()->SetNextFrameCallback([&]() {
      this->Show();
    });
  }

  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  windows_integration_.reset();
  shell_diagnostics_.reset();
  media_controls_.reset();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (message == taskbar_button_created_message_) {
    taskbar_button_created_ = true;
  }
  // 让 WindowsIntegration 处理托盘和任务栏相关的消息
  if (windows_integration_ &&
      windows_integration_->HandleWindowMessage(message, wparam, lparam)) {
    return 0;
  }
  if (message == MediaControls::kMessage && media_controls_) {
    media_controls_->Dispatch();
    return 0;
  }
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
