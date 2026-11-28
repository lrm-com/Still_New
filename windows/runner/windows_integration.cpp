#include "windows_integration.h"

#include <flutter/standard_method_codec.h>
#include <strsafe.h>

#include <algorithm>
#include <array>
#include <vector>

namespace {

constexpr UINT kTrayIconId = 0x5354494C;  // "STIL"

std::wstring Utf16FromUtf8(const std::string& value) {
  if (value.empty()) return {};
  const int length = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS,
                                         value.data(),
                                         static_cast<int>(value.size()),
                                         nullptr, 0);
  if (length <= 0) return {};
  std::wstring result(length, L'\0');
  if (MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, value.data(),
                          static_cast<int>(value.size()), result.data(),
                          length) <= 0) {
    return {};
  }
  return result;
}

const flutter::EncodableMap& Arguments(
    const flutter::MethodCall<flutter::EncodableValue>& call) {
  static const flutter::EncodableMap empty;
  if (call.arguments() == nullptr) return empty;
  const auto* map = std::get_if<flutter::EncodableMap>(call.arguments());
  return map == nullptr ? empty : *map;
}

std::string StringValue(const flutter::EncodableMap& map, const char* key) {
  const auto it = map.find(flutter::EncodableValue(key));
  if (it == map.end()) return {};
  const auto* value = std::get_if<std::string>(&it->second);
  return value == nullptr ? std::string() : *value;
}

int64_t IntegerValue(const flutter::EncodableMap& map, const char* key,
                     int64_t fallback = 0) {
  const auto it = map.find(flutter::EncodableValue(key));
  if (it == map.end()) return fallback;
  if (const auto* value = std::get_if<int64_t>(&it->second)) return *value;
  if (const auto* value = std::get_if<int32_t>(&it->second)) return *value;
  return fallback;
}

bool BoolValue(const flutter::EncodableMap& map, const char* key,
               bool fallback = false) {
  const auto it = map.find(flutter::EncodableValue(key));
  if (it == map.end()) return fallback;
  const auto* value = std::get_if<bool>(&it->second);
  return value == nullptr ? fallback : *value;
}

flutter::EncodableMap Status(bool success, const char* stage, int64_t code) {
  flutter::EncodableMap status;
  status[flutter::EncodableValue("success")] =
      flutter::EncodableValue(success);
  status[flutter::EncodableValue("stage")] =
      flutter::EncodableValue(std::string(stage));
  status[flutter::EncodableValue("code")] = flutter::EncodableValue(code);
  return status;
}

}  // namespace

WindowsIntegration::WindowsIntegration(flutter::BinaryMessenger* messenger,
                                       HWND window)
    : window_(window) {
  taskbar_created_message_ = RegisterWindowMessageW(L"TaskbarCreated");
  taskbar_button_created_message_ =
      RegisterWindowMessageW(L"TaskbarButtonCreated");

  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "still/windows_integration",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    HandleMethodCall(call, std::move(result));
  });

  EnsureTaskbar();

  std::wstring executable(32768, L'\0');
  const DWORD length = GetModuleFileNameW(
      nullptr, executable.data(), static_cast<DWORD>(executable.size()));
  if (length > 0 && length < executable.size()) {
    executable.resize(length);
    const size_t slash = executable.find_last_of(L"\\/");
    if (slash != std::wstring::npos) {
      const std::wstring assets = executable.substr(0, slash + 1) +
          L"data\\flutter_assets\\assets\\";
      tray_icon_path_ = assets + L"tray.ico";
      tray_tooltip_ = L"Still";
      tray_icon_ = static_cast<HICON>(LoadImageW(
          nullptr, tray_icon_path_.c_str(), IMAGE_ICON,
          GetSystemMetrics(SM_CXSMICON), GetSystemMetrics(SM_CYSMICON),
          LR_LOADFROMFILE | LR_DEFAULTSIZE));
      if (tray_icon_ != nullptr) AddTrayIcon();

      const std::wstring taskbar = assets + L"taskbar\\";
      previous_icon_path_ = taskbar + L"previous.ico";
      play_icon_path_ = taskbar + L"play.ico";
      pause_icon_path_ = taskbar + L"pause.ico";
      next_icon_path_ = taskbar + L"next.ico";
      has_pending_toolbar_ = true;
    }
  }
}

