#ifndef STILL_WINDOWS_INTEGRATION_H_
#define STILL_WINDOWS_INTEGRATION_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>

#include <windows.h>
#include <commctrl.h>
#include <shellapi.h>
#include <shobjidl.h>

#include <cstdint>
#include <memory>
#include <string>

// Owns all HWND-bound Windows shell integration for the main window. Keeping
// these features together avoids duplicate tray IDs and taskbar APIs being
// initialized against different window handles.
class WindowsIntegration {
 public:
  static constexpr UINT kTrayMessage = WM_APP + 72;
  static constexpr UINT kFirstThumbButtonId = 41001;

  WindowsIntegration(flutter::BinaryMessenger* messenger, HWND window);
  ~WindowsIntegration();

  bool HandleWindowMessage(UINT message, WPARAM wparam, LPARAM lparam);

 private:
  void HandleMethodCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

  flutter::EncodableMap InstallTray(const flutter::EncodableMap& arguments);
  flutter::EncodableMap SetTrayTooltip(
      const flutter::EncodableMap& arguments);
  flutter::EncodableMap VerifyTray() const;
  void RemoveTray();
  bool AddTrayIcon();
  void NotifyDart(const std::string& method);
  void NotifyDart(const std::string& method, int32_t value);
  bool EnsureTaskbar();

  flutter::EncodableMap SetTaskbarProgress(
      const flutter::EncodableMap& arguments);
  flutter::EncodableMap SetThumbnailToolbar(
      const flutter::EncodableMap& arguments);
  flutter::EncodableMap ApplyTaskbarProgress();
  flutter::EncodableMap ApplyThumbnailToolbar();
  flutter::EncodableMap TaskbarStatus(const char* stage, HRESULT result) const;
  void ResetTaskbarAfterExplorerRestart();

  HWND window_ = nullptr;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;

  NOTIFYICONDATAW tray_data_{};
  HICON tray_icon_ = nullptr;
  std::wstring tray_icon_path_;
  std::wstring tray_tooltip_;
  std::wstring tray_title_ = L"未在播放";
  bool tray_playing_ = false;
  bool tray_registered_ = false;
  HRESULT last_tray_rect_result_ = E_FAIL;
  DWORD last_tray_error_ = ERROR_SUCCESS;
  UINT taskbar_created_message_ = 0;
  UINT taskbar_button_created_message_ = 0;

  ITaskbarList3* taskbar_ = nullptr;
  HIMAGELIST thumbnail_images_ = nullptr;
  bool taskbar_button_created_ = false;
  bool thumb_buttons_added_ = false;
  bool has_pending_progress_ = false;
  TBPFLAG progress_mode_ = TBPF_NOPROGRESS;
  uint64_t progress_completed_ = 0;
  uint64_t progress_total_ = 100;
  bool has_pending_toolbar_ = false;
  bool toolbar_playing_ = false;
  std::wstring previous_icon_path_;
  std::wstring play_icon_path_;
  std::wstring pause_icon_path_;
  std::wstring next_icon_path_;
  HRESULT last_taskbar_result_ = S_OK;
};

#endif  // STILL_WINDOWS_INTEGRATION_H_
