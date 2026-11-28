#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <algorithm>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>

#include "flutter_window.h"
#include "utils.h"

namespace {

// 无异常解析 `--frame=x,y,w,h`（兼容 `/WX` 与 `_HAS_EXCEPTIONS=0`）
void ParseLyricsFrameArgs(const std::vector<std::string>& args,
                          int* out_x,
                          int* out_y,
                          unsigned int* out_w,
                          unsigned int* out_h) {
  constexpr const char* kPrefix = "--frame=";
  const size_t prefix_len = std::strlen(kPrefix);
  for (const std::string& arg : args) {
    if (arg.compare(0, prefix_len, kPrefix) != 0) {
      continue;
    }
    const char* cur = arg.c_str() + prefix_len;
    double vals[4] = {0.0, 0.0, 0.0, 0.0};
    bool ok = true;
    for (int i = 0; i < 4; ++i) {
      char* end = nullptr;
      vals[i] = std::strtod(cur, &end);
      if (end == cur) {
        ok = false;
        break;
      }
      if (i < 3) {
        if (*end != ',') {
          ok = false;
          break;
        }
        cur = end + 1;
      }
    }
    if (ok && vals[2] >= 240.0 && vals[3] >= 80.0) {
      *out_x = static_cast<int>(vals[0]);
      *out_y = static_cast<int>(vals[1]);
      *out_w = static_cast<unsigned int>(vals[2]);
      *out_h = static_cast<unsigned int>(vals[3]);
    }
    return;
  }
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // 桌面歌词子进程（still.exe --desktop-lyrics）不要附着控制台。
  const bool is_desktop_lyrics =
      command_line != nullptr &&
      wcsstr(command_line, L"--desktop-lyrics") != nullptr;
  if (!is_desktop_lyrics) {
    if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
      CreateAndAttachConsole();
    }
  }

  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  // A/B diagnostic matching Coriander's Windows runner. Keep the default
  // platform-thread policy; opt in only for the main window when testing.
  constexpr char kTestSeparateUiThreadArg[] = "--test-separate-ui-thread";
  const bool test_separate_ui_thread =
      !is_desktop_lyrics &&
      std::find(command_line_arguments.begin(), command_line_arguments.end(),
                kTestSeparateUiThreadArg) != command_line_arguments.end();
  if (test_separate_ui_thread) {
    project.set_ui_thread_policy(flutter::UIThreadPolicy::RunOnSeparateThread);
  }

  int win_x = is_desktop_lyrics ? 240 : 10;
  int win_y = is_desktop_lyrics ? 680 : 10;
  unsigned int win_w = is_desktop_lyrics ? 960u : 1280u;
  unsigned int win_h = is_desktop_lyrics ? 180u : 820u;
  if (is_desktop_lyrics) {
    ParseLyricsFrameArgs(command_line_arguments, &win_x, &win_y, &win_w, &win_h);
  }

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project, is_desktop_lyrics);
  Win32Window::Point origin(win_x, win_y);
  Win32Window::Size size(win_w, win_h);
  const wchar_t* title = is_desktop_lyrics ? L"Still 桌面歌词" : L"Still 1.1.0-dev.77";
  // 桌面歌词沿用 stock 顶层窗口（WS_OVERLAPPEDWINDOW），再由 window_manager
  // 做无边框/透明/置顶；不要用 WS_POPUP + DwmExtendFrameIntoClientArea，
  // 这个组合在首帧后切换 layered 样式时容易触发 Windows 访问违例。
  if (!window.Create(title, origin, size, false)) {
    ::CoUninitialize();
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