WindowsIntegration::~WindowsIntegration() {
  channel_->SetMethodCallHandler(nullptr);
  RemoveTray();
  if (taskbar_ != nullptr) {
    taskbar_->Release();
    taskbar_ = nullptr;
  }
  if (thumbnail_images_ != nullptr) {
    ImageList_Destroy(thumbnail_images_);
    thumbnail_images_ = nullptr;
  }
}

void WindowsIntegration::HandleMethodCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const auto& arguments = Arguments(call);
  if (call.method_name() == "installTray") {
    result->Success(flutter::EncodableValue(InstallTray(arguments)));
  } else if (call.method_name() == "setTrayTooltip") {
    result->Success(flutter::EncodableValue(SetTrayTooltip(arguments)));
  } else if (call.method_name() == "setTrayState") {
    tray_playing_ = BoolValue(arguments, "playing");
    tray_title_ = Utf16FromUtf8(StringValue(arguments, "title"));
    result->Success(flutter::EncodableValue(Status(true, "tray-state", 0)));
  } else if (call.method_name() == "showTrayMenu") {
    HMENU menu = CreatePopupMenu();
    if (menu == nullptr) {
      result->Error("tray-menu", "CreatePopupMenu failed");
      return;
    }
    AppendMenuW(menu, MF_STRING | MF_GRAYED, 0, tray_title_.c_str());
    AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
    AppendMenuW(menu, MF_STRING, 1, tray_playing_ ? L"暂停" : L"播放");
    AppendMenuW(menu, MF_STRING, 2, L"上一首");
    AppendMenuW(menu, MF_STRING, 3, L"下一首");
    AppendMenuW(menu, MF_STRING, 4, L"停止");
    AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
    AppendMenuW(menu, MF_STRING, 5, L"显示主窗口");
    AppendMenuW(menu, MF_STRING, 6, L"隐藏到托盘");
    AppendMenuW(menu, MF_STRING, 7, L"退出 Still");
    POINT point{};
    GetCursorPos(&point);
    SetForegroundWindow(window_);
    const UINT selected = TrackPopupMenu(
        menu, TPM_RETURNCMD | TPM_RIGHTBUTTON | TPM_BOTTOMALIGN |
                  TPM_LEFTALIGN,
        point.x, point.y, 0, window_, nullptr);
    DestroyMenu(menu);
    PostMessageW(window_, WM_NULL, 0, 0);
    const char* action = nullptr;
    switch (selected) {
      case 1: action = "toggle"; break;
      case 2: action = "previous"; break;
      case 3: action = "next"; break;
      case 4: action = "stop"; break;
      case 5: action = "show"; break;
      case 6: action = "hide"; break;
      case 7: action = "exit"; break;
    }
    flutter::EncodableMap response;
    response[flutter::EncodableValue("action")] =
        flutter::EncodableValue(action == nullptr ? "" : action);
    result->Success(flutter::EncodableValue(response));
  } else if (call.method_name() == "verifyTray") {
    result->Success(flutter::EncodableValue(VerifyTray()));
  } else if (call.method_name() == "removeTray") {
    RemoveTray();
    result->Success(flutter::EncodableValue(Status(true, "removed", 0)));
  } else if (call.method_name() == "setTaskbarProgress") {
    result->Success(flutter::EncodableValue(SetTaskbarProgress(arguments)));
  } else if (call.method_name() == "setThumbnailToolbar") {
    result->Success(flutter::EncodableValue(SetThumbnailToolbar(arguments)));
  } else if (call.method_name() == "diagnostics") {
    auto status = VerifyTray();
    status[flutter::EncodableValue("taskbarButtonCreated")] =
        flutter::EncodableValue(taskbar_button_created_);
    status[flutter::EncodableValue("thumbButtonsAdded")] =
        flutter::EncodableValue(thumb_buttons_added_);
    status[flutter::EncodableValue("taskbarResult")] =
        flutter::EncodableValue(static_cast<int64_t>(last_taskbar_result_));
    status[flutter::EncodableValue("trayIconLoaded")] =
        flutter::EncodableValue(tray_icon_ != nullptr);
    status[flutter::EncodableValue("taskbarCreatedMessage")] =
        flutter::EncodableValue(static_cast<int64_t>(taskbar_created_message_));
    status[flutter::EncodableValue("taskbarButtonCreatedMessage")] =
        flutter::EncodableValue(
            static_cast<int64_t>(taskbar_button_created_message_));
    result->Success(flutter::EncodableValue(status));
  } else {
    result->NotImplemented();
  }
}

