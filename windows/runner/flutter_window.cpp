#include "flutter_window.h"

#include <dwmapi.h>
#include <flutter/standard_method_codec.h>
#include <flutter_windows.h>

#include <cmath>
#include <cstdint>
#include <optional>

#include <screen_retriever/screen_retriever_plugin.h>

#include "flutter/generated_plugin_registrant.h"

namespace {

constexpr UINT_PTR kHoleHitTestTimerId = 0x53544C01;

// 桌面歌词子进程仅注册屏幕检索插件；窗口显示、无边框透明、置顶、拖拽缩放、
// 锁定穿透与解锁按钮「局部挖洞」全部由本类的 `still/lyrics_window` 原生通道接管，
// 彻底绕开 `window_manager` 在跳过 `WaitUntilReadyToShow` 时 `taskbar_` 空指针崩溃
// 以及 `SetHasShadow` 清零 DWM 透明边距的缺陷。
void RegisterDesktopLyricsPlugins(flutter::PluginRegistry* registry) {
  ScreenRetrieverPluginRegisterWithRegistrar(
      registry->GetRegistrarForPlugin("ScreenRetrieverPlugin"));
}

double GetDpiScale(HWND hwnd) {
  if (hwnd == nullptr) {
    return 1.0;
  }
  const UINT dpi = FlutterDesktopGetDpiForHWND(hwnd);
  return (dpi > 0 ? static_cast<double>(dpi) : 96.0) / 96.0;
}

bool ExtractNumber(const flutter::EncodableValue& val, double* out) {
  if (const auto* d = std::get_if<double>(&val)) {
    *out = *d;
    return true;
  }
  if (const auto* i32 = std::get_if<int32_t>(&val)) {
    *out = static_cast<double>(*i32);
    return true;
  }
  if (const auto* i64 = std::get_if<int64_t>(&val)) {
    *out = static_cast<double>(*i64);
    return true;
  }
  return false;
}

bool LookupDouble(const flutter::EncodableMap& map, const char* key,
                  double* out) {
  const auto it = map.find(flutter::EncodableValue(key));
  if (it == map.end()) {
    return false;
  }
  return ExtractNumber(it->second, out);
}

bool LookupBool(const flutter::EncodableMap& map, const char* key, bool* out) {
  const auto it = map.find(flutter::EncodableValue(key));
  if (it == map.end()) {
    return false;
  }
  if (const auto* b = std::get_if<bool>(&it->second)) {
    *out = *b;
    return true;
  }
  return false;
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
    SetupLyricsChannel();
  } else {
    RegisterPlugins(flutter_controller_->engine());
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
  HWND hwnd = GetHandle();
  if (hole_timer_running_ && hwnd != nullptr) {
    KillTimer(hwnd, kHoleHitTestTimerId);
    hole_timer_running_ = false;
  }
  lyrics_channel_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

void FlutterWindow::SetupLyricsChannel() {
  lyrics_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "still/lyrics_window",
          &flutter::StandardMethodCodec::GetInstance());

  lyrics_channel_->SetMethodCallHandler(
      [this](const auto& call, auto result) {
        HandleLyricsMethodCall(call, std::move(result));
      });
}

void FlutterWindow::HandleLyricsMethodCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  HWND hwnd = GetHandle();
  if (hwnd == nullptr) {
    result->Success();
    return;
  }

  const std::string& method = call.method_name();

  if (method == "show") {
    ShowWindow(hwnd, SW_SHOWNOACTIVATE);
    SetWindowPos(hwnd, keep_above_ ? HWND_TOPMOST : HWND_TOP, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_SHOWWINDOW);
    ApplyPassthroughState();
    result->Success();
    return;
  }

  if (method == "hide") {
    ShowWindow(hwnd, SW_HIDE);
    result->Success();
    return;
  }

