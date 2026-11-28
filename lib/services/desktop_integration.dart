import 'dart:io';
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../desktop_lyrics/desktop_lyrics_controller.dart';
import 'app_log.dart';
import 'application_lifetime.dart';
import 'render_activity.dart';
import 'settings_service.dart';
import 'package:window_manager/window_manager.dart';

import '../audio/player_service.dart';
import '../main.dart' show kAppName, kAppVersion;

/// 桌面系统集成（使用原生 WindowsIntegration 实现）：
/// * 托盘图标 + 右键菜单（播放/暂停、上一首、下一首、显示主窗口、退出）
/// * 托盘 tooltip 显示当前曲目
/// * Windows 任务栏缩略图工具栏（上一首 / 播放暂停 / 下一首）
/// * Windows 任务栏进度条跟随播放进度
class DesktopIntegration {
  DesktopIntegration._();
  static final DesktopIntegration instance = DesktopIntegration._();

  PlayerService? _player;
  bool _ready = false;
  bool _disposed = false;
  Timer? _trayRetry;
  Timer? _progressTimer;
  Timer? _positionSyncTimer;
  Future<void>? _syncing;
  Future<void>? _trayInstall;
  bool _syncDirty = false;
  String? _lastWindowTitle;
  int _retryCount = 0;

  static const _windowsIntegration = MethodChannel('still/windows_integration');
  static const _shellDiagnostics = MethodChannel(
    'still/windows_shell_diagnostics',
  );

  /// 托盘图标是否真的注册成功。
  bool trayAvailable = false;
  String _lastThumbKey = '';
  int _lastProgressValue = -1;

  bool get _isWindows => !kIsWeb && Platform.isWindows;

  SettingsService? _settings;