flutter::EncodableMap WindowsIntegration::InstallTray(
    const flutter::EncodableMap& arguments) {
  tray_tooltip_ = Utf16FromUtf8(StringValue(arguments, "tooltip"));
  const auto requested_path = Utf16FromUtf8(StringValue(arguments, "iconPath"));

  // 如果没有提供 iconPath，使用构造函数中已设置的路径
  const auto& path_to_use = requested_path.empty() ? tray_icon_path_ : requested_path;

  if (tray_icon_ != nullptr && tray_icon_path_ == path_to_use &&
      tray_registered_) {
    auto status = VerifyTray();
    const auto rect_it = status.find(flutter::EncodableValue("rectFound"));
    if (rect_it != status.end()) {
      const auto* rect_found = std::get_if<bool>(&rect_it->second);
      if (rect_found != nullptr && *rect_found) {
        SetTrayTooltip(arguments);
        return VerifyTray();
      }
    }
    // Explorer can temporarily omit an icon from the visible rectangle when
    // it is hidden in the overflow area. NIM_ADD is the registration source
    // of truth; a missing rectangle is not evidence that registration failed.
    if (tray_registered_) {
      SetTrayTooltip(arguments);
      return VerifyTray();
    }
  }

  // 如果已经有图标且路径相同，只更新 tooltip
  if (tray_icon_ != nullptr && tray_icon_path_ == path_to_use && tray_registered_) {
    SetTrayTooltip(arguments);
    return VerifyTray();
  }

  // 需要加载新图标
  if (!path_to_use.empty() && path_to_use != tray_icon_path_) {
    RemoveTray();
    tray_icon_path_ = path_to_use;
    tray_icon_ = static_cast<HICON>(LoadImageW(
        nullptr, tray_icon_path_.c_str(), IMAGE_ICON,
        GetSystemMetrics(SM_CXSMICON), GetSystemMetrics(SM_CYSMICON),
        LR_LOADFROMFILE | LR_DEFAULTSIZE));
    if (tray_icon_ == nullptr) {
      last_tray_error_ = GetLastError();
      return Status(false, "load-icon", last_tray_error_);
    }
  }

  // 如果图标已加载，直接注册
  if (tray_icon_ != nullptr) {
    AddTrayIcon();
    return VerifyTray();
  }

  return Status(false, "no-icon", ERROR_INVALID_PARAMETER);
}

bool WindowsIntegration::AddTrayIcon() {
  if (tray_icon_ == nullptr || window_ == nullptr) return false;
  ZeroMemory(&tray_data_, sizeof(tray_data_));
  tray_data_.cbSize = sizeof(tray_data_);
  tray_data_.hWnd = window_;
  tray_data_.uID = kTrayIconId;
  tray_data_.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP;
  tray_data_.uCallbackMessage = kTrayMessage;
  tray_data_.hIcon = tray_icon_;
  StringCchCopyW(tray_data_.szTip, ARRAYSIZE(tray_data_.szTip),
                 tray_tooltip_.empty() ? L"Still" : tray_tooltip_.c_str());

  tray_registered_ = Shell_NotifyIconW(NIM_ADD, &tray_data_) != FALSE;
  last_tray_error_ = tray_registered_ ? ERROR_SUCCESS : GetLastError();
  if (!tray_registered_) return false;

  tray_data_.uVersion = NOTIFYICON_VERSION_4;
  if (!Shell_NotifyIconW(NIM_SETVERSION, &tray_data_)) {
    last_tray_error_ = GetLastError();
    tray_data_.uVersion = 0;
  }
  return true;
}

