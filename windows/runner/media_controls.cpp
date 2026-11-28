#include "media_controls.h"
#include <flutter/standard_method_codec.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Storage.h>
#include <winrt/Windows.Storage.Streams.h>
#include <chrono>
#include <shlwapi.h>
#include <shcore.h>

using flutter::EncodableMap;
using flutter::EncodableValue;
using namespace winrt::Windows::Media;

namespace {
int64_t Number(const EncodableMap& map, const char* key) {
  auto it = map.find(EncodableValue(key));
  if (it == map.end()) return 0;
  if (auto n = std::get_if<int64_t>(&it->second)) return *n;
  if (auto n = std::get_if<int32_t>(&it->second)) return *n;
  return 0;
}
std::string Text(const EncodableMap& map, const char* key) {
  auto it = map.find(EncodableValue(key));
  if (it == map.end()) return {};
  auto text = std::get_if<std::string>(&it->second);
  return text ? *text : std::string();
}
}

MediaControls::MediaControls(flutter::BinaryMessenger* messenger, HWND window)
    : events_(std::make_shared<Events>()) {
  events_->window = window;
  channel_ = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      messenger, "still/media_controls", &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    Handle(call, std::move(result));
  });
}

MediaControls::~MediaControls() {
  channel_->SetMethodCallHandler(nullptr);
  {
    std::lock_guard<std::mutex> lock(events_->mutex);
    events_->active = false;
  }
  try {
    if (controls_) {
      controls_.ButtonPressed(button_);
      controls_.PlaybackPositionChangeRequested(seek_);
      controls_.IsEnabled(false);
    }
    if (player_) player_.Close();
  } catch (const winrt::hresult_error&) {
    // Destruction must remain safe after partial initialization or OS shutdown.
  }
  controls_ = nullptr;
  player_ = nullptr;
  if (apartment_initialized_) winrt::uninit_apartment();
}

void MediaControls::Dispatch() {
  std::queue<std::pair<std::string, int64_t>> events;
  {
    std::lock_guard<std::mutex> lock(events_->mutex);
    events.swap(events_->queue);
  }
  while (!events.empty()) {
    const auto event = events.front();
    channel_->InvokeMethod(event.first, std::make_unique<EncodableValue>(event.second));
    events.pop();
  }
}

void MediaControls::Handle(const flutter::MethodCall<EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
  try {
    const auto method = call.method_name();
    if (method == "init") {
      if (!controls_) {
        if (!apartment_initialized_) {
          winrt::init_apartment(winrt::apartment_type::single_threaded);
          apartment_initialized_ = true;
        }
        auto player = winrt::Windows::Media::Playback::MediaPlayer();
        player.CommandManager().IsEnabled(false);
        auto controls = player.SystemMediaTransportControls();
        controls.IsEnabled(true);
        controls.IsPlayEnabled(true);
        controls.IsPauseEnabled(true);
        controls.IsNextEnabled(true);
        controls.IsPreviousEnabled(true);
        controls.IsStopEnabled(true);
        auto button = controls.ButtonPressed([events = events_](const auto&, const auto& args) {
          switch (args.Button()) {
            case SystemMediaTransportControlsButton::Play: events->Push("play"); break;
            case SystemMediaTransportControlsButton::Pause: events->Push("pause"); break;
            case SystemMediaTransportControlsButton::Next: events->Push("next"); break;
            case SystemMediaTransportControlsButton::Previous: events->Push("previous"); break;
            case SystemMediaTransportControlsButton::Stop: events->Push("stop"); break;
            default: break;
          }
        });
        auto seek = controls.PlaybackPositionChangeRequested([events = events_](const auto&, const auto& args) {
          // WinRT ticks are 100 ns; Dart channel uses milliseconds.
          events->Push("seek", std::chrono::duration_cast<std::chrono::milliseconds>(
              args.RequestedPlaybackPosition()).count());
        });
        player_ = std::move(player);
        controls_ = std::move(controls);
        button_ = button;
        seek_ = seek;
      }
    } else if (!controls_) {
      result->Error("not_initialized", "SMTC is not initialized");
      return;
    } else if (method == "metadata") {
      const auto& map = std::get<EncodableMap>(*call.arguments());
      auto updater = controls_.DisplayUpdater();
      updater.ClearAll();
      updater.Type(MediaPlaybackType::Music);
      auto music = updater.MusicProperties();
      music.Title(winrt::to_hstring(Text(map, "title")));
      music.Artist(winrt::to_hstring(Text(map, "artist")));
      music.AlbumTitle(winrt::to_hstring(Text(map, "album")));
      music.AlbumArtist(winrt::to_hstring(Text(map, "albumArtist")));
      auto path = Text(map, "cover");
      if (!path.empty()) {
        // File stream, not CreateFromUri(file://). Works for extensionless caches too.
        winrt::com_ptr<IStream> file;
        winrt::check_hresult(SHCreateStreamOnFileEx(winrt::to_hstring(path).c_str(),
            STGM_READ | STGM_SHARE_DENY_NONE, FILE_ATTRIBUTE_NORMAL, FALSE, nullptr, file.put()));
        winrt::Windows::Storage::Streams::IRandomAccessStream stream{nullptr};
        winrt::check_hresult(CreateRandomAccessStreamOverStream(file.get(), BSOS_DEFAULT,
            winrt::guid_of<winrt::Windows::Storage::Streams::IRandomAccessStream>(),
            winrt::put_abi(stream)));
        updater.Thumbnail(winrt::Windows::Storage::Streams::RandomAccessStreamReference::CreateFromStream(stream));
      }
      updater.Update();
    } else if (method == "timeline") {
      const auto& map = std::get<EncodableMap>(*call.arguments());
      SystemMediaTransportControlsTimelineProperties timeline;
      timeline.StartTime(std::chrono::milliseconds(0));
      timeline.MinSeekTime(std::chrono::milliseconds(0));
      timeline.EndTime(std::chrono::milliseconds(Number(map, "duration")));
      timeline.MaxSeekTime(std::chrono::milliseconds(Number(map, "duration")));
      timeline.Position(std::chrono::milliseconds(Number(map, "position")));
      controls_.UpdateTimelineProperties(timeline);
    } else if (method == "status") {
      const auto& status = std::get<std::string>(*call.arguments());
      controls_.PlaybackStatus(status == "playing" ? MediaPlaybackStatus::Playing
          : status == "paused" ? MediaPlaybackStatus::Paused : MediaPlaybackStatus::Stopped);
    } else if (method == "clear") {
      controls_.DisplayUpdater().ClearAll();
      controls_.DisplayUpdater().Update();
      SystemMediaTransportControlsTimelineProperties timeline;
      controls_.UpdateTimelineProperties(timeline);
    } else if (method == "disable") {
      controls_.IsEnabled(false);
    } else {
      result->NotImplemented();
      return;
    }
    result->Success();
  } catch (const winrt::hresult_error& e) {
    result->Error("smtc", winrt::to_string(e.message()));
  } catch (const std::exception& e) {
    result->Error("smtc", e.what());
  }
}