  Future<void> init(PlayerService player, [SettingsService? settings]) async {
    if (_ready) {
      if (!trayAvailable && _isWindows) await restoreTray();
      return;
    }
    _player = player;
    _settings = settings;
    _ready = true;

    if (_isWindows) {
      // 设置原生层的事件监听
      _windowsIntegration.setMethodCallHandler(_handleNativeEvent);
      await restoreTray();
    }

    player.addListener(_sync);
    player.positionNotifier.addListener(_onPositionChanged);
    _progressTimer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => unawaited(_sync()),
    );
    await _sync();
  }

  Future<void> _handleNativeEvent(MethodCall call) async {
    if (_disposed) return;
    switch (call.method) {
      case 'tray-left-click':
        await _showWindow();
      case 'tray-right-click':
        // 原生层会显示菜单
      case 'taskbar-button':
        final buttonIndex = call.arguments as int;
        switch (buttonIndex) {
          case 0: // 上一首
            _player?.previous();
          case 1: // 播放/暂停
            _player?.toggle();
          case 2: // 下一首
            _player?.next();
        }
      case 'explorer-restarted':
        AppLog.write('[tray] Explorer 重启，重新注册托盘图标');
        await restoreTray();
      case 'tray-restored':
        AppLog.write('[tray] 从睡眠恢复，托盘图标已恢复');
      case 'taskbar-created':
        AppLog.write('[taskbar] 任务栏按钮已创建');
        await _sync(); // 重新设置任务栏状态
    }
  }

  Future<void> restoreTray() =>
      _trayInstall ??= _restoreTray().whenComplete(() => _trayInstall = null);

  Future<void> _restoreTray() async {
    if (_disposed || !_isWindows) return;
    try {
      AppLog.write('[tray] 注册托盘图标');
      // 不传递 iconPath，让原生代码使用已经设置好的绝对路径
      final result = await _windowsIntegration.invokeMapMethod<String, dynamic>(
        'installTray',
        {
          'tooltip': '$kAppName $kAppVersion',
        },
      );
      if (result?['registered'] == true) {
        trayAvailable = true;
        _retryCount = 0;
        _trayRetry?.cancel();
        await _updateTrayState();
        AppLog.write('[tray] 托盘图标注册成功: $result');
      } else {
        throw StateError('托盘图标注册失败: $result');
      }
    } catch (e, stack) {
      AppLog.write('[tray] 注册失败: $e\n$stack');
      if (!trayAvailable && !_disposed) {
        _retryCount++;
        _trayRetry?.cancel();
        _trayRetry = Timer(
          Duration(seconds: (_retryCount * 2).clamp(2, 30)),
          () => unawaited(restoreTray()),
        );
      }
    }
  }

  Future<void> _updateTrayState() async {
    if (!_isWindows) return;
    final player = _player;
    final playing = player?.playing ?? false;
    final title = player?.current?.title ?? '未在播放';
    await _windowsIntegration.invokeMethod('setTrayState', {
      'playing': playing,
      'title': title,
    });
  }

  void _onPositionChanged() {
    if (!_isWindows ||
        !_ready ||
        _disposed ||
        (_positionSyncTimer?.isActive ?? false)) {
      return;
    }
    _positionSyncTimer = Timer(
      const Duration(milliseconds: 300),
      () => unawaited(_sync()),
    );
  }

  Future<void> _sync() {
    if (_disposed) return Future<void>.value();
    _syncDirty = true;
    return _syncing ??= _drainSync().whenComplete(() => _syncing = null);
  }

  Future<void> _drainSync() async {
    while (_syncDirty && !_disposed) {
      _syncDirty = false;
      try {
        await _publishState();
      } catch (error, stack) {
        AppLog.write('[desktop] 状态同步失败: $error\n$stack');
      }
    }
  }

  Future<void> _publishState() async {
    final player = _player;
    if (player == null || !_isWindows) return;

    final song = player.current;
    final trackTitle = song == null
        ? 'Still'
        : (song.artistsRaw.isEmpty
              ? song.title
              : '${song.artistsRaw} - ${song.title}');
    final windowTitle = song == null ? 'Still' : '$trackTitle｜Still';

    if (windowTitle != _lastWindowTitle) {
      try {
        await windowManager.setTitle(windowTitle);
        _lastWindowTitle = windowTitle;
      } catch (_) {}
    }

    if (_disposed) return;

    final key = '${song?.path}|${player.playing}';
    if (key != _lastThumbKey) {
      _lastThumbKey = key;
      _lastProgressValue = -1;

      try {
        await _updateTrayState();
      } catch (e) {
        AppLog.write('[tray] 更新状态失败: $e');
      }

      if (_disposed) return;

      try {
        await _windowsIntegration.invokeMethod('setThumbnailToolbar', {
          'playing': player.playing,
          'previousIcon': 'assets/taskbar/previous.ico',
          'playIcon': 'assets/taskbar/play.ico',
          'pauseIcon': 'assets/taskbar/pause.ico',
          'nextIcon': 'assets/taskbar/next.ico',
        });
      } catch (e) {
        AppLog.write('[taskbar] 更新缩略图按钮失败: $e');
      }
    }

    if (!_disposed) {
      try {
        final mode = song == null
            ? 0 // TBPF_NOPROGRESS
            : player.playing
            ? 2 // TBPF_NORMAL
            : 8; // TBPF_PAUSED
        final percent = (player.progress * 100).round().clamp(0, 100);

        await _windowsIntegration.invokeMethod('setTaskbarProgress', {
          'mode': mode,
          'completed': percent,
          'total': 100,
        });
        _lastProgressValue = percent;
      } catch (e) {
        AppLog.write('[taskbar] 更新进度失败: $e');
      }
    }
  }

  /// 唯一的退出入口
  Future<void> quit() async {
    try {
      await windowManager.hide();
      RenderActivity.instance.setWindowVisible(false);
    } catch (_) {}
    await ApplicationLifetime.current!.quit();
  }

  /// 隐藏到托盘
  Future<bool> hideToTray() async {
    if (_disposed || !_isWindows) return false;
    if (!trayAvailable) {
      AppLog.write('[tray] 托盘不可用，拒绝隐藏主窗口');
      return false;
    }
    try {
      await windowManager.hide();
      if (await windowManager.isVisible()) {
        AppLog.write('[window] hide 请求已返回，但主窗口仍可见');
        return false;
      }
      RenderActivity.instance.setWindowVisible(false);
    } catch (error, stack) {
      AppLog.write('[window] 隐藏到托盘失败：$error\n$stack');
      return false;
    }
    return true;
  }

  Future<void> _showWindow() async {
    if (_disposed) return;
    await windowManager.setSkipTaskbar(false);
    await windowManager.show();
    RenderActivity.instance.setWindowVisible(true);
    await windowManager.focus();
  }

  Future<void> stopUpdates() async {
    _disposed = true;
    _trayRetry?.cancel();
    _progressTimer?.cancel();
    _positionSyncTimer?.cancel();
    _player?.removeListener(_sync);
    _player?.positionNotifier.removeListener(_onPositionChanged);
    await _syncing;
    await _trayInstall;
  }

  Future<void> shutdown() async {
    await stopUpdates();
    if (_isWindows) {
      try {
        await _windowsIntegration.invokeMethod('removeTray');
      } catch (_) {}
    }
    trayAvailable = false;
  }
}