flutter::EncodableMap WindowsIntegration::SetTrayTooltip(
    const flutter::EncodableMap& arguments) {
  tray_tooltip_ = Utf16FromUtf8(StringValue(arguments, "tooltip"));
  if (!tray_registered_) return VerifyTray();
  tray_data_.uFlags = NIF_TIP;
  StringCchCopyW(tray_data_.szTip, ARRAYSIZE(tray_data_.szTip),
                 tray_tooltip_.empty() ? L"Still" : tray_tooltip_.c_str());
  const BOOL updated = Shell_NotifyIconW(NIM_MODIFY, &tray_data_);
  last_tray_error_ = updated ? ERROR_SUCCESS : GetLastError();
  auto status = VerifyTray();
  status[flutter::EncodableValue("success")] =
      flutter::EncodableValue(updated != FALSE && tray_registered_);
  status[flutter::EncodableValue("stage")] =
      flutter::EncodableValue(std::string(updated ? "tooltip-updated"
                                                   : "tooltip-update-failed"));
  status[flutter::EncodableValue("shellError")] =
      flutter::EncodableValue(static_cast<int64_t>(last_tray_error_));
  return status;
}

flutter::EncodableMap WindowsIntegration::VerifyTray() const {
  NOTIFYICONIDENTIFIER identifier{};
  identifier.cbSize = sizeof(identifier);
  identifier.hWnd = window_;
  identifier.uID = kTrayIconId;
  RECT rect{};
  const HRESULT rect_result = Shell_NotifyIconGetRect(&identifier, &rect);
  const bool registered = tray_registered_;
  flutter::EncodableMap status =
      Status(registered, registered ? "registered" : "not-registered",
             static_cast<int64_t>(rect_result));
  status[flutter::EncodableValue("registered")] =
      flutter::EncodableValue(tray_registered_);
  status[flutter::EncodableValue("rectFound")] =
      flutter::EncodableValue(SUCCEEDED(rect_result));
  status[flutter::EncodableValue("shellError")] =
      flutter::EncodableValue(static_cast<int64_t>(last_tray_error_));
  status[flutter::EncodableValue("rectResult")] =
      flutter::EncodableValue(static_cast<int64_t>(rect_result));
  if (SUCCEEDED(rect_result)) {
    status[flutter::EncodableValue("left")] =
        flutter::EncodableValue(static_cast<int64_t>(rect.left));
    status[flutter::EncodableValue("top")] =
        flutter::EncodableValue(static_cast<int64_t>(rect.top));
    status[flutter::EncodableValue("right")] =
        flutter::EncodableValue(static_cast<int64_t>(rect.right));
    status[flutter::EncodableValue("bottom")] =
        flutter::EncodableValue(static_cast<int64_t>(rect.bottom));
  }
  return status;
}

void WindowsIntegration::RemoveTray() {
  if (tray_registered_) {
    tray_data_.uFlags = 0;
    Shell_NotifyIconW(NIM_DELETE, &tray_data_);
    tray_registered_ = false;
  }
  if (tray_icon_ != nullptr) {
    DestroyIcon(tray_icon_);
    tray_icon_ = nullptr;
  }
}

flutter::EncodableMap WindowsIntegration::SetTaskbarProgress(
    const flutter::EncodableMap& arguments) {
  progress_mode_ = static_cast<TBPFLAG>(
      IntegerValue(arguments, "mode", TBPF_NOPROGRESS));
  progress_completed_ = static_cast<uint64_t>(
      std::max<int64_t>(0, IntegerValue(arguments, "completed")));
  progress_total_ = static_cast<uint64_t>(
      std::max<int64_t>(1, IntegerValue(arguments, "total", 100)));
  has_pending_progress_ = true;
  if (!taskbar_button_created_) {
    return TaskbarStatus("queued-until-taskbar-created", S_OK);
  }
  return ApplyTaskbarProgress();
}

flutter::EncodableMap WindowsIntegration::ApplyTaskbarProgress() {
  if (!EnsureTaskbar()) {
    return TaskbarStatus("taskbar-unavailable", last_taskbar_result_);
  }
  last_taskbar_result_ = taskbar_->SetProgressState(window_, progress_mode_);
  if (SUCCEEDED(last_taskbar_result_) && progress_mode_ != TBPF_NOPROGRESS) {
    last_taskbar_result_ = taskbar_->SetProgressValue(
        window_, progress_completed_, progress_total_);
  }
  return TaskbarStatus("progress", last_taskbar_result_);
}

