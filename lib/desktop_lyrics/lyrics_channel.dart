import 'dart:async';
import 'dart:convert';

import 'package:desktop_multi_window/desktop_multi_window.dart';

import 'lyrics_ipc.dart';

/// 桌面歌词窗口与主窗口之间的通道抽象。
///
/// 两种实现：
/// * [SocketLyricsChannel] —— **独立进程模式（默认）**：歌词窗口是本程序的另一个
///   进程，和主进程之间走 **127.0.0.1 回环 TCP**（见 `lyrics_ipc.dart` 里关于
///   「为什么不用 stdio」的说明）。该进程里只有一个 Flutter 引擎、一个窗口，
///   `window_manager` 的无边框 / 置顶 / 透明 / 鼠标穿透全是常规用法。
/// * [MultiWindowLyricsChannel] —— 同进程多窗口（desktop_multi_window）：
///   保留作为兼容选项，但同一进程内两个 Flutter 引擎在 Linux 上会抢 GL 上下文，
///   在 Windows 上 `window_manager` 会误操作主窗口句柄。
abstract class LyricsChannel {
  /// 来自主窗口的状态推送
  Stream<Map<String, dynamic>> get updates;

  /// 向主窗口发指令（toggle / next / lock / close / geometry …）
  void send(String method, [dynamic args]);

  /// 当前进程是否独占这个窗口：
  /// true 时才可以安全调用 window_manager 去改无边框 / 置顶 / 透明等窗口属性。
  bool get ownsWindow;
}

/// 独立进程模式 —— 歌词子进程侧
class SocketLyricsChannel implements LyricsChannel {
  SocketLyricsChannel(this._ipc);

  final LyricsIpcClient _ipc;

  /// 通道结束时的退出码（[LyricsExitCode]）
  Future<int> get closed => _ipc.closed;

  @override
  Stream<Map<String, dynamic>> get updates => _ipc.states;

  @override
  void send(String method, [dynamic args]) {
    if (method == 'ready') {
      _ipc.sendReady();
      return;
    }
    _ipc.sendCommand(method, args);
  }

  @override
  bool get ownsWindow => true;
}

/// 同进程多窗口模式 —— 子窗口侧（兼容保留）
class MultiWindowLyricsChannel implements LyricsChannel {
  MultiWindowLyricsChannel() {
    DesktopMultiWindow.setMethodHandler((call, _) async {
      if (call.method == 'update') {
        final map =
            (jsonDecode(call.arguments as String) as Map).cast<String, dynamic>();
        _controller.add(map);
      }
      return null;
    });
  }

  final _controller = StreamController<Map<String, dynamic>>.broadcast();

  @override
  Stream<Map<String, dynamic>> get updates => _controller.stream;

  @override
  void send(String method, [dynamic args]) {
    DesktopMultiWindow.invokeMethod(0, method, args).catchError((_) => null);
  }

  /// 子窗口和主窗口共用一个进程：window_manager 在这里会操作到错误的窗口，禁止使用。
  @override
  bool get ownsWindow => false;
}
