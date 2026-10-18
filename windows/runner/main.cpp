#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include "flutter_window.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // 桌面歌词子进程（still.exe --desktop-lyrics）**不要**碰控制台：
  // AttachConsole / AllocConsole 会重绑标准句柄，正是它把父进程传进来的管道读端
  // 顶掉、让子进程 stdin 立刻 EOF 的（2026-10-18 的 Windows 排障）。
  // 控制通道现在走回环 TCP，这里顺手把隐患也拆掉：子进程只写文件日志。
  const bool is_desktop_lyrics =
      command_line != nullptr && wcsstr(command_line, L"--desktop-lyrics") != nullptr;
  if (!is_desktop_lyrics) {
    // Attach to console when present (e.g., 'flutter run') or create a
    // new console when running with a debugger.
    if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
      CreateAndAttachConsole();
    }
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  // 和 lib/main.dart 里 window_manager 的初始尺寸保持一致，避免启动时先闪一帧 1280x720
  Win32Window::Size size(1280, 820);
  if (!window.Create(L"Still 1.0.2", origin, size)) {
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
