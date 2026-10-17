import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/foundation.dart';

/// 桌面歌词窗口与主窗口之间的通道抽象。
///
/// 有两种实现：
/// * [StdioLyricsChannel]  —— **独立进程模式（默认）**：歌词窗口是本程序的另一个
///   进程，走 stdin / stdout 传 JSON 行。该进程里只有一个 Flutter 引擎、一个窗口，
///   `window_manager` 的无边框 / 置顶 / 透明 / 鼠标穿透全部是常规用法，不会和主窗口打架。
/// * [MultiWindowLyricsChannel] —— 同进程多窗口模式（desktop_multi_window）：
///   保留作为兼容选项，但同一进程内两个 Flutter 引擎在 Linux 上会抢 GL 上下文
///   （GLX BadAccess），在 Windows 上 `window_manager` 会误操作主窗口句柄，
///   两边都可能黑屏并连带主窗口一起退出。
abstract class LyricsChannel {
  /// 来自主窗口的状态推送
  Stream<Map<String, dynamic>> get updates;

  /// 向主窗口发指令（toggle / next / lock / close / geometry …）
  void send(String method, [dynamic args]);

  /// 当前进程是否独占这个窗口：
  /// true 时才可以安全调用 window_manager 去改无边框 / 置顶 / 透明等窗口属性。
  bool get ownsWindow;
}

/// 行协议前缀：Flutter 的 linux/windows runner 会往 stdout 打插件日志，
/// 加前缀才能把我们的消息从噪声里摘出来。
const String kLyricsLinePrefix = '@@STILL_LYRICS@@';

/// 独立进程模式 —— 歌词子进程侧
class StdioLyricsChannel implements LyricsChannel {
  StdioLyricsChannel() {
    stdin
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(_onLine, onDone: () => exit(0));
  }

  final _controller = StreamController<Map<String, dynamic>>.broadcast();

  void _onLine(String line) {
    if (!line.startsWith(kLyricsLinePrefix)) return;
    final body = line.substring(kLyricsLinePrefix.length);
    try {
      final map = (jsonDecode(body) as Map).cast<String, dynamic>();
      if (map['__close'] == true) {
        exit(0);
      }
      _controller.add(map);
    } catch (e) {
      debugPrint('[DesktopLyrics] bad payload: $e');
    }
  }

  @override
  Stream<Map<String, dynamic>> get updates => _controller.stream;

  @override
  void send(String method, [dynamic args]) {
    stdout.writeln(
        '$kLyricsLinePrefix${jsonEncode({'method': method, 'args': args})}');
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