  if (method == "setKeepAbove") {
    if (const auto* val = std::get_if<bool>(call.arguments())) {
      keep_above_ = *val;
    }
    SetWindowPos(hwnd, keep_above_ ? HWND_TOPMOST : HWND_NOTOPMOST, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
    result->Success();
    return;
  }

  if (method == "setMinimumSize") {
    if (const auto* map = std::get_if<flutter::EncodableMap>(call.arguments())) {
      double w = 0.0;
      double h = 0.0;
      if (LookupDouble(*map, "width", &w) && w > 0.0) {
        min_logical_width_ = w;
      }
      if (LookupDouble(*map, "height", &h) && h > 0.0) {
        min_logical_height_ = h;
      }
    }
    result->Success();
    return;
  }

  if (method == "getBounds") {
    RECT rc = {};
    GetWindowRect(hwnd, &rc);
    const double scale = GetDpiScale(hwnd);
    flutter::EncodableMap out;
    out[flutter::EncodableValue("x")] =
        flutter::EncodableValue(static_cast<double>(rc.left) / scale);
    out[flutter::EncodableValue("y")] =
        flutter::EncodableValue(static_cast<double>(rc.top) / scale);
    out[flutter::EncodableValue("width")] = flutter::EncodableValue(
        static_cast<double>(rc.right - rc.left) / scale);
    out[flutter::EncodableValue("height")] = flutter::EncodableValue(
        static_cast<double>(rc.bottom - rc.top) / scale);
    result->Success(flutter::EncodableValue(out));
    return;
  }

  if (method == "setBounds") {
    if (const auto* map = std::get_if<flutter::EncodableMap>(call.arguments())) {
      const double scale = GetDpiScale(hwnd);
      double lx = 0.0;
      double ly = 0.0;
      double lw = 0.0;
      double lh = 0.0;
      const bool has_pos =
          LookupDouble(*map, "x", &lx) && LookupDouble(*map, "y", &ly);
      const bool has_size =
          LookupDouble(*map, "width", &lw) && LookupDouble(*map, "height", &lh);

      UINT flags = SWP_NOACTIVATE;
      int px = 0;
      int py = 0;
      int pw = 0;
      int ph = 0;
      if (has_pos) {
        px = static_cast<int>(std::lround(lx * scale));
        py = static_cast<int>(std::lround(ly * scale));
      } else {
        flags |= SWP_NOMOVE;
      }
      if (has_size) {
        pw = static_cast<int>(std::lround(lw * scale));
        ph = static_cast<int>(std::lround(lh * scale));
      } else {
        flags |= SWP_NOSIZE;
      }
      SetWindowPos(hwnd, keep_above_ ? HWND_TOPMOST : HWND_TOP, px, py, pw, ph,
                   flags);
    }
    result->Success();
    return;
  }

  if (method == "startDrag") {
    result->Success();
    ReleaseCapture();
    PostMessage(hwnd, WM_SYSCOMMAND, SC_MOVE | HTCAPTION, 0);
    return;
  }

  if (method == "startResize") {
    result->Success();
    ReleaseCapture();
    PostMessage(hwnd, WM_SYSCOMMAND, SC_SIZE | WMSZ_BOTTOMRIGHT, 0);
    return;
  }

  if (method == "setClickThrough") {
    if (const auto* val = std::get_if<bool>(call.arguments())) {
      passthrough_ = *val;
    }
    hole_rects_.clear();
    ApplyPassthroughState();
    result->Success();
    return;
  }

  if (method == "setInputRegion") {
    hole_rects_.clear();
    if (const auto* map = std::get_if<flutter::EncodableMap>(call.arguments())) {
      bool p = false;
      if (LookupBool(*map, "passthrough", &p)) {
        passthrough_ = p;
      }
      const auto rects_it = map->find(flutter::EncodableValue("rects"));
      if (rects_it != map->end()) {
        if (const auto* list =
                std::get_if<flutter::EncodableList>(&rects_it->second)) {
          for (const auto& entry : *list) {
            const auto* r = std::get_if<flutter::EncodableList>(&entry);
            if (r == nullptr || r->size() < 4) {
              continue;
            }
            double rx = 0.0;
            double ry = 0.0;
            double rw = 0.0;
            double rh = 0.0;
            if (ExtractNumber((*r)[0], &rx) && ExtractNumber((*r)[1], &ry) &&
                ExtractNumber((*r)[2], &rw) && ExtractNumber((*r)[3], &rh) &&
                rw > 0.0 && rh > 0.0) {
              RECT win_rc = {};
              win_rc.left = static_cast<LONG>(std::lround(rx));
              win_rc.top = static_cast<LONG>(std::lround(ry));
              win_rc.right = static_cast<LONG>(std::lround(rx + rw));
              win_rc.bottom = static_cast<LONG>(std::lround(ry + rh));
              hole_rects_.push_back(win_rc);
            }
          }
        }
      }
    }
    ApplyPassthroughState();
    result->Success();
    return;
  }

  if (method == "isComposited") {
    BOOL enabled = TRUE;
    DwmIsCompositionEnabled(&enabled);
    result->Success(flutter::EncodableValue(enabled != FALSE));
    return;
  }

  result->NotImplemented();
}

void FlutterWindow::SetWindowClickThrough(bool click_through) {
  HWND hwnd = GetHandle();
  if (hwnd == nullptr || click_through_applied_ == click_through) {
    return;
  }
  click_through_applied_ = click_through;
  LONG_PTR ex_style = GetWindowLongPtr(hwnd, GWL_EXSTYLE);
  if (click_through) {
    ex_style |= (WS_EX_LAYERED | WS_EX_TRANSPARENT);
  } else {
    ex_style &= ~(static_cast<LONG_PTR>(WS_EX_LAYERED | WS_EX_TRANSPARENT));
  }
  SetWindowLongPtr(hwnd, GWL_EXSTYLE, ex_style);
}

void FlutterWindow::ApplyPassthroughState() {
  HWND hwnd = GetHandle();
  if (hwnd == nullptr) {
    return;
  }
  if (!passthrough_) {
    if (hole_timer_running_) {
      KillTimer(hwnd, kHoleHitTestTimerId);
      hole_timer_running_ = false;
    }
    SetWindowClickThrough(false);
    return;
  }

  if (hole_rects_.empty()) {
    if (hole_timer_running_) {
      KillTimer(hwnd, kHoleHitTestTimerId);
      hole_timer_running_ = false;
    }
    SetWindowClickThrough(true);
    return;
  }

  UpdateClickThroughForCursor();
  if (!hole_timer_running_) {
    SetTimer(hwnd, kHoleHitTestTimerId, 32, nullptr);
    hole_timer_running_ = true;
  }
}

void FlutterWindow::UpdateClickThroughForCursor() {
  HWND hwnd = GetHandle();
  if (hwnd == nullptr || !passthrough_) {
    return;
  }
  POINT pt = {};
  if (!GetCursorPos(&pt) || !ScreenToClient(hwnd, &pt)) {
    SetWindowClickThrough(true);
    return;
  }
  bool inside_hole = false;
  for (const RECT& rc : hole_rects_) {
    if (PtInRect(&rc, pt)) {
      inside_hole = true;
      break;
    }
  }
  SetWindowClickThrough(!inside_hole);
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (is_desktop_lyrics_) {
    switch (message) {
      case WM_ERASEBKGND:
        return 1;
      case WM_GETMINMAXINFO: {
        auto* mmi = reinterpret_cast<MINMAXINFO*>(lparam);
        if (mmi != nullptr) {
          const double scale = GetDpiScale(hwnd);
          mmi->ptMinTrackSize.x =
              static_cast<LONG>(std::lround(min_logical_width_ * scale));
          mmi->ptMinTrackSize.y =
              static_cast<LONG>(std::lround(min_logical_height_ * scale));
        }
        return 0;
      }
      case WM_TIMER:
        if (wparam == kHoleHitTestTimerId) {
          UpdateClickThroughForCursor();
          return 0;
        }
        break;
      case WM_EXITSIZEMOVE:
        if (lyrics_channel_ != nullptr) {
          lyrics_channel_->InvokeMethod("geometryChanged", nullptr);
        }
        break;
    }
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