flutter::EncodableMap WindowsIntegration::SetThumbnailToolbar(
    const flutter::EncodableMap& arguments) {
  toolbar_playing_ = BoolValue(arguments, "playing");
  previous_icon_path_ = Utf16FromUtf8(StringValue(arguments, "previousIcon"));
  play_icon_path_ = Utf16FromUtf8(StringValue(arguments, "playIcon"));
  pause_icon_path_ = Utf16FromUtf8(StringValue(arguments, "pauseIcon"));
  next_icon_path_ = Utf16FromUtf8(StringValue(arguments, "nextIcon"));
  has_pending_toolbar_ = true;
  if (!taskbar_button_created_) {
    return TaskbarStatus("queued-until-taskbar-created", S_OK);
  }
  return ApplyThumbnailToolbar();
}

flutter::EncodableMap WindowsIntegration::ApplyThumbnailToolbar() {
  if (!EnsureTaskbar()) {
    return TaskbarStatus("taskbar-unavailable", last_taskbar_result_);
  }

  const int icon_width = GetSystemMetrics(SM_CXSMICON);
  const int icon_height = GetSystemMetrics(SM_CYSMICON);
  HIMAGELIST images = ImageList_Create(icon_width, icon_height,
                                       ILC_COLOR32 | ILC_MASK, 3, 0);
  if (images == nullptr) {
    return TaskbarStatus("create-image-list", HRESULT_FROM_WIN32(GetLastError()));
  }

  const std::array<std::wstring, 3> paths = {
      previous_icon_path_, toolbar_playing_ ? pause_icon_path_ : play_icon_path_,
      next_icon_path_};
  bool icons_loaded = true;
  for (const auto& path : paths) {
    HICON icon = static_cast<HICON>(LoadImageW(
        nullptr, path.c_str(), IMAGE_ICON, icon_width, icon_height,
        LR_LOADFROMFILE | LR_DEFAULTSIZE));
    if (icon == nullptr || ImageList_AddIcon(images, icon) < 0) {
      icons_loaded = false;
    }
    if (icon != nullptr) DestroyIcon(icon);
  }
  if (!icons_loaded) {
    ImageList_Destroy(images);
    return TaskbarStatus("load-toolbar-icons", HRESULT_FROM_WIN32(GetLastError()));
  }

  last_taskbar_result_ = taskbar_->ThumbBarSetImageList(window_, images);
  if (SUCCEEDED(last_taskbar_result_)) {
    HIMAGELIST previous_images = thumbnail_images_;
    thumbnail_images_ = images;
    images = nullptr;
    if (previous_images != nullptr) ImageList_Destroy(previous_images);
  }
  if (SUCCEEDED(last_taskbar_result_)) {
    std::array<THUMBBUTTON, 7> buttons{};
    const std::array<const wchar_t*, 3> tooltips = {
        L"上一首", toolbar_playing_ ? L"暂停" : L"播放", L"下一首"};
    for (size_t i = 0; i < buttons.size(); ++i) {
      buttons[i].iId = kFirstThumbButtonId + static_cast<UINT>(i);
      if (i < 3) {
        buttons[i].dwMask = THB_BITMAP | THB_TOOLTIP | THB_FLAGS;
        buttons[i].iBitmap = static_cast<UINT>(i);
        buttons[i].dwFlags = THBF_ENABLED;
        StringCchCopyW(buttons[i].szTip, ARRAYSIZE(buttons[i].szTip),
                       tooltips[i]);
      } else {
        buttons[i].dwMask = THB_FLAGS;
        buttons[i].dwFlags = THBF_HIDDEN;
      }
    }
    if (thumb_buttons_added_) {
      last_taskbar_result_ = taskbar_->ThumbBarUpdateButtons(
          window_, static_cast<UINT>(buttons.size()), buttons.data());
    } else {
      last_taskbar_result_ = taskbar_->ThumbBarAddButtons(
          window_, static_cast<UINT>(buttons.size()), buttons.data());
      if (SUCCEEDED(last_taskbar_result_)) thumb_buttons_added_ = true;
    }
  }
  if (images != nullptr) ImageList_Destroy(images);
  return TaskbarStatus("thumbnail-toolbar", last_taskbar_result_);
}

