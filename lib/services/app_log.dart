import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// 轻量文件日志。
///
/// 存在的理由：Windows 的 Flutter runner 是 GUI 子系统程序（`/SUBSYSTEM:WINDOWS`），
/// release 下 `debugPrint` / `stdout` **没有任何落点** —— 桌面歌词子进程若在显示窗口
/// 之前就异常退出，用户只会看到「点按钮没反应」，我们这边一点线索都没有。
///
/// 日志位置：
/// * Windows：`%APPDATA%\Still\logs\still.log`（子进程写 `still-lyrics.log`）
/// * Linux：`~/.local/share/Still/logs/…`
class AppLog {
  AppLog._();

  static IOSink? _sink;
  static String? _path;
  static bool _initializing = false;

  /// 当前日志文件路径（设置页「打开日志」用）
  static String? get path => _path;

  static Future<void> init({String name = 'still'}) async {
    if (_sink != null || _initializing) return;
    _initializing = true;
    try {
      final base = await getApplicationSupportDirectory();
      final dir = Directory('${base.path}${Platform.pathSeparator}logs');
      if (!dir.existsSync()) dir.createSync(recursive: true);
      final file = File('${dir.path}${Platform.pathSeparator}$name.log');
      // 超过 1MB 就轮转一次，避免无限增长
      if (file.existsSync() && file.lengthSync() > 1024 * 1024) {
        try {
          file.renameSync('${file.path}.1');
        } catch (_) {}
      }
      _path = file.path;
      _sink = file.openWrite(mode: FileMode.append);
      write('==== $name 启动 ${DateTime.now()} '
          '(${Platform.operatingSystem} ${Platform.operatingSystemVersion}) ====');
    } catch (e) {
      debugPrint('[AppLog] 初始化失败：$e');
    } finally {
      _initializing = false;
    }
  }

  static void write(String message) {
    final line = '${DateTime.now().toIso8601String()} $message';
    debugPrint(line);
    try {
      _sink?.writeln(line);
    } catch (_) {}
  }

  static Future<void> flush() async {
    try {
      await _sink?.flush();
    } catch (_) {}
  }
}
