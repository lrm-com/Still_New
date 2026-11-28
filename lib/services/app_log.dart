import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// 轻量文件日志。
///
/// 存在的理由：Windows 的 Flutter runner 是 GUI 子系统程序（`/SUBSYSTEM:WINDOWS`），
/// release 下 `debugPrint` / `stdout` **没有任何落点** —— 桌面歌词子进程若在显示窗口
/// 之前就退出，用户只会看到「点按钮没反应」，我们这边一点线索都没有。
///
/// 每条记录串行异步写入并 flush，避免磁盘同步刷写阻塞 UI 线程。
/// 正常退出由应用生命周期等待队列排空；强制结束仍可能丢失最后一条记录。
///
/// 日志位于应用支持目录下的 `logs/` 子目录。
class AppLog {
  AppLog._();

  static RandomAccessFile? _file;
  static String? _path;
  static Future<void>? _initialization;
  static Future<void> _writes = Future<void>.value();
  static String? initError;

  /// 初始化之前产生的日志先攒着，拿到文件后补写
  static final List<String> _pending = <String>[];

  /// 当前日志文件路径（设置页「打开日志」用）
  static String? get path => _path;

  static Future<void> init({String name = 'still'}) {
    if (_file != null) return Future<void>.value();
    final active = _initialization;
    if (active != null) return active;
    final initialization = _initialize(name);
    _initialization = initialization;
    return initialization.whenComplete(() {
      if (identical(_initialization, initialization)) _initialization = null;
    });
  }

  static Future<void> _initialize(String name) async {
    try {
      final candidates = <Directory>[];
      final failures = <String>[];
      try {
        candidates.add(await getApplicationSupportDirectory());
      } catch (error) {
        failures.add('读取应用支持目录失败：$error');
      }

      if (Platform.isWindows) {
        final appData = Platform.environment['APPDATA'];
        if (appData != null && appData.isNotEmpty) {
          candidates.add(
            Directory('$appData${Platform.pathSeparator}com.still.player'),
          );
        }
      }

      Object? lastError;
      for (final base in candidates) {
        try {
          final dir = Directory('${base.path}${Platform.pathSeparator}logs');
          dir.createSync(recursive: true);
          final file = File('${dir.path}${Platform.pathSeparator}$name.log');
          if (file.existsSync() && file.lengthSync() > 1024 * 1024) {
            try {
              file.renameSync('${file.path}.1');
            } catch (_) {}
          }
          final openedFile = file.openSync(mode: FileMode.append);
          _path = file.path;
          _file = openedFile;
          initError = null;
          if (failures.isNotEmpty) {
            write('[AppLog] 使用备用日志目录；前序失败：${failures.join(' | ')}');
          }
          break;
        } catch (error) {
          lastError = error;
          failures.add('${base.path}：$error');
        }
      }
      if (_file == null) {
        _path = null;
        initError = '无法创建 Still 日志文件：${lastError ?? initError ?? '没有可用的应用目录'}';
        debugPrint('[AppLog] $initError');
        return;
      }

      for (final line in _pending) {
        _writeRaw(line);
      }
      _pending.clear();
      write(
        '==== $name 启动 ${DateTime.now()} '
        '(${Platform.operatingSystem} ${Platform.operatingSystemVersion}) ====',
      );
    } catch (error) {
      initError = '日志初始化失败：$error';
      debugPrint('[AppLog] $initError');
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
    final file = _file;
    if (file == null) return;
    _writes = _writes.then((_) async {
      try {
        await file.writeString('$line\n');
        await file.flush();
      } catch (_) {}
    });
  }

  static Future<void> flush() => _writes;

  static Future<void> dispose() async {
    await flush();
    try {
      await _file?.close();
    } catch (_) {}
    _file = null;
  }
}
