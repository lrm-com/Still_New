#ifndef STILL_MEDIA_CONTROLS_H_
#define STILL_MEDIA_CONTROLS_H_
#include <flutter/binary_messenger.h>
#include <flutter/method_channel.h>
#include <flutter/encodable_value.h>
#include <windows.h>
#include <winrt/Windows.Media.h>
#include <winrt/Windows.Media.Playback.h>
#include <memory>
#include <mutex>
#include <queue>
#include <string>
#include <cstdint>

// WinRT events arrive on worker threads. Flutter channel calls run on the UI thread.
class MediaControls {
 public:
  static constexpr UINT kMessage = WM_APP + 71;
  MediaControls(flutter::BinaryMessenger* messenger, HWND window);
  ~MediaControls();
  void Dispatch();
 private:

  void Handle(const flutter::MethodCall<flutter::EncodableValue>& call,
              std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  struct Events {
    HWND window;
    bool active = true;
    std::mutex mutex;
    std::queue<std::pair<std::string, int64_t>> queue;
    void Push(const char* method, int64_t value = 0) {
      std::lock_guard<std::mutex> lock(mutex);
      if (!active) return;
      queue.emplace(method, value);
      PostMessage(window, kMessage, 0, 0);
    }
  };
  std::shared_ptr<Events> events_;
  bool apartment_initialized_ = false;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  winrt::Windows::Media::Playback::MediaPlayer player_{nullptr};
  winrt::Windows::Media::SystemMediaTransportControls controls_{nullptr};
  winrt::event_token button_{}, seek_{};
};
#endif
