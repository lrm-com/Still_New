#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>

#include <memory>
#include <vector>

#include "win32_window.h"

// A window that hosts a Flutter view (either the main app window or the
// lightweight `--desktop-lyrics` overlay window).
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project,
                         bool is_desktop_lyrics = false);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  void SetupLyricsChannel();
  void HandleLyricsMethodCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  void ApplyPassthroughState();
  void UpdateClickThroughForCursor();
  void SetWindowClickThrough(bool click_through);

  // The project to run.
  flutter::DartProject project_;

  // True when running as the lightweight `--desktop-lyrics` child process.
  bool is_desktop_lyrics_;

  // Native `still/lyrics_window` control state for `--desktop-lyrics`.
  bool keep_above_ = true;
  bool passthrough_ = false;
  bool click_through_applied_ = false;
  bool hole_timer_running_ = false;
  double min_logical_width_ = 360.0;
  double min_logical_height_ = 88.0;
  std::vector<RECT> hole_rects_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      lyrics_channel_;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
