import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// 轻量文件日志。
///
/// 存在的理由：Windows 的 Flutter runner 是 GUI 子系统程序（`/SUBSYSTEM:WINDOWS`），
/// release 下 `debugPrint` / `stdout` **没有任何落点** —— 桌面歌词子进程若在显示窗口
/// 之前就退出，用户只会看到「点按钮没反应」，我们这边一点线索都没有。
///
/// **同步写盘**：以前用 `file.openWrite()` 的带缓冲 `IOSink`，进程 `exit()` 不会
/// flush，结果崩溃前最关键的几行日志全丢了 —— 2026-10-18 那次 Windows 排障就被
/// 这一点坑过（日志只剩两行启动信息，像是「什么都没发生」）。现在每条都
/// `writeStringSync` + `flushSync`，宁可慢一点也不能丢。
///
/// 日志位置：
/// * Windows：`%APPDATA%\Still\logs\still.log`（子进程写 `still-lyrics.log`）
/// * Linux：`~/.local/share/<app>/logs/…`
class AppLog {
  AppLog._();

  static RandomAccessFile? _file;
  static String? _path;
  static bool _initializing = false;

  /// 初始化之前产生的日志先攒着，拿到文件后补写
  static final List<String> _pending = <String>[];

  /// 当前日志文件路径（设置页「打开日志」用）
  static String? get path => _path;

  static Future<void> init({String name = 'still'}) async {
    if (_file != null || _initializing) return;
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
      _file = file.openSync(mode: FileMode.append);
      for (final line in _pending) {
        _writeRaw(line);
      }
      _pending.clear();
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
    if (_file == null) {
      if (_pending.length < 200) _pending.add(line);
      return;
    }
    _writeRaw(line);
  }

  static void _writeRaw(String line) {
    try {
      final f = _file;
      if (f == null) return;
      f.writeStringSync('$line\n');
      // 关键：立刻落盘。子进程随时可能被 kill，缓冲里的内容就是查不到的真相。
      f.flushSync();
    } catch (_) {}
  }

  /// 保留给调用方的兼容接口；同步写盘后这里已无事可做。
  static Future<void> flush() async {}

  static Future<void> dispose() async {
    try {
      _file?.closeSync();
    } catch (_) {}
    _file = null;
  }
}