flutter::EncodableMap WindowsIntegration::TaskbarStatus(
    const char* stage, HRESULT result) const {
  auto status = Status(SUCCEEDED(result), stage, static_cast<int64_t>(result));
  status[flutter::EncodableValue("taskbarButtonCreated")] =
      flutter::EncodableValue(taskbar_button_created_);
  status[flutter::EncodableValue("thumbButtonsAdded")] =
      flutter::EncodableValue(thumb_buttons_added_);
  return status;
}

void WindowsIntegration::ResetTaskbarAfterExplorerRestart() {
  taskbar_button_created_ = false;
  thumb_buttons_added_ = false;
  if (taskbar_ != nullptr) {
    taskbar_->Release();
    taskbar_ = nullptr;
  }
  if (thumbnail_images_ != nullptr) {
    ImageList_Destroy(thumbnail_images_);
    thumbnail_images_ = nullptr;
  }
  EnsureTaskbar();
}

bool WindowsIntegration::EnsureTaskbar() {
  if (taskbar_ != nullptr) return true;
  last_taskbar_result_ = CoCreateInstance(
      CLSID_TaskbarList, nullptr, CLSCTX_INPROC_SERVER,
      IID_PPV_ARGS(&taskbar_));
  if (SUCCEEDED(last_taskbar_result_) && taskbar_ != nullptr) {
    last_taskbar_result_ = taskbar_->HrInit();
  }
  if (FAILED(last_taskbar_result_) && taskbar_ != nullptr) {
    taskbar_->Release();
    taskbar_ = nullptr;
  }
  return SUCCEEDED(last_taskbar_result_) && taskbar_ != nullptr;
}

void WindowsIntegration::NotifyDart(const std::string& method) {
  channel_->InvokeMethod(method, nullptr);
}

void WindowsIntegration::NotifyDart(const std::string& method, int32_t value) {
  channel_->InvokeMethod(
      method, std::make_unique<flutter::EncodableValue>(value));
}

bool WindowsIntegration::HandleWindowMessage(UINT message, WPARAM wparam,
                                             LPARAM lparam) {
  if (message == kTrayMessage) {
    // The event is in LOWORD(lParam) for both legacy and version-4 callbacks;
    // version 4 moves the icon ID to HIWORD(lParam).
    const UINT event = LOWORD(lparam);
    if (event == WM_LBUTTONUP || event == NIN_SELECT ||
        event == NIN_KEYSELECT) {
      NotifyDart("tray-left-click");
    } else if (event == WM_LBUTTONDBLCLK) {
      NotifyDart("tray-left-click");
    } else if (event == WM_RBUTTONUP || event == WM_CONTEXTMENU) {
      NotifyDart("tray-right-click");
    }
    return true;
  }
  if (message == WM_COMMAND && HIWORD(wparam) == THBN_CLICKED) {
    const UINT id = LOWORD(wparam);
    if (id >= kFirstThumbButtonId && id < kFirstThumbButtonId + 3) {
      NotifyDart("taskbar-button",
                 static_cast<int32_t>(id - kFirstThumbButtonId));
      return true;
    }
  }
  if (taskbar_created_message_ != 0 && message == taskbar_created_message_) {
    if (tray_icon_ != nullptr) {
      tray_registered_ = false;
      AddTrayIcon();
    }
    ResetTaskbarAfterExplorerRestart();
    NotifyDart("explorer-restarted");
    return false;
  }
  if (taskbar_button_created_message_ != 0 &&
      message == taskbar_button_created_message_) {
    taskbar_button_created_ = true;
    if (has_pending_toolbar_) ApplyThumbnailToolbar();
    if (has_pending_progress_) ApplyTaskbarProgress();
    NotifyDart("taskbar-created");
    return false;
  }
  if (message == WM_POWERBROADCAST &&
      (wparam == PBT_APMRESUMEAUTOMATIC || wparam == PBT_APMRESUMESUSPEND)) {
    if (tray_icon_ != nullptr) {
      const auto status = VerifyTray();
      if (status.find(flutter::EncodableValue("registered")) == status.end() ||
          !std::get<bool>(status.at(flutter::EncodableValue("registered")))) {
        if (tray_registered_) {
          tray_data_.uFlags = 0;
          Shell_NotifyIconW(NIM_DELETE, &tray_data_);
          tray_registered_ = false;
        }
        AddTrayIcon();
      }
      NotifyDart("tray-restored");
    }
  }
  return false;
}
